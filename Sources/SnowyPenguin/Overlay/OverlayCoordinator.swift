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
    private var backgroundWindows: [VisibleWindowSnapshot] = []
    /// Frames of all on-screen normal windows keyed by CG window token (including covered ones).
    private var backgroundFrames: [WindowToken: CGRect] = [:]
    /// Live frames of the single window currently being dragged (display-link driven).
    private var dragFrames: [WindowToken: CGRect] = [:]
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
    /// Shared context menu provider (penguin right-click); supplied by AppDelegate.
    var contextMenuProvider: (() -> NSMenu?)?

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

    func handleOnScreenWindowFrames(_ frames: [WindowToken: CGRect]) {
        guard frames != backgroundFrames else { return }
        backgroundFrames = frames
        recomputeGeometry()
    }

    func handleVisibleBackgroundWindows(_ snapshots: [VisibleWindowSnapshot]) {
        backgroundWindows = snapshots
        recomputeGeometry()
    }

    /// Per-display-frame update for the dragged window. Avoids any full CG listing and moves
    /// only that surface/SnowCapNode/structures/penguin by direct coordinate assignment.
    func handleDraggedWindowFrame(token: WindowToken, frame: CGRect) {
        dragFrames[token] = frame
        if let active = activeWindow, active.token == token {
            activeWindow = ActiveWindowSnapshot(token: active.token, frame: frame, bundleIdentifier: active.bundleIdentifier)
        }
        recomputeGeometry()
    }

    func handleDragEnded() {
        guard !dragFrames.isEmpty else { return }
        dragFrames.removeAll()
        recomputeGeometry()
    }

    func triggerPenguinCommand(_ command: PenguinMenuCommand) {
        let stage: InteractiveOverlayController?
        if let targetScreenID, let targetStage = stages[targetScreenID] {
            stage = targetStage
        } else {
            stage = stages.values.first
        }
        stage?.scene.triggerMenuCommand(command)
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
            snow.apply(settings: settings, profile: energyProfile)
        }
        for stage in stages.values {
            stage.scene.applySettings(settings)
        }
    }

    func applyEnergyProfile(_ profile: EnergyProfile) {
        energyProfile = profile
        for snow in snowControllers.values {
            snow.apply(settings: settings, profile: profile)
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
            let snow = SnowOverlayController(screen: screen, settings: settings, profile: energyProfile)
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
            stage.contextMenuProvider = { [weak self] in
                guard let self else { return nil }
                return self.contextMenuProvider?()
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

    private func framesNearlyEqual(_ lhs: CGRect, _ rhs: CGRect, tolerance: CGFloat) -> Bool {
        abs(lhs.minX - rhs.minX) <= tolerance &&
        abs(lhs.minY - rhs.minY) <= tolerance &&
        abs(lhs.width - rhs.width) <= tolerance &&
        abs(lhs.height - rhs.height) <= tolerance
    }

    private func subtractRange(_ cut: ClosedRange<CGFloat>, from segments: [ClosedRange<CGFloat>]) -> [ClosedRange<CGFloat>] {
        var result: [ClosedRange<CGFloat>] = []
        for segment in segments {
            if cut.upperBound <= segment.lowerBound || cut.lowerBound >= segment.upperBound {
                result.append(segment)
                continue
            }
            if segment.lowerBound < cut.lowerBound - 0.5 {
                result.append(segment.lowerBound...min(segment.upperBound, cut.lowerBound))
            }
            if segment.upperBound > cut.upperBound + 0.5 {
                result.append(max(segment.lowerBound, cut.upperBound)...segment.upperBound)
            }
        }
        return result.filter { $0.upperBound - $0.lowerBound > 0.5 }
    }

    /// Snow accumulates on the Dock only where no visible window sits above that part of the bar.
    private func dockSnowSegments(
        dock: DockGeometry,
        screen: ScreenDescriptor,
        windowFrames: [CGRect]
    ) -> [ClosedRange<CGFloat>] {
        var segments = [dock.snowRange]
        for frame in windowFrames {
            guard frame.maxY > dock.ledgeY + 1,
                  !frame.intersection(screen.frame).isNull else { continue }
            let lower = max(dock.snowRange.lowerBound, frame.minX)
            let upper = min(dock.snowRange.upperBound, frame.maxX)
            guard upper - lower > 0.5 else { continue }
            segments = subtractRange(lower...upper, from: segments)
            if segments.isEmpty { break }
        }
        return segments
    }

    /// A window whose top edge lies within the bottom Dock's band is hidden behind the Dock;
    /// it should not produce a snow cap (e.g. windows sliding down during Show Desktop).
    private func trimmedWindowSegments(
        initial: [ClosedRange<CGFloat>]?,
        frame: CGRect,
        screen: ScreenDescriptor,
        dock: DockGeometry?
    ) -> [ClosedRange<CGFloat>]? {
        guard let dock, dock.edge == .bottom else { return initial }
        guard frame.maxY <= dock.ledgeY + 1, frame.maxY >= screen.frame.minY - 1 else {
            return initial
        }
        return []
    }

    private func matchingFrozenToken(for frame: CGRect, pid: Int32, among tokens: Set<WindowToken>) -> WindowToken? {
        var best: WindowToken?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for token in tokens where token.pid == pid {
            guard let tracked = windowFrames[token] else { continue }
            let distance = abs(tracked.minX - frame.minX) +
                abs(tracked.minY - frame.minY) +
                abs(tracked.width - frame.width) +
                abs(tracked.height - frame.height)
            if distance < bestDistance {
                bestDistance = distance
                best = token
            }
        }
        return bestDistance <= 60 ? best : nil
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

        let activeFrame: CGRect? = activeWindow.map { dragFrames[$0.token] ?? $0.frame }
        let activeTarget: ScreenDescriptor?
        if let activeFrame {
            activeTarget = ScreenGeometry.screen(containing: activeFrame, screens: screens)
        } else {
            activeTarget = ScreenGeometry.primaryScreen(in: screens)
        }
        targetScreenID = activeTarget?.id

        // 1. Focused-window hole in the snow mask + world-object clipping mask.
        var holes: [UInt32: CGRect] = [:]
        if let activeFrame {
            for screen in screens {
                if let local = ScreenGeometry.localIntersection(of: activeFrame, with: screen) {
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
        let allVisibleWindowFrames: [CGRect] =
            ([activeFrame].compactMap { $0 } + backgroundWindows.map { dragFrames[$0.token] ?? $0.frame })

        if let activeWindow, let activeFrame, let screen = ScreenGeometry.screen(containing: activeFrame, screens: screens) {
            let dock = dockGeometries[screen.id] ?? ScreenGeometry.fallbackDockGeometry(for: screen)
            let segments = trimmedWindowSegments(initial: nil, frame: activeFrame, screen: screen, dock: dock)
            if segments?.isEmpty != true {
                add(SurfaceLayout(
                    id: .window(activeWindow.token),
                    screenID: screen.id,
                    baseX: activeFrame.minX,
                    topY: min(activeFrame.maxY, screen.visibleFrame.maxY),
                    width: activeFrame.width,
                    isLive: true,
                    visibleXSegments: segments
                ))
            }
        }

        // Persistent Dock surface for every connected display. Fall back to visibleFrame geometry
        // when DockTracker has not reported the bar yet, so the penguin always stands on top of
        // the Dock instead of walking across its icons. The Dock snow cap only accumulates on
        // portions that are not underneath a visible window above the Dock.
        for screen in screens {
            if let dock = dockGeometries[screen.id] ?? ScreenGeometry.fallbackDockGeometry(for: screen) {
                let snowSegments = dockSnowSegments(dock: dock, screen: screen, windowFrames: allVisibleWindowFrames)
                add(SurfaceLayout(
                    id: .dock(screenID: screen.id),
                    screenID: screen.id,
                    baseX: dock.snowRange.lowerBound,
                    topY: dock.ledgeY,
                    width: dock.snowWidth,
                    isLive: true,
                    snowXSegments: snowSegments
                ))
            } else if structureSurfaces.contains(.dock(screenID: screen.id)),
                      let lastDock = lastDockGeometries[screen.id] {
                // Frozen Dock structures survive briefly while an auto-hidden Dock is away.
                add(SurfaceLayout(
                    id: .dock(screenID: screen.id),
                    screenID: screen.id,
                    baseX: lastDock.snowRange.lowerBound,
                    topY: lastDock.ledgeY,
                    width: lastDock.snowWidth,
                    isLive: false
                ))
            }
        }

        // Visible background windows: live snow caps only on their uncovered top-edge segments.
        let neededWindowTokens = Set(structureSurfaces.compactMap { $0.windowToken })
        let frozenTokens = neededWindowTokens.filter { $0 != activeToken }
        var includedWindowTokens: Set<WindowToken> = []

        for snapshot in backgroundWindows {
            // Skip the focused window itself; it already has the active-window surface above.
            if let active = activeWindow,
               let activeFrame,
               snapshot.token == active.token ||
               (snapshot.token.pid == active.token.pid &&
                framesNearlyEqual(snapshot.frame, activeFrame, tolerance: 28)) {
                continue
            }

            let frame = dragFrames[snapshot.token] ?? snapshot.frame
            guard let host = ScreenGeometry.screen(containing: frame, screens: screens)
                ?? screens.first(where: { $0.id == snapshot.screenID }) else { continue }

            // If a pinned/frozen window with structures matches this background window, reuse its
            // token so snowmen stay anchored to the same live surface.
            let token: WindowToken
            if let frozen = matchingFrozenToken(for: frame, pid: snapshot.token.pid, among: frozenTokens) {
                token = frozen
            } else {
                token = snapshot.token
            }
            guard !includedWindowTokens.contains(token) else { continue }
            includedWindowTokens.insert(token)

            // During a background-window drag shift its visible edge segments by the live delta;
            // full Z-order/segment recomputation happens on mouse-up.
            let deltaX = frame.minX - snapshot.frame.minX
            let shiftedSegments = snapshot.visibleSegments.map {
                ($0.lowerBound + deltaX)...($0.upperBound + deltaX)
            }
            let hostDock = dockGeometries[host.id] ?? ScreenGeometry.fallbackDockGeometry(for: host)
            guard let segments = trimmedWindowSegments(
                initial: shiftedSegments,
                frame: frame,
                screen: host,
                dock: hostDock
            ), !segments.isEmpty else { continue }
            add(SurfaceLayout(
                id: .window(token),
                screenID: host.id,
                baseX: frame.minX,
                topY: min(frame.maxY, host.visibleFrame.maxY),
                width: frame.width,
                isLive: true,
                isBackground: true,
                visibleXSegments: segments
            ))
        }

        // Frozen window surfaces that still carry snow structures after losing focus, became
        // fully covered or have their top edge under the menu bar. On-screen CG frames let these
        // structures stay attached to background windows too, while disappearing from both maps
        // means the window was minimized/closed and its structures are dropped.
        for token in frozenTokens where !includedWindowTokens.contains(token) {
            // Only keep structures while the window is actually on screen (the CG list includes
            // fully covered windows but excludes minimized/hidden/Show-Desktop ones).
            guard let frame = dragFrames[token] ?? backgroundFrames[token] else { continue }
            guard let screen = ScreenGeometry.screen(containing: frame, screens: screens) else { continue }
            let hostDock = dockGeometries[screen.id] ?? ScreenGeometry.fallbackDockGeometry(for: screen)
            let segments = trimmedWindowSegments(initial: nil, frame: frame, screen: screen, dock: hostDock)
            if let segments, segments.isEmpty { continue }
            add(SurfaceLayout(
                id: .window(token),
                screenID: screen.id,
                baseX: frame.minX,
                topY: min(frame.maxY, screen.visibleFrame.maxY),
                width: frame.width,
                isLive: false,
                isBackground: true,
                visibleXSegments: segments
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
