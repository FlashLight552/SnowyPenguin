import AppKit
import CoreGraphics
import Foundation
import SnowyPenguinCore

/// Central coordinator for all displays: owns the snow overlay windows (CAEmitterLayer),
/// the interactive SpriteKit stages, click-through routing, pause state, FPS policy and world geometry.
@MainActor
final class OverlayCoordinator {
    private(set) var settings: SnowSettings
    private var energyProfile: EnergyProfile = .normal
    private var screens: [ScreenDescriptor] = []
    private var snowControllers: [UInt32: SnowOverlayController] = [:]
    private var stages: [UInt32: InteractiveOverlayController] = [:]
    private var sceneReasons: [UInt32: InteractionReasons] = [:]

    private var activeWindow: ActiveWindowSnapshot?
    private var dockGeometries: [UInt32: DockGeometry] = [:]
    private var lastDockGeometries: [UInt32: DockGeometry] = [:]
    /// Latest known AppKit-global frame for every window that is active or carries structures.
    private var windowFrames: [WindowToken: CGRect] = [:]
    private var targetScreenID: UInt32?
    private var structureSurfaces: Set<SnowSurfaceID> = []
    private var lastPinnedTokens: Set<WindowToken> = []
    private var lastTotalStructures = 0
    private var lastSnowmanCount = 0

    private let router = PassthroughEventRouter()
    private var hardPaused = true
    private var geometryUpdateScheduled = false
    private var isRecomputing = false
    private var needsGeometryPass = false
    private var didStart = false

    var onPinnedTokensChanged: ((Set<WindowToken>) -> Void)?
    /// (total placed structures, completed snowmen)
    var onStructureCountsChanged: ((Int, Int) -> Void)?

    init(settings: SnowSettings = SnowSettings()) {
        self.settings = settings.clamped()
    }

    // MARK: - Lifecycle

    func start() {
        guard !didStart else { return }
        didStart = true
        configureRouter()
        hardPaused = true
        rebuildScreens(force: true)
        applyStageState()
    }

    func shutdown() {
        router.shutdown()
        for snow in snowControllers.values { snow.setPaused(true) }
        for stage in stages.values {
            stage.scene.onReasonsChanged = nil
            stage.scene.onStructuresChanged = nil
            stage.setInteractive(false)
            stage.setVisible(false)
            stage.setRunning(false)
        }
        stages.removeAll()
        snowControllers.removeAll()
        sceneReasons.removeAll()
        screens.removeAll()
        didStart = false
    }

    private func configureRouter() {
        router.locateScreen = { [weak self] globalPoint in
            guard let self else { return nil }
            let probe = CGRect(x: globalPoint.x, y: globalPoint.y, width: 1, height: 1)
            guard let screen = ScreenGeometry.screen(containing: probe, screens: self.screens) else { return nil }
            return (screen.id, ScreenGeometry.localize(point: globalPoint, in: screen))
        }

        // Fast bounding-box pre-check, then the detailed scene hit-test only when needed.
        router.interactiveBounds = { [weak self] screenID in
            self?.stages[screenID]?.scene.cachedInteractiveBounds
        }
        router.detailedHit = { [weak self] screenID, localPoint in
            self?.stages[screenID]?.scene.isInteractive(at: localPoint) ?? false
        }
        router.setInteractive = { [weak self] screenID, interactive in
            self?.stages[screenID]?.setInteractive(interactive)
        }
        router.onCursor = { [weak self] screenID, localPoint in
            guard let self else { return }
            for (id, stage) in self.stages {
                if let screenID, id == screenID, let localPoint {
                    stage.scene.updateCursor(localPoint)
                } else {
                    stage.scene.updateCursor(nil)
                }
            }
        }
    }

    // MARK: - Public commands

    func handleActiveWindow(_ snapshot: ActiveWindowSnapshot?) {
        activeWindow = snapshot
        if let snapshot {
            windowFrames[snapshot.token] = snapshot.frame
        }
        recomputeGeometry()
    }

    func handleDockGeometries(_ geometries: [UInt32: DockGeometry]) {
        dockGeometries = geometries
        for (id, geometry) in geometries {
            lastDockGeometries[id] = geometry
        }
        recomputeGeometry()
    }

    func handlePinnedWindowUpdate(_ snapshot: PinnedWindowSnapshot) {
        windowFrames[snapshot.token] = snapshot.frame
        let needed = Set(structureSurfaces.compactMap { $0.windowToken })
        if needed.contains(snapshot.token) {
            recomputeGeometry()
        }
    }

    func handlePinnedWindowRemoved(_ token: WindowToken) {
        windowFrames.removeValue(forKey: token)
        // Scenes drop structures on surfaces that are no longer present in the next layout pass.
        recomputeGeometry()
    }

    func applySettings(_ newSettings: SnowSettings) {
        settings = newSettings.clamped()
        for snow in snowControllers.values {
            snow.apply(intensity: settings.snowIntensity, profile: energyProfile)
        }
        for stage in stages.values {
            stage.scene.applySettings(settings)
        }
    }

    func applyEnergyProfile(_ profile: EnergyProfile) {
        energyProfile = profile
        for snow in snowControllers.values {
            snow.apply(intensity: settings.snowIntensity, profile: profile)
        }
        for stage in stages.values {
            stage.scene.applyEnergyProfile(profile)
        }
        applyStageState()
    }

    func setHardPaused(_ paused: Bool) {
        guard hardPaused != paused else { return }
        hardPaused = paused
        if paused {
            for stage in stages.values {
                stage.scene.suspendInteractions()
            }
        } else {
            for stage in stages.values {
                stage.scene.resetClock()
            }
        }
        applyStageState()
    }

    func clearAllSnowStructures() {
        for stage in stages.values {
            stage.scene.clearAllSnowStructures()
        }
        refreshStructureSummary()
        scheduleGeometryUpdate()
    }

    func refreshScreens() {
        rebuildScreens(force: false)
    }

    // MARK: - Displays

    private func rebuildScreens(force: Bool) {
        let newScreens = ScreenProvider.currentScreens()
        if !force, newScreens == screens { return }

        for snow in snowControllers.values {
            snow.setPaused(true)
        }
        for stage in stages.values {
            stage.scene.onReasonsChanged = nil
            stage.scene.onStructuresChanged = nil
            stage.setInteractive(false)
            stage.setVisible(false)
            stage.setRunning(false)
        }

        screens = newScreens.filter { $0.frame.width >= 1 && $0.frame.height >= 1 }
        snowControllers.removeAll()
        stages.removeAll()
        sceneReasons.removeAll()

        for screen in screens {
            let snow = SnowOverlayController(screen: screen, intensity: settings.snowIntensity, profile: energyProfile)
            snowControllers[screen.id] = snow

            let stage = InteractiveOverlayController(screen: screen)
            let screenID = screen.id
            stage.scene.applySettings(settings)
            stage.scene.applyEnergyProfile(energyProfile)
            stage.scene.onReasonsChanged = { [weak self] reasons in
                guard let self else { return }
                self.sceneReasons[screenID] = reasons
                self.applyFPSOnly(for: screenID)
            }
            stage.scene.onStructuresChanged = { [weak self] in
                self?.sceneStructuresDidChange()
            }
            stages[screenID] = stage
        }

        // Rebuilding display objects loses on-screen structures; keep pinning state consistent.
        windowFrames = windowFrames.filter { token, _ in token == activeWindow?.token }
        refreshStructureSummary()
        recomputeGeometry()
        applyStageState()
    }

    // MARK: - Geometry

    private func sceneStructuresDidChange() {
        refreshStructureSummary()
        scheduleGeometryUpdate()
    }

    private func scheduleGeometryUpdate() {
        guard !geometryUpdateScheduled else { return }
        geometryUpdateScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.geometryUpdateScheduled = false
            self.recomputeGeometry()
        }
    }

    private func refreshStructureSummary() {
        var surfaceIDs: Set<SnowSurfaceID> = []
        var total = 0
        var snowmen = 0
        for stage in stages.values {
            let summary = stage.scene.structureSummary
            surfaceIDs.formUnion(summary.surfaceIDs)
            total += summary.totalCount
            snowmen += summary.snowmanCount
        }
        structureSurfaces = surfaceIDs

        let pinned = Set(surfaceIDs.compactMap { $0.windowToken })
        if pinned != lastPinnedTokens {
            lastPinnedTokens = pinned
            onPinnedTokensChanged?(pinned)
        }

        var neededWindows = pinned
        if let active = activeWindow {
            neededWindows.insert(active.token)
        }
        windowFrames = windowFrames.filter { neededWindows.contains($0.key) }

        if total != lastTotalStructures || snowmen != lastSnowmanCount {
            lastTotalStructures = total
            lastSnowmanCount = snowmen
            onStructureCountsChanged?(total, snowmen)
        }
    }

    private func recomputeGeometry() {
        guard didStart else { return }
        guard !isRecomputing else {
            needsGeometryPass = true
            return
        }
        isRecomputing = true
        defer {
            isRecomputing = false
            if needsGeometryPass {
                needsGeometryPass = false
                scheduleGeometryUpdate()
            }
        }

        guard !screens.isEmpty else {
            applyStageState()
            return
        }

        let activeTarget: ScreenDescriptor?
        if let activeWindow {
            activeTarget = ScreenGeometry.screen(containing: activeWindow.frame, screens: screens)
        } else {
            activeTarget = ScreenGeometry.primaryScreen(in: screens)
        }
        targetScreenID = activeTarget?.id

        // 1. Focused-window hole in the snow mask + world-object clipping mask.
        var holes: [UInt32: CGRect] = [:]
        if let activeWindow {
            for screen in screens {
                if let local = ScreenGeometry.localIntersection(of: activeWindow.frame, with: screen) {
                    holes[screen.id] = local
                }
            }
        }
        for screen in screens {
            let hole = holes[screen.id]
            snowControllers[screen.id]?.setHole(localRect: hole)
            stages[screen.id]?.scene.setActiveWindowHole(hole)
        }

        // 2. Build surface layouts per display.
        var layoutsByScreen: [UInt32: [SurfaceLayout]] = [:]

        func add(_ layout: SurfaceLayout) {
            layoutsByScreen[layout.screenID, default: []].append(layout)
        }

        let activeToken = activeWindow?.token

        if let activeWindow, let screen = ScreenGeometry.screen(containing: activeWindow.frame, screens: screens) {
            add(SurfaceLayout(
                id: .window(activeWindow.token),
                screenID: screen.id,
                baseX: activeWindow.frame.minX,
                topY: activeWindow.frame.maxY,
                width: activeWindow.frame.width,
                isLive: true
            ))
        }

        // Persistent Dock on the target display (auto-hidden Dock reports no geometry).
        if let target = activeTarget, let dock = dockGeometries[target.id] {
            add(SurfaceLayout(
                id: .dock(screenID: target.id),
                screenID: target.id,
                baseX: dock.xRange.lowerBound,
                topY: dock.ledgeY,
                width: dock.ledgeWidth,
                isLive: true
            ))
        }

        // Frozen window surfaces that still carry snow structures after losing focus.
        let neededWindowTokens = Set(structureSurfaces.compactMap { $0.windowToken })
        for token in neededWindowTokens where token != activeToken {
            guard let frame = windowFrames[token] else { continue }
            guard let screen = ScreenGeometry.screen(containing: frame, screens: screens) else { continue }
            add(SurfaceLayout(
                id: .window(token),
                screenID: screen.id,
                baseX: frame.minX,
                topY: frame.maxY,
                width: frame.width,
                isLive: false
            ))
        }

        // Frozen Dock surfaces that still carry structures on non-target displays.
        for surface in structureSurfaces {
            guard case .dock(let screenID) = surface, screenID != targetScreenID else { continue }
            guard let screen = screens.first(where: { $0.id == screenID }) else { continue }
            guard let dock = dockGeometries[screenID] ?? lastDockGeometries[screenID] else { continue }
            add(SurfaceLayout(
                id: surface,
                screenID: screen.id,
                baseX: dock.xRange.lowerBound,
                topY: dock.ledgeY,
                width: dock.ledgeWidth,
                isLive: false
            ))
        }

        // 3. Apply to scenes, including which screen currently owns the penguin.
        for screen in screens {
            guard let stage = stages[screen.id] else { continue }
            stage.scene.applyLayouts(layoutsByScreen[screen.id] ?? [])
            stage.scene.setPenguinEnabled(screen.id == targetScreenID)
        }

        refreshStructureSummary()
        applyStageState()
    }

    // MARK: - Stage / emitter state

    private var isEffectivelyPaused: Bool {
        hardPaused || energyProfile.mode == .pausedThermal
    }

    private func applyFPSOnly(for screenID: UInt32) {
        guard !isEffectivelyPaused,
              let stage = stages[screenID],
              stage.scene.hasContent else { return }
        let fps = FrameRatePolicy.framesPerSecond(
            profile: energyProfile,
            reasons: stage.scene.currentReasons
        )
        if fps > 0 {
            stage.setFPS(fps)
        }
    }

    private func applyStageState() {
        let paused = isEffectivelyPaused
        router.setEnabled(!paused)

        for snow in snowControllers.values {
            snow.setPaused(paused)
        }

        if paused {
            for stage in stages.values {
                stage.setInteractive(false)
                stage.setVisible(false)
                stage.setRunning(false)
            }
            return
        }

        for (screenID, stage) in stages {
            let scene = stage.scene
            let fps = FrameRatePolicy.framesPerSecond(
                profile: energyProfile,
                reasons: scene.currentReasons
            )
            let visible = scene.hasContent && fps > 0
            stage.setVisible(visible)
            if visible {
                stage.setFPS(fps)
                stage.setRunning(true)
                snowControllers[screenID]?.refreshOrder()
            } else {
                stage.setInteractive(false)
                stage.setRunning(false)
            }
        }
    }
}
