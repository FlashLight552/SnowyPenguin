import AppKit
import CoreGraphics
import QuartzCore
import SpriteKit
import SnowyPenguinCore

struct SceneStructureSummary: Equatable {
    let surfaceIDs: Set<SnowSurfaceID>
    let totalCount: Int
    let snowmanCount: Int

    static let empty = SceneStructureSummary(surfaceIDs: [], totalCount: 0, snowmanCount: 0)
}

private final class SurfaceRuntime {
    let id: SnowSurfaceID
    var layout: SurfaceLayout
    var localX: CGFloat
    var localY: CGFloat
    var width: CGFloat
    var isLive: Bool
    var isBackground: Bool
    /// Visible local x segments for background windows; nil means the whole top edge is open.
    var visibleSegments: [ClosedRange<CGFloat>]?
    /// Local x segments where a snow cap may accumulate (nil follows `visibleSegments`).
    var snowSegments: [ClosedRange<CGFloat>]?
    var heightmap: SnowCapHeightmap
    let capNode: SnowCapNode
    var dirty = true
    var forceRedraw = true
    var lastRedrawTime: TimeInterval = -10

    init(id: SnowSurfaceID, layout: SurfaceLayout, localX: CGFloat, localY: CGFloat, width: CGFloat, heightmap: SnowCapHeightmap, capNode: SnowCapNode, visibleSegments: [ClosedRange<CGFloat>]?, snowSegments: [ClosedRange<CGFloat>]?) {
        self.id = id
        self.layout = layout
        self.localX = localX
        self.localY = localY
        self.width = width
        self.isLive = layout.isLive
        self.isBackground = layout.isBackground
        self.visibleSegments = visibleSegments
        self.snowSegments = snowSegments
        self.heightmap = heightmap
        self.capNode = capNode
    }
}

private final class SnowStructureRuntime {
    let id: UUID
    var isSnowman: Bool
    let surface: SnowSurfaceID
    var anchorX: CGFloat
    var model: PlacedSnowStack
    var stackNode: SnowStackNode?
    var snowmanNode: SnowmanNode?
    var basePosition: CGPoint = .zero
    var tierCenters: [CGPoint] = []
    var maxRadius: CGFloat = 10
    /// Active lifetime in seconds (only counts while the scene is running).
    var age: TimeInterval = 0
    /// Creation order used to evict the oldest snowman when the limit is exceeded.
    var serial: UInt64 = 0

    init(id: UUID, isSnowman: Bool, surface: SnowSurfaceID, anchorX: CGFloat, model: PlacedSnowStack, stackNode: SnowStackNode?, snowmanNode: SnowmanNode?) {
        self.id = id
        self.isSnowman = isSnowman
        self.surface = surface
        self.anchorX = anchorX
        self.model = model
        self.stackNode = stackNode
        self.snowmanNode = snowmanNode
    }
}

private struct HeldBall {
    var center: CGPoint
    var grabOffset: CGVector
    var radius: CGFloat
    var isTouching: Bool
    var snappedStackID: UUID?
    let node: SnowballNode
}

private struct ProjectileRuntime {
    var model: SnowballProjectile
    let node: SnowballNode
}

private final class FxParticle {
    let node: SKNode
    var velocity: CGVector
    var age: TimeInterval = 0
    let lifetime: TimeInterval
    let gravity: CGFloat
    let fade: Bool

    init(node: SKNode, velocity: CGVector, lifetime: TimeInterval, gravity: CGFloat, fade: Bool) {
        self.node = node
        self.velocity = velocity
        self.lifetime = lifetime
        self.gravity = gravity
        self.fade = fade
    }
}

private struct PenguinLedge: Equatable {
    let surface: SnowSurfaceID?
    let localX: CGFloat
    let hardY: CGFloat
    let width: CGFloat

    var minX: CGFloat { localX + 12 }
    var maxX: CGFloat { localX + max(12, width - 12) }
    var midX: CGFloat { (minX + maxX) / 2 }
    var span: CGFloat { max(0, maxX - minX) }
}

private struct PenguinRelocation {
    let start: CGPoint
    let targetX: CGFloat
    let targetSurface: SnowSurfaceID?
    var elapsed: TimeInterval = 0
    let duration: TimeInterval
}

private struct PenguinPointerDown {
    let startPoint: CGPoint
    let grabOffset: CGVector
    var didGrab: Bool
}

private final class PenguinRuntime {
    let node: PenguinNode
    var fsm = PenguinStateMachine()
    var position: CGPoint = .zero
    var facing: CGFloat = 1
    var ledge: PenguinLedge?
    var relocation: PenguinRelocation?
    var ignoredSnowmen: Set<UUID> = []
    var patrolTimeLeft: TimeInterval = 14
    var fallVelocity: CGVector = .zero
    var fallLandingSurface: SnowSurfaceID?
    var fallLandingX: CGFloat = 0
    var fallStartY: CGFloat = 0
    var fallStartVelocityY: CGFloat = 0
    var isBodyFalling = false
    var isWalking = false
    var lastState: PenguinState = .idle
    var buriedSurface: SnowSurfaceID?
    var autonomousCooldown: TimeInterval = 12
    var nervousCooldown: TimeInterval = 0
    var meltNervousCooldown: TimeInterval = 20
    var shakingCooldown: TimeInterval = 22
    var shovelCooldown: TimeInterval = 12
    var admireCooldown: TimeInterval = 16
    var buildStageTimer: TimeInterval = 0
    var trailTimer: TimeInterval = 0
    var fxTimer: TimeInterval = 0
    var dragSamples: [PointerSample] = []

    init(size: Double) {
        self.node = PenguinNode(size: size)
        // Randomised, spaced-out action timers so behaviours feel organic and not constant.
        self.patrolTimeLeft = TimeInterval.random(in: 12...26)
        self.autonomousCooldown = TimeInterval.random(in: 10...22)
        self.meltNervousCooldown = TimeInterval.random(in: 14...30)
        self.shakingCooldown = TimeInterval.random(in: 16...34)
        self.shovelCooldown = TimeInterval.random(in: 8...18)
        self.admireCooldown = TimeInterval.random(in: 12...26)
    }
}

/// Per-display SpriteKit scene. It owns snow caps, placed snowballs, snowmen, thrown snowballs,
/// the penguin and transient particle effects for one screen. All logic is driven by frame updates
/// from SKView; there are no timers or polling loops here.
final class InteractiveScene: SKScene {
    let screen: ScreenDescriptor

    var onReasonsChanged: ((InteractionReasons) -> Void)?
    var onStructuresChanged: (() -> Void)?

    private(set) var currentReasons: InteractionReasons = []
    private(set) var cachedInteractiveBounds: CGRect = .null

    private let worldContainer = SKNode()
    private let capContainer = SKNode()
    private let structureContainer = SKNode()
    private let activeLayer = SKNode()
    private let fxLayer = SKNode()
    private let worldMaskNode = SKShapeNode()
    private let fxMaskNode = SKShapeNode()

    private var settings = SnowSettings()
    private var energyProfile: EnergyProfile = .normal
    private var surfaces: [SnowSurfaceID: SurfaceRuntime] = [:]
    private var structures: [UUID: SnowStructureRuntime] = [:]
    private var holeLocalRect: CGRect?
    private var lastReportedSummary: SceneStructureSummary = .empty

    private var lastUpdateTime: TimeInterval?
    private var heldBall: HeldBall?
    private var pointerSamples: [PointerSample] = []
    private var projectiles: [ProjectileRuntime] = []
    private var fxParticles: [FxParticle] = []

    private var penguin: PenguinRuntime?
    private var penguinEnabled = false
    private var penguinPointerDown: PenguinPointerDown?
    private var penguinDragSamples: [PointerSample] = []

    private var assemblyTimeLeft: TimeInterval = 0
    private var snowmanInteractionTimeLeft: TimeInterval = 0
    private var destructionTimeLeft: TimeInterval = 0
    private var nextStructureSerial: UInt64 = 0
    private var windowMotionTimeLeft: TimeInterval = 0

    private let projectileGravity: CGFloat = 900
    private let fallGravity: CGFloat = 1000

    /// Scene-local y of the bottom of the top menu bar; caps, snowmen and the penguin are clipped
    /// to stay below it so snow never draws over the menu bar.
    private var topClipLocalY: CGFloat {
        let localTop = screen.visibleFrame.maxY - screen.frame.minY
        return min(size.height, max(1, localTop))
    }

    /// Top of the reserved Dock area (or screen bottom). The bottom fallback ledge uses this
    /// line so the penguin never walks across the Dock's icons in front of the bar.
    private var safeBottomLocalY: CGFloat {
        let localBottom = screen.visibleFrame.minY - screen.frame.minY
        return min(max(0, localBottom), topClipLocalY)
    }

    init(screen: ScreenDescriptor) {
        self.screen = screen
        super.init(size: CGSize(width: max(1, screen.frame.width), height: max(1, screen.frame.height)))
        self.scaleMode = .resizeFill
        self.anchorPoint = .zero
        self.backgroundColor = .clear
        buildSceneGraph()
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func buildSceneGraph() {
        worldContainer.zPosition = 10
        addChild(worldContainer)

        for mask in [worldMaskNode, fxMaskNode] {
            mask.fillColor = .white
            mask.strokeColor = .clear
            mask.isAntialiased = false
        }

        let crop = SKCropNode()
        crop.maskNode = worldMaskNode
        crop.zPosition = 10
        worldContainer.addChild(crop)

        capContainer.zPosition = 10
        structureContainer.zPosition = 20
        crop.addChild(capContainer)
        crop.addChild(structureContainer)

        // The penguin/held balls stay unmasked so dragging them over the focused window remains
        // visible; only world snow caps/structures and emitted FX particles are clipped behind it.
        activeLayer.zPosition = 30
        addChild(activeLayer)

        let fxCrop = SKCropNode()
        fxCrop.maskNode = fxMaskNode
        fxCrop.zPosition = 40
        fxLayer.zPosition = 0
        fxCrop.addChild(fxLayer)
        addChild(fxCrop)

        updateWorldMask()
    }

    // MARK: - Public configuration

    func resetClock() {
        lastUpdateTime = nil
    }

    /// Cancels transient pointer/projectile state on full pause while keeping snow caps and snowmen.
    func suspendInteractions() {
        if let penguin, case .grabbed = penguin.fsm.state {
            applyPenguinEffects(penguin.fsm.handle(.released(startY: penguin.position.y, velocityY: 0)))
        }
        if let held = heldBall {
            held.node.removeFromParent()
            heldBall = nil
        }
        pointerSamples.removeAll()
        penguinPointerDown = nil
        penguinDragSamples.removeAll()
        hideAllSnapHighlights(except: nil)
        hideAllGhostPreviews()
        for projectile in projectiles {
            projectile.node.removeFromParent()
        }
        projectiles.removeAll()
        assemblyTimeLeft = 0
        snowmanInteractionTimeLeft = 0
        destructionTimeLeft = 0
        windowMotionTimeLeft = 0
        lastUpdateTime = nil
        notifyReasonsIfChanged()
    }

    func applySettings(_ newSettings: SnowSettings) {
        let old = settings
        settings = newSettings
        if old.penguinSize != newSettings.penguinSize {
            penguin?.node.setSize(newSettings.penguinSize)
            rebuildInteractiveBounds()
        }
        if newSettings.focusBehavior == .bare {
            clearActiveWindowCaps()
        }
        if old.snowmanLimit != newSettings.snowmanLimit {
            enforceSnowmanLimit()
        }
    }

    func applyEnergyProfile(_ profile: EnergyProfile) {
        energyProfile = profile
    }

    func setActiveWindowHole(_ localRect: CGRect?) {
        let bounds = CGRect(origin: .zero, size: size)
        if let localRect {
            let clipped = localRect.intersection(bounds)
            holeLocalRect = (!clipped.isNull && clipped.width > 0.5 && clipped.height > 0.5) ? clipped : nil
        } else {
            holeLocalRect = nil
        }
        updateWorldMask()
        rebuildInteractiveBounds()
    }

    private func updateWorldMask() {
        // The world layer is clipped to the area below the menu bar as well.
        let bounds = CGRect(x: 0, y: 0, width: size.width, height: topClipLocalY)
        let path = CGMutablePath()

        guard let hole = holeLocalRect,
              hole.width > 0.5,
              hole.height > 0.5,
              hole.intersects(bounds) else {
            // No active window: the whole layer is visible.
            path.addRect(bounds)
            worldMaskNode.path = path
            fxMaskNode.path = path
            return
        }

        let clipped = hole.intersection(bounds)
        guard !clipped.isNull, clipped.width > 0.5, clipped.height > 0.5 else {
            path.addRect(bounds)
            worldMaskNode.path = path
            fxMaskNode.path = path
            return
        }
        // SKShapeNode has no even-odd fill rule, so the crop mask is built from four
        // non-overlapping rectangles forming a rectangular ring around the active window.
        let left = CGRect(x: bounds.minX, y: bounds.minY, width: max(0, clipped.minX - bounds.minX), height: bounds.height)
        let right = CGRect(x: clipped.maxX, y: bounds.minY, width: max(0, bounds.maxX - clipped.maxX), height: bounds.height)
        let bottom = CGRect(x: clipped.minX, y: bounds.minY, width: clipped.width, height: max(0, clipped.minY - bounds.minY))
        let top = CGRect(x: clipped.minX, y: clipped.maxY, width: clipped.width, height: max(0, bounds.maxY - clipped.maxY))

        for rect in [left, right, bottom, top] where rect.width > 0.01 && rect.height > 0.01 {
            path.addRect(rect)
        }
        // Also clip transient particle effects behind the focused window so snow bursts/drops do
        // not draw over the newly focused window after focus changes.
        worldMaskNode.path = path
        fxMaskNode.path = path
    }

    var hasContent: Bool {
        !surfaces.isEmpty || !structures.isEmpty || penguinEnabled
    }

    var structureSummary: SceneStructureSummary {
        SceneStructureSummary(
            surfaceIDs: Set(structures.values.map(\.surface)),
            totalCount: structures.count,
            snowmanCount: structures.values.filter(\.isSnowman).count
        )
    }

    // MARK: - Surface layouts

    func applyLayouts(_ layouts: [SurfaceLayout]) {
        // Live drag frames arrive every display refresh; disable implicit Core Animation actions
        // so SnowCapNode/SnowmanNode positions and paths update directly without interpolation.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        var incoming: [SnowSurfaceID: SurfaceLayout] = [:]
        for layout in layouts {
            incoming[layout.id] = layout
        }

        for id in Array(surfaces.keys) where incoming[id] == nil {
            removeSurfaceInternal(id)
        }

        for (id, layout) in incoming {
            if let runtime = surfaces[id] {
                updateSurface(runtime, layout: layout)
            } else {
                addSurface(id: id, layout: layout)
            }
        }

        refreshAllStructures()
        structuresDidMutate()
        rebuildInteractiveBounds()
        notifyReasonsIfChanged()
    }

    private func localSegments(from global: [ClosedRange<CGFloat>]?, baseX: CGFloat, width: CGFloat) -> [ClosedRange<CGFloat>]? {
        guard let global else { return nil }
        let safeWidth = max(1, width)
        let local: [ClosedRange<CGFloat>] = global.compactMap { segment in
            let lower = max(0, segment.lowerBound - baseX)
            let upper = min(safeWidth, segment.upperBound - baseX)
            guard upper - lower > 0.5 else { return nil }
            return lower...upper
        }.sorted { $0.lowerBound < $1.lowerBound }
        return local
    }

    private func effectiveSnowSegments(for runtime: SurfaceRuntime) -> [ClosedRange<CGFloat>]? {
        runtime.snowSegments ?? runtime.visibleSegments
    }

    private func addSurface(id: SnowSurfaceID, layout: SurfaceLayout) {
        let width = max(1, layout.width)
        let heightmap = SnowCapHeightmap(width: width)
        let capNode = SnowCapNode()
        // Dock snow rests on the Dock's top ledge without draping over the Dock bar.
        capNode.drape = !id.isDock
        let localX = layout.baseX - screen.frame.minX
        let localY = layout.topY - screen.frame.minY
        let runtime = SurfaceRuntime(
            id: id,
            layout: layout,
            localX: localX,
            localY: localY,
            width: width,
            heightmap: heightmap,
            capNode: capNode,
            visibleSegments: localSegments(from: layout.visibleXSegments, baseX: layout.baseX, width: width),
            snowSegments: localSegments(from: layout.snowXSegments, baseX: layout.baseX, width: width)
        )
        capNode.position = CGPoint(x: localX, y: localY)
        capNode.update(heightmap: heightmap)
        capContainer.addChild(capNode)
        surfaces[id] = runtime
    }

    private func updateSurface(_ runtime: SurfaceRuntime, layout: SurfaceLayout) {
        let oldLocalX = runtime.localX
        let oldLocalY = runtime.localY
        let oldEffectiveSnow = effectiveSnowSegments(for: runtime)
        let oldWidth = runtime.width

        runtime.layout = layout
        runtime.localX = layout.baseX - screen.frame.minX
        runtime.localY = layout.topY - screen.frame.minY
        runtime.width = max(1, layout.width)
        runtime.isLive = layout.isLive
        runtime.isBackground = layout.isBackground
        runtime.visibleSegments = localSegments(from: layout.visibleXSegments, baseX: layout.baseX, width: runtime.width)
        runtime.snowSegments = localSegments(from: layout.snowXSegments, baseX: layout.baseX, width: runtime.width)
        let newEffectiveSnow = effectiveSnowSegments(for: runtime)

        let deltaX = runtime.localX - oldLocalX
        let deltaY = runtime.localY - oldLocalY
        let movedDistance = hypot(deltaX, deltaY)
        let resized = abs(oldWidth - runtime.width) > 0.5

        if abs(runtime.heightmap.width - runtime.width) > 0.5 {
            runtime.heightmap.resample(toWidth: runtime.width)
        }

        var heightmapChanged = resized
        var removedByTruncate: Float = 0

        // Background windows and Dock cap: snow in newly covered/occluded segments is truncated.
        if let segments = newEffectiveSnow, segments != oldEffectiveSnow {
            removedByTruncate = runtime.heightmap.truncate(outside: segments)
            if removedByTruncate > 0.001 {
                heightmapChanged = true
            }
        } else if newEffectiveSnow == nil, oldEffectiveSnow != nil {
            // Edge became fully visible again; nothing to truncate.
        }

        // Window dragging: shed snow proportionally to movement distance/speed and emit light
        // falling particles along the surface. Structures and penguin move immediately.
        if case .window = runtime.id, movedDistance > 0.35 {
            let estimatedSpeed = movedDistance * 60
            let removed = runtime.heightmap.shed(windowDistance: movedDistance, speed: estimatedSpeed)
            if removed > 0.001 {
                heightmapChanged = true
                let particleCount = min(4, max(1, Int(movedDistance / 12)))
                spawnWindowEdgeShedParticles(runtime: runtime, count: particleCount)
            }
            if let penguin, penguin.ledge?.surface == runtime.id, !penguin.isBodyFalling {
                // Keep the penguin glued to its moving window without waiting for the next tick.
                penguin.position.x += deltaX
                penguin.position.y += deltaY
                penguin.node.position = penguin.position
            }
            // Keep rendering at interaction FPS while the window glides so motion stays smooth.
            windowMotionTimeLeft = max(windowMotionTimeLeft, 0.3)
        }

        if removedByTruncate > 0.001 {
            spawnTrimmedSnowParticles(runtime: runtime, count: 3)
        }

        runtime.capNode.position = CGPoint(x: runtime.localX, y: runtime.localY)
        runtime.dirty = true
        runtime.forceRedraw = true
        if heightmapChanged {
            runtime.capNode.update(heightmap: runtime.heightmap)
        }
        refreshStructures(on: runtime.id)
        if let penguin, penguin.ledge?.surface == runtime.id {
            penguin.ledge = PenguinLedge(
                surface: runtime.id,
                localX: runtime.localX,
                hardY: runtime.localY,
                width: runtime.width
            )
        }
    }

    private func removeSurfaceInternal(_ id: SnowSurfaceID) {
        if let runtime = surfaces.removeValue(forKey: id) {
            if runtime.heightmap.peakHeight > 0.3 {
                collapseSurfaceSnow(runtime)
            } else {
                runtime.capNode.removeFromParent()
            }
        }
        removeStructuresInternal(on: id)
    }

    /// When a window minimizes/disappears, its snow cap crumbles: the cap slides down and fades
    /// while a curtain of snow particles falls below the old top edge instead of freezing in place.
    private func collapseSurfaceSnow(_ runtime: SurfaceRuntime) {
        let capNode = runtime.capNode
        capNode.removeAllActions()
        let peak = CGFloat(runtime.heightmap.peakHeight)
        let fallDistance = min(120, max(20, peak * 1.4 + 14))
        let duration: TimeInterval = 0.45
        let move = SKAction.moveBy(x: 0, y: -fallDistance, duration: duration)
        move.timingMode = .easeIn
        let fade = SKAction.fadeOut(withDuration: duration)
        capNode.run(SKAction.sequence([SKAction.group([move, fade]), SKAction.removeFromParent()]), withKey: "surfaceCollapse")

        let sampleCount = max(6, min(140, Int(runtime.width / 10)))
        for index in 0..<sampleCount {
            let localX = (CGFloat(index) + 0.5) / CGFloat(sampleCount) * runtime.width
            let height = CGFloat(runtime.heightmap.height(atX: localX))
            guard height > 0.2 else { continue }
            let count = min(3, max(1, Int(height / 9)))
            for _ in 0..<count {
                let point = CGPoint(
                    x: runtime.localX + localX + CGFloat.random(in: -4...4),
                    y: min(topClipLocalY - 1, runtime.localY + CGFloat.random(in: 0...height))
                )
                let velocity = CGVector(
                    dx: CGFloat.random(in: -26...26),
                    dy: -CGFloat.random(in: 8...70)
                )
                spawnSmallSnowParticle(
                    at: point,
                    velocity: velocity,
                    radius: CGFloat.random(in: 1.2...2.9),
                    lifetime: TimeInterval.random(in: 0.55...1.05),
                    gravity: -640
                )
            }
        }
    }

    private func clearActiveWindowCaps() {
        for runtime in surfaces.values where runtime.isLive && !runtime.isBackground {
            if case .window = runtime.id, !runtime.heightmap.isEmpty {
                runtime.heightmap.clearAll()
                runtime.dirty = true
                runtime.forceRedraw = true
                refreshStructures(on: runtime.id)
            }
        }
    }

    // MARK: - Structures

    private func addStructure(model: PlacedSnowStack, anchorX: CGFloat) {
        let runtime: SnowStructureRuntime
        if model.isComplete, let appearance = model.appearance {
            let node = SnowmanNode(radii: model.radii, appearance: appearance)
            structureContainer.addChild(node)
            runtime = SnowStructureRuntime(
                id: model.id,
                isSnowman: true,
                surface: model.surface,
                anchorX: anchorX,
                model: model,
                stackNode: nil,
                snowmanNode: node
            )
        } else {
            let node = SnowStackNode(radii: model.radii)
            structureContainer.addChild(node)
            runtime = SnowStructureRuntime(
                id: model.id,
                isSnowman: false,
                surface: model.surface,
                anchorX: anchorX,
                model: model,
                stackNode: node,
                snowmanNode: nil
            )
        }
        runtime.age = 0
        runtime.serial = nextStructureSerial
        nextStructureSerial += 1
        structures[model.id] = runtime
        refreshStructure(runtime)
        if runtime.isSnowman {
            enforceSnowmanLimit()
        }
    }

    private func enforceSnowmanLimit() {
        let limit = settings.snowmanLimitCount
        let snowmen = structures.values
            .filter(\.isSnowman)
            .sorted { $0.serial < $1.serial }
        let excess = snowmen.count - limit
        guard excess > 0 else { return }
        for structure in snowmen.prefix(excess) {
            destroyStructure(structure.id, burstCount: 14)
        }
    }

    private func updateSnowmanAging(deltaTime dt: TimeInterval) {
        let lifetime = settings.snowmanLifetimeSeconds
        var expired: [UUID] = []
        for structure in structures.values where structure.isSnowman {
            structure.age += dt
            if lifetime > 0, structure.age >= lifetime {
                expired.append(structure.id)
            }
        }
        for id in expired {
            destroyStructure(id, burstCount: 14)
        }
    }

    private func refreshStructure(_ structure: SnowStructureRuntime) {
        guard let runtime = surfaces[structure.surface] else { return }
        structure.anchorX = min(max(structure.anchorX, 0), max(0, runtime.width))
        structure.model.anchorX = structure.anchorX

        let snowHeight = CGFloat(runtime.heightmap.height(atX: structure.anchorX))
        let base = CGPoint(x: runtime.localX + structure.anchorX, y: runtime.localY + snowHeight)
        structure.basePosition = base
        structure.maxRadius = structure.model.radii.max() ?? 10

        let relativeCenters = SnowmanBuilder.relativeTierCenters(radii: structure.model.radii)
        structure.tierCenters = relativeCenters.map { CGPoint(x: base.x + $0.x, y: base.y + $0.y) }

        if structure.isSnowman {
            structure.snowmanNode?.position = base
        } else {
            structure.stackNode?.position = base
        }
    }

    private func refreshStructures(on surfaceID: SnowSurfaceID) {
        for structure in structures.values where structure.surface == surfaceID {
            refreshStructure(structure)
        }
    }

    private func refreshAllStructures() {
        for structure in structures.values {
            refreshStructure(structure)
        }
    }

    private func removeStructuresInternal(on surfaceID: SnowSurfaceID) {
        let ids = structures.values.filter { $0.surface == surfaceID }.map(\.id)
        for id in ids {
            if let structure = structures.removeValue(forKey: id) {
                structure.stackNode?.removeFromParent()
                structure.snowmanNode?.removeFromParent()
            }
            if heldBall?.snappedStackID == id {
                heldBall?.snappedStackID = nil
            }
        }
    }

    private func structuresDidMutate() {
        rebuildInteractiveBounds()
        let summary = structureSummary
        if summary != lastReportedSummary {
            lastReportedSummary = summary
            onStructuresChanged?()
        }
    }

    func clearAllSnowStructures() {
        guard !structures.isEmpty else { return }
        for structure in structures.values {
            structure.stackNode?.removeFromParent()
            structure.snowmanNode?.removeFromParent()
        }
        structures.removeAll()
        heldBall?.snappedStackID = nil
        assemblyTimeLeft = 0
        snowmanInteractionTimeLeft = 0
        destructionTimeLeft = 0
        structuresDidMutate()
        notifyReasonsIfChanged()
    }

    // MARK: - Frame update

    override func update(_ currentTime: TimeInterval) {
        let dt: TimeInterval
        if let last = lastUpdateTime {
            dt = min(max(currentTime - last, 0), 0.06)
        } else {
            dt = 0
        }
        lastUpdateTime = currentTime

        if dt > 0 {
            updateCaps(deltaTime: dt)
            redrawDirtyCaps(currentTime: currentTime)
            updateProjectiles(deltaTime: dt)
            updateFx(deltaTime: dt)
            decrementTimers(deltaTime: dt)
            updateSnowmanAging(deltaTime: dt)
            updatePenguin(deltaTime: dt)
        }

        rebuildInteractiveBounds()
        notifyReasonsIfChanged()
    }

    private func updateCaps(deltaTime dt: TimeInterval) {
        for runtime in surfaces.values where runtime.isLive {
            let before = runtime.heightmap.snowArea

            switch runtime.id {
            case .dock:
                if settings.capActive {
                    runtime.heightmap.accumulate(
                        deltaTime: dt,
                        rate: settings.capAccumulationRate,
                        segments: effectiveSnowSegments(for: runtime)
                    )
                }
            case .window:
                if runtime.isBackground {
                    // Background windows snow independently of the focused-window behavior and
                    // only along their uncovered top-edge segments.
                    if settings.capActive {
                        runtime.heightmap.accumulate(
                            deltaTime: dt,
                            rate: settings.capAccumulationRate,
                            segments: effectiveSnowSegments(for: runtime)
                        )
                    }
                } else {
                    switch settings.focusBehavior {
                    case .accumulate:
                        if settings.capActive {
                            runtime.heightmap.accumulate(
                                deltaTime: dt,
                                rate: settings.capAccumulationRate,
                                segments: effectiveSnowSegments(for: runtime)
                            )
                        }
                    case .melt:
                        runtime.heightmap.melt(deltaTime: dt, rate: settings.capMeltRate)
                    case .bare:
                        if !runtime.heightmap.isEmpty {
                            runtime.heightmap.clearAll()
                        }
                    }
                }
            }

            if abs(runtime.heightmap.snowArea - before) > 0.0001 {
                runtime.dirty = true
                refreshStructures(on: runtime.id)
            }
        }
    }

    private func redrawDirtyCaps(currentTime: TimeInterval) {
        let hz = max(1.0, energyProfile.capRedrawHz)
        let interval = 1.0 / hz
        for runtime in surfaces.values where runtime.dirty {
            if runtime.forceRedraw || currentTime - runtime.lastRedrawTime >= interval - 0.001 {
                runtime.capNode.update(heightmap: runtime.heightmap)
                runtime.dirty = false
                runtime.forceRedraw = false
                runtime.lastRedrawTime = currentTime
            }
        }
    }

    private func decrementTimers(deltaTime dt: TimeInterval) {
        assemblyTimeLeft = max(0, assemblyTimeLeft - dt)
        snowmanInteractionTimeLeft = max(0, snowmanInteractionTimeLeft - dt)
        destructionTimeLeft = max(0, destructionTimeLeft - dt)
        windowMotionTimeLeft = max(0, windowMotionTimeLeft - dt)
    }

    // MARK: - Reasons / FPS

    private func computeReasons() -> InteractionReasons {
        var reasons: InteractionReasons = []
        if heldBall != nil { reasons.insert(.rollingSnowball) }
        if !projectiles.isEmpty { reasons.insert(.snowballFlight) }
        if assemblyTimeLeft > 0 { reasons.insert(.snowmanAssembly) }
        if snowmanInteractionTimeLeft > 0 { reasons.insert(.snowmanInteraction) }
        if destructionTimeLeft > 0 { reasons.insert(.snowmanDestruction) }
        if windowMotionTimeLeft > 0 { reasons.insert(.windowMotion) }
        if let penguin, penguin.fsm.wantsHighFPS { reasons.insert(.penguinInteraction) }
        return reasons
    }

    private func notifyReasonsIfChanged() {
        let reasons = computeReasons()
        guard reasons != currentReasons else { return }
        currentReasons = reasons
        onReasonsChanged?(reasons)
    }

    // MARK: - Hit-testing / click-through

    func isInteractive(at point: CGPoint) -> Bool {
        if let hole = holeLocalRect, hole.contains(point) {
            return false
        }
        if point.y > topClipLocalY + 2 {
            return false
        }
        if let penguin, penguinHitRect(penguin).insetBy(dx: -3, dy: -3).contains(point) {
            return true
        }
        // Snowmen and unfinished snowball stacks.
        for structure in structures.values {
            for (index, center) in structure.tierCenters.enumerated() {
                let radius = index < structure.model.radii.count ? structure.model.radii[index] : 10
                if Collision2D.circlesOverlap(point, 3, center, radius + 2) {
                    return true
                }
            }
        }
        // Snowballs in flight / held.
        if let held = heldBall, Collision2D.circlesOverlap(point, 3, held.center, held.radius + 2) {
            return true
        }
        for projectile in projectiles {
            if Collision2D.circlesOverlap(point, 3, projectile.model.position, projectile.model.radius + 2) {
                return true
            }
        }
        // Snow caps / snowballs ready to be rolled.
        return liveCapSurface(at: point) != nil
    }

    /// Whether the point hits the penguin; used for the right-click context menu.
    func isPenguinHit(at point: CGPoint) -> Bool {
        guard let penguin else { return false }
        return penguinHitRect(penguin).insetBy(dx: -4, dy: -4).contains(point)
    }

    func updateCursor(_ point: CGPoint?) {
        guard let penguin else { return }
        // While dragging the penguin the pointer remains over it; do not start hover attention.
        if penguinPointerDown != nil { return }
        let hoverNow = point.map { penguinHitRect(penguin).insetBy(dx: -4, dy: -4).contains($0) } ?? false
        guard hoverNow != penguin.fsm.hovered else { return }
        applyPenguinEffects(penguin.fsm.handle(hoverNow ? .cursorEntered : .cursorExited))
        rebuildInteractiveBounds()
        notifyReasonsIfChanged()
    }

    private func isVisibleLocalX(_ capX: CGFloat, on runtime: SurfaceRuntime) -> Bool {
        guard let segments = runtime.visibleSegments else { return true }
        return segments.contains { $0.contains(capX) }
    }

    private func liveCapSurface(at point: CGPoint) -> SurfaceRuntime? {
        for runtime in surfaces.values where runtime.isLive {
            let capX = point.x - runtime.localX
            guard capX >= 0, capX <= runtime.width else { continue }
            guard isVisibleLocalX(capX, on: runtime) else { continue }
            let height = CGFloat(runtime.heightmap.height(atX: capX))
            guard height > 1.5 else { continue }
            let snowTop = runtime.localY + height
            if point.y >= runtime.localY + max(1.0, height * 0.22), point.y <= snowTop + 8 {
                return runtime
            }
        }
        return nil
    }

    private func rebuildInteractiveBounds() {
        var bounds = CGRect.null

        for runtime in surfaces.values where runtime.isLive {
            let peak = CGFloat(runtime.heightmap.peakHeight)
            guard peak > 1.0 else { continue }
            let rect = CGRect(
                x: runtime.localX - 4,
                y: runtime.localY - 2,
                width: runtime.width + 8,
                height: peak + 12
            )
            bounds = bounds.union(rect)
        }

        if let penguin {
            bounds = bounds.union(penguinHitRect(penguin).insetBy(dx: -4, dy: -4))
        }

        for structure in structures.values {
            for (index, center) in structure.tierCenters.enumerated() {
                let radius = (index < structure.model.radii.count ? structure.model.radii[index] : 10) + 4
                let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                bounds = bounds.union(rect)
            }
        }

        if let hole = holeLocalRect, !bounds.isNull {
            // The hole is excluded in detailed hit-testing; keeping it in the quick bounds only
            // means slightly more detailed checks near the active window.
            _ = hole
        }
        cachedInteractiveBounds = bounds.isNull ? .null : bounds
    }

    // MARK: - Pointer interaction

    func beginInteraction(at point: CGPoint) {
        guard heldBall == nil, penguinPointerDown == nil else { return }

        // 1. Penguin: press may become a drag (grab) or, on release without movement, a happy click.
        if let penguin, penguinHitRect(penguin).insetBy(dx: -4, dy: -4).contains(point) {
            let offset = CGVector(dx: penguin.position.x - point.x, dy: penguin.position.y - point.y)
            penguinPointerDown = PenguinPointerDown(startPoint: point, grabOffset: offset, didGrab: false)
            penguinDragSamples = [PointerSample(time: CACurrentMediaTime(), point: point)]
            notifyReasonsIfChanged()
            return
        }

        // 2. Completed snowman wobble.
        if let foundSnowman = snowman(at: point) {
            foundSnowman.snowmanNode?.playWobble()
            snowmanInteractionTimeLeft = max(snowmanInteractionTimeLeft, 0.65)
            spawnEmoji("❤️", at: foundSnowman.basePosition, count: 1, yOffset: (foundSnowman.maxRadius * 3 + 18))
            notifyReasonsIfChanged()
            return
        }

        // 3. New base snowball on a live snow cap.
        guard let surface = liveCapSurface(at: point) else { return }
        let capX = point.x - surface.localX
        let snowTop = surface.localY + CGFloat(surface.heightmap.height(atX: capX))
        let radius = SnowballRolling.minimumRadius
        let center = CGPoint(x: point.x, y: snowTop + radius * 0.75)

        let node = SnowballNode(radius: radius)
        node.position = center
        node.zPosition = 200
        activeLayer.addChild(node)

        let grabOffset = CGVector(dx: center.x - point.x, dy: center.y - point.y)
        heldBall = HeldBall(
            center: center,
            grabOffset: grabOffset,
            radius: radius,
            isTouching: true,
            snappedStackID: nil,
            node: node
        )
        pointerSamples = [PointerSample(time: CACurrentMediaTime(), point: point)]
        notifyReasonsIfChanged()
    }

    func updateInteraction(to point: CGPoint) {
        if penguinPointerDown != nil {
            updatePenguinPointerDrag(to: point)
            return
        }
        guard var held = heldBall else { return }

        let now = CACurrentMediaTime()
        recordPointerSample(PointerSample(time: now, point: point))

        let previousCenter = held.center
        let target = CGPoint(x: point.x + held.grabOffset.dx, y: point.y + held.grabOffset.dy)
        held.center = target
        held.isTouching = false

        updateGhostPreviews(for: held)

        // Magnetic snap over an existing stack.
        var snapID: UUID?
        var snapCenter: CGPoint?
        for structure in structures.values where !structure.isSnowman {
            guard let surface = surfaces[structure.surface] else { continue }
            let base = CGPoint(
                x: surface.localX + structure.anchorX,
                y: surface.localY + CGFloat(surface.heightmap.height(atX: structure.anchorX))
            )
            if let snap = SnowmanBuilder.snapDecision(
                ballCenter: target,
                ballRadius: held.radius,
                over: structure.model,
                anchorX: base.x,
                baseY: base.y
            ) {
                snapID = snap.stackID
                snapCenter = snap.socketCenter
                break
            }
        }

        if let snapID, let snapCenter {
            if held.snappedStackID != snapID {
                hideAllSnapHighlights(except: snapID)
            }
            held.snappedStackID = snapID
            held.center = snapCenter
            held.node.setSmartCapped(false)
            if let stack = structures[snapID], let stackNode = stack.stackNode {
                let relative = CGPoint(x: snapCenter.x - stackNode.position.x, y: snapCenter.y - stackNode.position.y)
                stackNode.showSnapHighlight(center: relative, ballRadius: held.radius)
            }
        } else {
            if held.snappedStackID != nil {
                hideAllSnapHighlights(except: nil)
            }
            held.snappedStackID = nil

            // Roll over a live snow cap.
            var touchedSurface = false
            for surface in surfaces.values where surface.isLive {
                let capX = held.center.x - surface.localX
                guard capX >= -held.radius, capX <= surface.width + held.radius else { continue }
                let snowTop = surface.localY + CGFloat(surface.heightmap.height(atX: capX))
                let bottom = held.center.y - held.radius
                guard bottom <= snowTop + 3.0, held.center.y >= surface.localY - held.radius * 0.5 else { continue }

                touchedSurface = true
                held.isTouching = true
                held.center.y = surface.localY + CGFloat(surface.heightmap.height(atX: capX)) + held.radius - SnowballRolling.contactSink

                // Smart snowman cap: an unfinished large base (or large+medium stack) on this
                // surface limits how far a newly rolled ball may grow.
                let smartCap = rollingCapCeiling(for: surface.id)
                if let smartCap, held.radius > smartCap {
                    held.radius = smartCap
                    held.node.setRadius(smartCap)
                }

                let horizontalMove = abs(held.center.x - previousCenter.x)
                if horizontalMove > 0.05 {
                    let capacity = SnowballRolling.remainingCapacityArea(from: held.radius, cap: smartCap)
                    // At the cap/maximum size the ball still carves snow under it, it just cannot grow.
                    let allowedArea: Float? = capacity > 0.5 ? capacity : nil
                    let removed = surface.heightmap.removeSnow(
                        atX: capX,
                        radius: SnowballRolling.footprintRadius(for: held.radius),
                        maxArea: allowedArea
                    )
                    if removed > 0 {
                        let newRadius = SnowballRolling.radius(
                            afterCollectingArea: removed,
                            currentRadius: held.radius,
                            cap: smartCap
                        )
                        held.radius = newRadius
                        held.node.setRadius(newRadius)
                        surface.dirty = true
                        surface.forceRedraw = true
                        refreshStructures(on: surface.id)
                        let updatedHeight = CGFloat(surface.heightmap.height(atX: capX))
                        held.center.y = surface.localY + updatedHeight + newRadius - SnowballRolling.contactSink
                    }
                }
                let cappedNow: Bool
                if let smartCap {
                    cappedNow = held.radius >= smartCap - 0.05
                } else {
                    cappedNow = false
                }
                held.node.setSmartCapped(cappedNow)

                let dx = held.center.x - previousCenter.x
                held.node.zRotation -= dx / max(4, held.radius)
                break
            }
            if !touchedSurface {
                held.node.setSmartCapped(false)
            }
        }

        held.node.position = held.center
        heldBall = held
    }

    private func rollingCapCeiling(for surfaceID: SnowSurfaceID) -> CGFloat? {
        let stacks = structures.values
            .filter { $0.surface == surfaceID && !$0.isSnowman }
            .map(\.model)
        guard !stacks.isEmpty else { return nil }
        return SnowmanBuilder.rollingCapRadius(for: stacks, on: surfaceID)
    }

    private func updateGhostPreviews(for held: HeldBall) {
        for structure in structures.values where !structure.isSnowman {
            guard let stackNode = structure.stackNode, let surface = surfaces[structure.surface] else { continue }
            let base = CGPoint(
                x: surface.localX + structure.anchorX,
                y: surface.localY + CGFloat(surface.heightmap.height(atX: structure.anchorX))
            )
            let nearHorizontally = abs(held.center.x - base.x) <= 140
            let aboveBase = held.center.y >= base.y - 30
            if nearHorizontally, aboveBase,
               let ghost = SnowmanBuilder.ghostPreviewCenter(
                   for: structure.model,
                   anchorX: base.x,
                   baseY: base.y,
                   rollingRadius: held.radius
               ) {
                let relative = CGPoint(x: ghost.x - stackNode.position.x, y: ghost.y - stackNode.position.y)
                stackNode.showGhostPreview(center: relative, ballRadius: held.radius)
            } else {
                stackNode.hideGhostPreview()
            }
        }
    }

    func endInteraction(at point: CGPoint) {
        if penguinPointerDown != nil {
            finishPenguinPointer(at: point)
            return
        }
        guard let held = heldBall else { return }
        heldBall = nil
        held.node.removeFromParent()

        let now = CACurrentMediaTime()
        recordPointerSample(PointerSample(time: now, point: point))

        // 1. Snap: place the ball onto the highlighted stack.
        if let stackID = held.snappedStackID, let stack = structures[stackID], !stack.isSnowman {
            var model = stack.model
            var rng = SystemRandomNumberGenerator()
            if SnowmanBuilder.appendTier(radius: held.radius, to: &model, using: &rng) {
                stack.model = model
                if model.isComplete, let appearance = model.appearance {
                    stack.stackNode?.removeFromParent()
                    let snowmanNode = SnowmanNode(radii: model.radii, appearance: appearance)
                    structureContainer.addChild(snowmanNode)
                    stack.stackNode = nil
                    stack.snowmanNode = snowmanNode
                    stack.isSnowman = true
                    stack.age = 0
                    stack.serial = nextStructureSerial
                    nextStructureSerial += 1
                    refreshStructure(stack)
                    finishSnowmanAssembly(stack)
                    enforceSnowmanLimit()
                } else {
                    stack.stackNode?.update(radii: model.radii)
                    refreshStructure(stack)
                }
                clearPointerSamples()
                hideAllSnapHighlights(except: nil)
                hideAllGhostPreviews()
                structuresDidMutate()
                notifyReasonsIfChanged()
                return
            }
        }

        // 2. Resting on a live snow cap: gently place it as a new stack.
        if held.isTouching, let surface = liveCapSurface(touchingCenter: held.center, radius: held.radius) {
            let localX = min(max(held.center.x - surface.localX, 0), surface.width)
            var model = PlacedSnowStack(surface: surface.id, anchorX: localX)
            var rng = SystemRandomNumberGenerator()
            _ = SnowmanBuilder.appendTier(radius: held.radius, to: &model, using: &rng)
            addStructure(model: model, anchorX: localX)
            clearPointerSamples()
            hideAllSnapHighlights(except: nil)
            hideAllGhostPreviews()
            structuresDidMutate()
            notifyReasonsIfChanged()
            return
        }

        // 3. Released in the air: throw with the pointer velocity (slow release drops straight down).
        let velocity = SnowballLaunch.velocity(from: pointerSamples)
        let node = SnowballNode(radius: held.radius)
        node.position = held.center
        node.zRotation = held.node.zRotation
        node.zPosition = 200
        activeLayer.addChild(node)
        let model = SnowballProjectile(position: held.center, velocity: velocity, radius: held.radius)
        projectiles.append(ProjectileRuntime(model: model, node: node))
        clearPointerSamples()
        hideAllSnapHighlights(except: nil)
        hideAllGhostPreviews()
        notifyReasonsIfChanged()
    }

    // MARK: - Penguin click / drag-and-drop

    private func updatePenguinPointerDrag(to point: CGPoint) {
        guard var pending = penguinPointerDown, let penguin else { return }
        let now = CACurrentMediaTime()
        recordPenguinDragSample(PointerSample(time: now, point: point))

        if !pending.didGrab {
            let distance = hypot(point.x - pending.startPoint.x, point.y - pending.startPoint.y)
            guard distance > 4 else { return }
            pending.didGrab = true
            penguinPointerDown = pending

            penguin.relocation = nil
            penguin.isBodyFalling = false
            penguin.fallVelocity = .zero
            penguin.buriedSurface = nil
            applyPenguinEffects(penguin.fsm.handle(.grabbed))
        } else {
            penguinPointerDown = pending
        }

        let maxX = max(24, size.width - 24)
        let targetX = clamp(point.x + pending.grabOffset.dx, 24, maxX)
        let targetY = clamp(point.y + pending.grabOffset.dy, 0, topClipLocalY)
        penguin.position = CGPoint(x: targetX, y: targetY)
        penguin.node.position = penguin.position
        penguin.node.setFacing(penguin.facing)
        syncPenguinAnimation(penguin)
        rebuildInteractiveBounds()
        notifyReasonsIfChanged()
    }

    private func finishPenguinPointer(at point: CGPoint) {
        guard let pending = penguinPointerDown, let penguin else {
            penguinPointerDown = nil
            penguinDragSamples.removeAll()
            return
        }
        penguinPointerDown = nil
        recordPenguinDragSample(PointerSample(time: CACurrentMediaTime(), point: point))

        if pending.didGrab {
            let velocityY = recentPenguinDragVelocityY()
            penguinDragSamples.removeAll()
            applyPenguinEffects(penguin.fsm.handle(.released(startY: penguin.position.y, velocityY: velocityY)))
        } else {
            penguinDragSamples.removeAll()
            applyPenguinEffects(penguin.fsm.handle(.clicked))
            if case .petting = penguin.fsm.state {
                penguin.node.playPetBounce()
            }
        }
        syncPenguinNode(penguin)
        rebuildInteractiveBounds()
        notifyReasonsIfChanged()
    }

    private func recordPenguinDragSample(_ sample: PointerSample) {
        penguinDragSamples.append(sample)
        let cutoff = sample.time - 0.2
        while let first = penguinDragSamples.first, first.time < cutoff {
            penguinDragSamples.removeFirst()
        }
    }

    private func recentPenguinDragVelocityY() -> CGFloat {
        guard let last = penguinDragSamples.last else { return 0 }
        let cutoff = last.time - 0.12
        guard let first = penguinDragSamples.first(where: { $0.time >= cutoff }) ?? penguinDragSamples.first else {
            return 0
        }
        let dt = last.time - first.time
        guard dt > 0.005 else { return 0 }
        let vy = (last.point.y - first.point.y) / CGFloat(dt)
        return min(max(vy, -280), 320)
    }

    private func finishSnowmanAssembly(_ stack: SnowStructureRuntime) {
        assemblyTimeLeft = max(assemblyTimeLeft, 0.85)
        if let node = stack.snowmanNode {
            node.setScale(0.72)
            let grow = SKAction.scale(to: 1.0, duration: 0.28)
            grow.timingMode = .easeOut
            node.run(SKAction.sequence([
                SKAction.group([grow, SKAction.fadeIn(withDuration: 0.15)]),
                SKAction.rotate(byAngle: 0.05, duration: 0.07),
                SKAction.rotate(byAngle: -0.05, duration: 0.07)
            ]), withKey: "assemble")
        }
        spawnEmoji("✨", at: stack.basePosition, count: 4, yOffset: stack.maxRadius * 3 + 20)
        spawnEmoji("❤️", at: stack.basePosition, count: 2, yOffset: stack.maxRadius * 2.5 + 16)
    }

    private func hideAllSnapHighlights(except: UUID?) {
        for structure in structures.values where structure.id != except {
            structure.stackNode?.hideSnapHighlight()
        }
    }

    private func hideAllGhostPreviews() {
        for structure in structures.values {
            structure.stackNode?.hideGhostPreview()
        }
    }

    private func liveCapSurface(touchingCenter: CGPoint, radius: CGFloat) -> SurfaceRuntime? {
        for runtime in surfaces.values where runtime.isLive {
            let capX = touchingCenter.x - runtime.localX
            guard capX >= -radius, capX <= runtime.width + radius else { continue }
            let clampedCapX = clamp(capX, 0, runtime.width)
            guard isVisibleLocalX(clampedCapX, on: runtime) else { continue }
            let snowTop = runtime.localY + CGFloat(runtime.heightmap.height(atX: clampedCapX))
            let bottom = touchingCenter.y - radius
            if bottom <= snowTop + 4.5, touchingCenter.y >= runtime.localY - radius {
                return runtime
            }
        }
        return nil
    }

    private func snowman(at point: CGPoint) -> SnowStructureRuntime? {
        for structure in structures.values where structure.isSnowman {
            for (index, center) in structure.tierCenters.enumerated() {
                let radius = index < structure.model.radii.count ? structure.model.radii[index] : 10
                if Collision2D.circlesOverlap(point, 2, center, radius) {
                    return structure
                }
            }
        }
        return nil
    }

    private func recordPointerSample(_ sample: PointerSample) {
        pointerSamples.append(sample)
        let cutoff = sample.time - 0.3
        while let first = pointerSamples.first, first.time < cutoff {
            pointerSamples.removeFirst()
        }
    }

    private func clearPointerSamples() {
        pointerSamples.removeAll()
    }

    // MARK: - Projectiles / particles

    private func updateProjectiles(deltaTime dt: TimeInterval) {
        guard !projectiles.isEmpty else { return }
        var index = 0

        while index < projectiles.count {
            var projectile = projectiles[index]
            let previous = projectile.model.position
            projectile.model.step(deltaTime: dt, gravity: projectileGravity)
            let speed = projectile.model.speed
            projectile.node.position = projectile.model.position
            projectile.node.zRotation -= (projectile.model.position.x - previous.x) / max(4, projectile.model.radius)

            var remove = false
            let margin = projectile.model.radius * 2 + 24
            if projectile.model.position.x < -margin ||
                projectile.model.position.x > size.width + margin ||
                projectile.model.position.y < -margin ||
                projectile.model.position.y > size.height + margin {
                remove = true
            }

            // A snowball flying just overhead startles the penguin into a brief nervous state.
            if !remove, let penguin, penguin.nervousCooldown <= 0, projectile.model.radius > 0 {
                let dx = abs(projectile.model.position.x - penguin.position.x)
                let headY = penguin.position.y + CGFloat(settings.penguinSize) * 0.65
                if dx < 62, projectile.model.position.y > headY, projectile.model.position.y < headY + 130 {
                    let effects = penguin.fsm.handle(.startNervous)
                    if !effects.isEmpty {
                        penguin.nervousCooldown = 2.4
                        applyPenguinEffects(effects)
                    }
                }
            }

            // Penguin hit.
            if !remove, let penguin, projectile.model.radius > 0 {
                let bodyRect = penguinHitRect(penguin).insetBy(dx: 4, dy: 2)
                if Collision2D.circle(projectile.model.position, radius: projectile.model.radius * 0.85, intersects: bodyRect) {
                    let intensity = Float(min(1.0, max(0.0, speed / 1500.0)))
                    let effects = penguin.fsm.handle(.snowballHit(intensity: intensity))
                    applyPenguinEffects(effects)
                    spawnSnowBurst(at: projectile.model.position, radius: projectile.model.radius, count: 7)
                    remove = true
                }
            }

            // Snowman / stack hit.
            if !remove {
                var hitID: UUID?
                for structure in structures.values {
                    for (tierIndex, center) in structure.tierCenters.enumerated() {
                        let tierRadius = tierIndex < structure.model.radii.count ? structure.model.radii[tierIndex] : 10
                        if Collision2D.circlesOverlap(projectile.model.position, projectile.model.radius * 0.85, center, tierRadius) {
                            hitID = structure.id
                            break
                        }
                    }
                    if hitID != nil { break }
                }
                if let hitID {
                    destroyStructure(hitID)
                    remove = true
                }
            }

            if remove {
                projectile.node.removeFromParent()
                projectiles.remove(at: index)
            } else {
                projectiles[index] = projectile
                index += 1
            }
        }
    }

    private func destroyStructure(_ id: UUID, burstCount: Int? = nil) {
        guard let structure = structures.removeValue(forKey: id) else { return }
        structure.stackNode?.removeFromParent()
        structure.snowmanNode?.removeFromParent()
        if heldBall?.snappedStackID == id {
            heldBall?.snappedStackID = nil
        }
        spawnSnowBurst(
            at: structure.basePosition,
            radius: structure.maxRadius,
            count: burstCount ?? (structure.isSnowman ? 30 : 16)
        )
        destructionTimeLeft = max(destructionTimeLeft, burstCount == nil ? 0.7 : 0.35)
        structuresDidMutate()
    }

    private func spawnSnowBurst(at point: CGPoint, radius: CGFloat, count: Int) {
        guard count > 0 else { return }
        for _ in 0..<count {
            let particleRadius = CGFloat.random(in: 1.6...4.2)
            let rect = CGRect(x: -particleRadius, y: -particleRadius, width: particleRadius * 2, height: particleRadius * 2)
            let shape = SKShapeNode(path: CGPath(ellipseIn: rect, transform: nil))
            shape.fillColor = NSColor(calibratedRed: 0.97, green: 0.99, blue: 1.0, alpha: 1)
            shape.strokeColor = NSColor(calibratedRed: 0.72, green: 0.84, blue: 0.95, alpha: 0.7)
            shape.lineWidth = 0.8
            let jitter = max(4, min(radius, 26) * 0.6)
            shape.position = CGPoint(
                x: point.x + CGFloat.random(in: -jitter...jitter),
                y: point.y + CGFloat.random(in: 0...max(8, radius * 1.6))
            )
            shape.zPosition = 50
            fxLayer.addChild(shape)

            // Spread mostly up and to both sides.
            let spread = CGFloat.random(in: -1.0...1.0) * 1.1
            let direction = CGPoint(x: spread, y: 1.0)
            let length = hypot(direction.x, direction.y)
            let speed = CGFloat.random(in: 110...320)
            let velocity = CGVector(
                dx: direction.x / length * speed,
                dy: direction.y / length * speed + CGFloat.random(in: 20...100)
            )
            let particle = FxParticle(
                node: shape,
                velocity: velocity,
                lifetime: TimeInterval.random(in: 0.55...0.85),
                gravity: -860,
                fade: true
            )
            fxParticles.append(particle)
        }
    }

    private func spawnSmallSnowParticle(at point: CGPoint, velocity: CGVector, radius: CGFloat, lifetime: TimeInterval, gravity: CGFloat) {
        let rect = CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2)
        let shape = SKShapeNode(path: CGPath(ellipseIn: rect, transform: nil))
        shape.fillColor = NSColor(calibratedRed: 0.97, green: 0.99, blue: 1.0, alpha: 0.95)
        shape.strokeColor = NSColor(calibratedRed: 0.72, green: 0.84, blue: 0.95, alpha: 0.55)
        shape.lineWidth = 0.6
        shape.position = point
        shape.zPosition = 50
        fxLayer.addChild(shape)
        fxParticles.append(FxParticle(
            node: shape,
            velocity: velocity,
            lifetime: lifetime,
            gravity: gravity,
            fade: true
        ))
    }

    /// Light snow falling off a window cap while the window is dragged.
    private func spawnWindowEdgeShedParticles(runtime: SurfaceRuntime, count: Int) {
        guard count > 0 else { return }
        let peak = CGFloat(runtime.heightmap.peakHeight)
        guard peak > 0.5 else { return }
        for _ in 0..<count {
            let localX = CGFloat.random(in: 0...(runtime.width))
            let height = CGFloat(runtime.heightmap.height(atX: localX))
            let point = CGPoint(
                x: runtime.localX + localX,
                y: min(topClipLocalY - 2, runtime.localY + max(2, height) + CGFloat.random(in: 0...5))
            )
            let velocity = CGVector(
                dx: CGFloat.random(in: -26...26),
                dy: CGFloat.random(in: -30...15)
            )
            spawnSmallSnowParticle(
                at: point,
                velocity: velocity,
                radius: CGFloat.random(in: 1.2...2.8),
                lifetime: TimeInterval.random(in: 0.45...0.8),
                gravity: -420
            )
        }
    }

    private func spawnTrimmedSnowParticles(runtime: SurfaceRuntime, count: Int) {
        guard count > 0 else { return }
        let peak = CGFloat(runtime.heightmap.peakHeight)
        guard peak > 0.5 else { return }
        for _ in 0..<count {
            let localX = CGFloat.random(in: 0...max(1, runtime.width))
            let point = CGPoint(x: runtime.localX + localX, y: runtime.localY + peak + 2)
            let velocity = CGVector(dx: CGFloat.random(in: -12...12), dy: CGFloat.random(in: -10...20))
            spawnSmallSnowParticle(
                at: point,
                velocity: velocity,
                radius: CGFloat.random(in: 1.2...2.4),
                lifetime: TimeInterval.random(in: 0.4...0.7),
                gravity: -380
            )
        }
    }

    private func spawnSnowTrailPuff(at point: CGPoint, direction: CGFloat) {
        for _ in 0..<2 {
            let velocity = CGVector(
                dx: -direction * CGFloat.random(in: 14...38),
                dy: CGFloat.random(in: 18...46)
            )
            spawnSmallSnowParticle(
                at: CGPoint(x: point.x + CGFloat.random(in: -4...4), y: point.y + CGFloat.random(in: 0...4)),
                velocity: velocity,
                radius: CGFloat.random(in: 1.2...2.6),
                lifetime: TimeInterval.random(in: 0.35...0.6),
                gravity: -220
            )
        }
    }

    private func spawnEmoji(_ text: String, at point: CGPoint, count: Int, yOffset: CGFloat = 44) {
        guard count > 0 else { return }
        for _ in 0..<count {
            let label = SKLabelNode(fontNamed: "Apple Color Emoji")
            label.text = text
            label.fontSize = CGFloat.random(in: 14...20)
            label.verticalAlignmentMode = .center
            label.horizontalAlignmentMode = .center
            label.position = CGPoint(
                x: point.x + CGFloat.random(in: -14...14),
                y: point.y + yOffset + CGFloat.random(in: -4...8)
            )
            label.zPosition = 60
            fxLayer.addChild(label)
            let particle = FxParticle(
                node: label,
                velocity: CGVector(dx: CGFloat.random(in: -28...28), dy: CGFloat.random(in: 48...86)),
                lifetime: TimeInterval.random(in: 0.95...1.3),
                gravity: 28,
                fade: true
            )
            fxParticles.append(particle)
        }
    }

    private func updateFx(deltaTime dt: TimeInterval) {
        guard !fxParticles.isEmpty else { return }
        var index = 0
        while index < fxParticles.count {
            let particle = fxParticles[index]
            particle.age += dt
            particle.velocity.dy += particle.gravity * CGFloat(dt)
            particle.node.position.x += particle.velocity.dx * CGFloat(dt)
            particle.node.position.y += particle.velocity.dy * CGFloat(dt)
            if particle.fade {
                let t = max(0, 1 - particle.age / particle.lifetime)
                particle.node.alpha = CGFloat(t * t)
            }
            if particle.age >= particle.lifetime {
                particle.node.removeFromParent()
                fxParticles.remove(at: index)
            } else {
                index += 1
            }
        }
    }

    // MARK: - Penguin

    func setPenguinEnabled(_ enabled: Bool) {
        guard enabled != penguinEnabled else { return }
        penguinEnabled = enabled
        if enabled {
            guard penguin == nil else { return }
            let runtime = PenguinRuntime(size: settings.penguinSize)
            let ledges = availableLedges()
            let start = ledges.first ?? PenguinLedge(surface: nil, localX: 0, hardY: safeBottomLocalY, width: max(1, size.width))
            runtime.ledge = start
            let initialX = nearestVisibleX(to: start.midX, on: start)
            runtime.position = CGPoint(x: initialX, y: feetY(on: start, at: initialX))
            runtime.lastState = runtime.fsm.state
            runtime.node.position = runtime.position
            runtime.node.setSize(settings.penguinSize)
            syncPenguinAnimation(runtime)
            activeLayer.addChild(runtime.node)
            penguin = runtime
        } else if let penguin {
            penguin.node.removeFromParent()
            self.penguin = nil
            penguinPointerDown = nil
            penguinDragSamples.removeAll()
            // The target display changed: drop transient balls/projectiles owned by this stage.
            suspendInteractions()
        }
        rebuildInteractiveBounds()
        notifyReasonsIfChanged()
    }

    private func availableLedges() -> [PenguinLedge] {
        var result: [PenguinLedge] = []
        for runtime in surfaces.values where runtime.isLive {
            // Skip surfaces whose top edge is off-screen or hidden under the menu bar.
            guard runtime.width >= 28, runtime.localY >= 8, runtime.localY <= topClipLocalY - 4 else { continue }
            // A window edge behind the reserved Dock bar is occluded by the Dock; never let the
            // penguin walk across the Dock's icons there.
            if !runtime.id.isDock, safeBottomLocalY > 1, runtime.localY < safeBottomLocalY - 0.5 {
                continue
            }
            if let segments = runtime.visibleSegments,
               !segments.contains(where: { $0.upperBound - $0.lowerBound > 8 }) {
                continue
            }
            result.append(PenguinLedge(surface: runtime.id, localX: runtime.localX, hardY: runtime.localY, width: runtime.width))
        }
        result.sort { lhs, rhs in
            let lhsDock = lhs.surface?.isDock ?? false
            let rhsDock = rhs.surface?.isDock ?? false
            if lhsDock != rhsDock { return lhsDock && !rhsDock }
            if lhs.hardY != rhs.hardY { return lhs.hardY > rhs.hardY }
            return lhs.localX < rhs.localX
        }
        if result.isEmpty {
            result.append(PenguinLedge(surface: nil, localX: 0, hardY: safeBottomLocalY, width: max(1, size.width)))
        }
        return result
    }

    private func feetY(on ledge: PenguinLedge, at x: CGFloat) -> CGFloat {
        guard let surfaceID = ledge.surface, let runtime = surfaces[surfaceID] else {
            return ledge.hardY
        }
        let capX = min(max(x - runtime.localX, 0), runtime.width)
        return runtime.localY + CGFloat(runtime.heightmap.height(atX: capX))
    }

    private func penguinHitRect(_ penguin: PenguinRuntime) -> CGRect {
        let points = CGFloat(settings.penguinSize)
        return CGRect(x: penguin.position.x - 0.4 * points, y: penguin.position.y - 2, width: 0.8 * points, height: 0.98 * points)
    }

    private func clamp(_ value: CGFloat, _ lower: CGFloat, _ upper: CGFloat) -> CGFloat {
        min(max(value, lower), upper)
    }

    // MARK: - Surface visibility helpers

    /// Scene-local x ranges of a ledge that are open (uncovered background window segments).
    private func visibleRanges(for ledge: PenguinLedge) -> [ClosedRange<CGFloat>] {
        guard let surfaceID = ledge.surface, let runtime = surfaces[surfaceID] else {
            return [ledge.minX...ledge.maxX]
        }
        guard let segments = runtime.visibleSegments else {
            return [ledge.minX...ledge.maxX]
        }
        let ranges: [ClosedRange<CGFloat>] = segments.compactMap { segment in
            let lower = max(ledge.minX, runtime.localX + segment.lowerBound)
            let upper = min(ledge.maxX, runtime.localX + segment.upperBound)
            guard upper - lower > 1 else { return nil }
            return lower...upper
        }
        return ranges.sorted { $0.lowerBound < $1.lowerBound }
    }

    private func nearestVisibleX(to x: CGFloat, on ledge: PenguinLedge) -> CGFloat {
        let ranges = visibleRanges(for: ledge)
        guard !ranges.isEmpty else { return clamp(x, ledge.minX, ledge.maxX) }
        if let range = ranges.first(where: { $0.contains(x) }) { return x }
        var best = ranges[0].lowerBound
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for range in ranges {
            let candidate: CGFloat
            if x < range.lowerBound {
                candidate = range.lowerBound
            } else if x > range.upperBound {
                candidate = range.upperBound
            } else {
                candidate = x
            }
            let distance = abs(candidate - x)
            if distance < bestDistance {
                bestDistance = distance
                best = candidate
            }
        }
        return clamp(best, ledge.minX, ledge.maxX)
    }

    private func ledgeIsOpen(_ ledge: PenguinLedge, atX x: CGFloat) -> Bool {
        guard let surfaceID = ledge.surface, let runtime = surfaces[surfaceID] else { return true }
        let capX = x - runtime.localX
        guard capX >= 0, capX <= runtime.width else { return false }
        return isVisibleLocalX(capX, on: runtime)
    }

    /// Picks the nearest open ledge below the current one when a background window is covered or
    /// minimized. Prefers horizontal proximity and surfaces below the old ledge.
    private func dropTargetLedge(
        from current: PenguinLedge,
        atX x: CGFloat,
        ledges: [PenguinLedge],
        fallback: PenguinLedge
    ) -> PenguinLedge {
        let candidates = ledges.filter { $0.surface != current.surface && $0.span > 4 }
        guard !candidates.isEmpty else { return fallback }
        let below = candidates.filter { $0.hardY <= current.hardY + 4 || ($0.surface?.isDock ?? false) }
        let pool = below.isEmpty ? candidates : below
        var best: PenguinLedge?
        var bestScore = CGFloat.greatestFiniteMagnitude
        for ledge in pool {
            let targetX = nearestVisibleX(to: x, on: ledge)
            let dx = abs(targetX - x)
            let dy = abs(ledge.hardY - current.hardY)
            let score = dx + dy * 0.25
            if score < bestScore {
                bestScore = score
                best = ledge
            }
        }
        return best ?? fallback
    }

    /// Nearby open ledges the penguin may hop/fly to during free patrol.
    private func nearbyAlternatives(from current: PenguinLedge, atX x: CGFloat, ledges: [PenguinLedge]) -> [PenguinLedge] {
        ledges.filter { ledge in
            guard ledge.surface != current.surface, ledge.span > 8 else { return false }
            let isDock = ledge.surface?.isDock ?? false
            if isDock { return true }
            let targetX = nearestVisibleX(to: x, on: ledge)
            let dx = abs(targetX - x)
            let dy = abs(ledge.hardY - current.hardY)
            return dx <= 460 && dy <= 340
        }
    }

    private func freePatrolSegments(on ledge: PenguinLedge, snowmenOnly: Bool) -> [ClosedRange<CGFloat>] {
        let clearance = CGFloat(settings.penguinSize) * 0.34
        let surfaceObstacles = ledge.surface.map { obstacles(on: $0, snowmenOnly: snowmenOnly) } ?? []
        var free: [ClosedRange<CGFloat>] = []
        for range in visibleRanges(for: ledge) {
            free.append(contentsOf: PenguinPatrolPlanner.freeSegments(
                in: range,
                obstacles: surfaceObstacles,
                clearance: clearance
            ))
        }
        return free
    }

    // MARK: - Frame update

    private func updatePenguin(deltaTime dt: TimeInterval) {
        guard let penguin else { return }
        penguin.isWalking = false
        penguin.autonomousCooldown = max(0, penguin.autonomousCooldown - dt)
        penguin.nervousCooldown = max(0, penguin.nervousCooldown - dt)
        penguin.meltNervousCooldown = max(0, penguin.meltNervousCooldown - dt)
        penguin.shakingCooldown = max(0, penguin.shakingCooldown - dt)
        penguin.shovelCooldown = max(0, penguin.shovelCooldown - dt)
        penguin.admireCooldown = max(0, penguin.admireCooldown - dt)

        let ledges = availableLedges()
        let fallback = ledges.first(where: { $0.surface == nil }) ?? PenguinLedge(surface: nil, localX: 0, hardY: safeBottomLocalY, width: max(1, size.width))

        // 1. Relocation hop/flight between window, background window and Dock.
        if case .relocating = penguin.fsm.state, var relocation = penguin.relocation {
            relocation.elapsed += dt
            let progress = min(1, relocation.elapsed / max(0.01, relocation.duration))
            let targetLedge = ledges.first(where: { $0.surface == relocation.targetSurface }) ?? fallback
            let targetX = clamp(relocation.targetX, targetLedge.minX, targetLedge.maxX)
            let targetY = feetY(on: targetLedge, at: targetX)
            let target = CGPoint(x: targetX, y: targetY)
            let eased = CGFloat(progress * progress * (3 - 2 * progress))
            let arc = sin(CGFloat(progress) * .pi) * 30
            penguin.position = CGPoint(
                x: relocation.start.x + (target.x - relocation.start.x) * eased,
                y: relocation.start.y + (target.y - relocation.start.y) * eased + arc
            )
            penguin.relocation = relocation
            penguin.isWalking = true
            syncPenguinNode(penguin)

            if progress >= 1 {
                penguin.position = target
                penguin.ledge = targetLedge
                penguin.relocation = nil
                penguin.patrolTimeLeft = TimeInterval.random(in: 12.0...28.0)
                penguin.ignoredSnowmen.removeAll()
                applyPenguinEffects(penguin.fsm.handle(.finishedRelocating))
                syncPenguinNode(penguin)
            }
            return
        } else if penguin.fsm.state != .relocating {
            penguin.relocation = nil
        }

        // 2. Grabbed by the mouse: the pointer handler moves it; no gravity or ledge logic.
        if case .grabbed = penguin.fsm.state {
            syncPenguinNode(penguin)
            return
        }

        // 3. Free fall after release (gravity + first open surface intersection).
        if case .falling = penguin.fsm.state {
            updatePenguinFall(penguin, dt: dt)
            syncPenguinNode(penguin)
            return
        }

        // 4. Detached timed states: dazed/recovering and deep-snow buried/emerging.
        let isBuried = isBuriedOrEmerging(penguin.fsm.state)
        if isDazedOrRecovering(penguin.fsm.state) || isBuried {
            if !isBuried, let current = penguin.ledge {
                if let surface = current.surface, let updated = ledges.first(where: { $0.surface == surface }) {
                    penguin.ledge = updated
                    penguin.position.x = nearestVisibleX(to: penguin.position.x, on: updated)
                    penguin.position.y = feetY(on: updated, at: penguin.position.x)
                } else if current.surface == nil {
                    penguin.ledge = fallback
                    penguin.position.y = feetY(on: fallback, at: penguin.position.x)
                } else {
                    let target = dropTargetLedge(from: current, atX: penguin.position.x, ledges: ledges, fallback: fallback)
                    penguin.ledge = target
                    let x = nearestVisibleX(to: penguin.position.x, on: target)
                    penguin.position = CGPoint(x: x, y: feetY(on: target, at: x))
                }
            }
            let effects = penguin.fsm.update(deltaTime: dt, canShovel: false)
            applyPenguinEffects(effects)
            syncPenguinNode(penguin)
            return
        }

        // 5. Make sure the current ledge still exists and is not covered.
        if penguin.ledge == nil {
            let start = ledges.first ?? fallback
            penguin.ledge = start
            let x = nearestVisibleX(to: start.midX, on: start)
            penguin.position = CGPoint(x: x, y: feetY(on: start, at: x))
        }
        if let current = penguin.ledge, let surface = current.surface {
            if let updated = ledges.first(where: { $0.surface == surface }) {
                penguin.ledge = updated
                if !ledgeIsOpen(updated, atX: penguin.position.x) {
                    let target = dropTargetLedge(from: updated, atX: penguin.position.x, ledges: ledges, fallback: fallback)
                    startRelocation(penguin, to: target, preferredX: penguin.position.x)
                    syncPenguinNode(penguin)
                    return
                }
            } else {
                let target = dropTargetLedge(from: current, atX: penguin.position.x, ledges: ledges, fallback: fallback)
                startRelocation(penguin, to: target, preferredX: penguin.position.x)
                syncPenguinNode(penguin)
                return
            }
        }
        guard let ledge = penguin.ledge else { return }
        penguin.position.x = nearestVisibleX(to: penguin.position.x, on: ledge)

        // 6. Advance timed FSM states / shoveling.
        let canShovel = penguinCanShovel(penguin, ledge: ledge)
        let effects = penguin.fsm.update(deltaTime: dt, canShovel: canShovel)
        applyPenguinEffects(effects)

        // 7. State-specific movement.
        switch penguin.fsm.state {
        case .idle, .attentive, .petting, .admiring, .hit, .angry, .dancing,
             .shakingOffSnow, .nervous, .divingInSnow:
            penguin.position.y = feetY(on: ledge, at: penguin.position.x)
        case .shoveling:
            updateShovelMovement(penguin, ledge: ledge, dt: dt)
        case .patrolling:
            updatePenguinPatrol(penguin, ledge: ledge, ledges: ledges, fallback: fallback, canShovel: canShovel, dt: dt)
        case .bellySliding(let surface, let direction, let targetX):
            updateBellySlide(penguin, ledge: ledge, surface: surface, direction: direction, targetX: targetX, dt: dt)
        case .buildingSnowman(let surface, let targetX, let stage):
            updateBuildingSnowman(penguin, ledge: ledge, surface: surface, targetX: targetX, stage: stage, dt: dt)
        case .relocating, .falling, .grabbed, .dazed, .recovering, .buriedInSnow, .emergingFromSnow:
            break
        }

        updatePenguinAmbientFx(penguin, dt: dt)
        syncPenguinNode(penguin)
    }

    private func isDazedOrRecovering(_ state: PenguinState) -> Bool {
        switch state {
        case .dazed, .recovering:
            return true
        default:
            return false
        }
    }

    private func isBuriedOrEmerging(_ state: PenguinState) -> Bool {
        switch state {
        case .buriedInSnow, .emergingFromSnow:
            return true
        default:
            return false
        }
    }

    private func syncPenguinNode(_ penguin: PenguinRuntime) {
        var visualPosition = penguin.position
        if case .buriedInSnow = penguin.fsm.state {
            visualPosition.y -= buriedSink(for: penguin)
        }
        penguin.node.position = visualPosition
        penguin.node.setFacing(penguin.facing)
        syncPenguinAnimation(penguin)
    }

    private func buriedSink(for penguin: PenguinRuntime) -> CGFloat {
        let fallbackSink = CGFloat(settings.penguinSize) * 0.22
        guard let ledge = penguin.ledge, let surfaceID = ledge.surface, let runtime = surfaces[surfaceID] else {
            return fallbackSink
        }
        let capX = clamp(penguin.position.x - runtime.localX, 0, runtime.width)
        let localHeight = CGFloat(runtime.heightmap.height(atX: capX))
        return min(CGFloat(settings.penguinSize) * 0.34, max(6, localHeight * 0.55))
    }

    private func syncPenguinAnimation(_ penguin: PenguinRuntime) {
        switch penguin.fsm.state {
        case .idle, .attentive:
            penguin.node.play(.idle)
        case .patrolling:
            penguin.node.play(penguin.isWalking ? .walk : .idle)
        case .shoveling:
            penguin.node.play(.shovel)
        case .petting, .admiring:
            penguin.node.play(.happy)
        case .hit:
            penguin.node.play(.hit, loop: false)
        case .angry:
            penguin.node.play(.angry)
        case .grabbed, .nervous:
            penguin.node.play(.nervous)
        case .falling:
            penguin.node.play(.hit, loop: true, frameRange: 2...3)
        case .buriedInSnow, .dazed, .recovering:
            penguin.node.play(.hit, loop: true, frameRange: 2...3)
        case .emergingFromSnow:
            penguin.node.play(.emerge, loop: false)
        case .divingInSnow:
            penguin.node.play(.dive, loop: false)
        case .relocating:
            penguin.node.play(.walk)
        case .buildingSnowman:
            penguin.node.play(.roll)
        case .bellySliding:
            penguin.node.play(.bellySlide)
        case .dancing:
            penguin.node.play(.dance)
        case .shakingOffSnow:
            penguin.node.play(.snowfall, loop: false)
        }
    }

    private func startRelocation(_ penguin: PenguinRuntime, to target: PenguinLedge, preferredX: CGFloat? = nil) {
        let effects = penguin.fsm.beginRelocating()
        guard !effects.isEmpty, case .relocating = penguin.fsm.state else { return }
        applyPenguinEffects(effects)

        let ranges = visibleRanges(for: target)
        var targetX: CGFloat?
        if let preferredX {
            targetX = nearestVisibleX(to: preferredX, on: target)
        }
        if targetX == nil {
            let span = max(0, target.maxX - target.minX)
            let proposed: CGFloat
            if span > 1, let range = ranges.randomElement() {
                proposed = range.lowerBound + (range.upperBound - range.lowerBound) * CGFloat.random(in: 0.2...0.8)
            } else {
                proposed = target.midX
            }
            targetX = nearestVisibleX(to: proposed, on: target)
        }
        let resolvedX = targetX ?? target.midX
        penguin.relocation = PenguinRelocation(
            start: penguin.position,
            targetX: resolvedX,
            targetSurface: target.surface,
            duration: 0.55
        )
        penguin.facing = resolvedX >= penguin.position.x ? 1 : -1
        penguin.node.setFacing(penguin.facing)
    }

    private func obstacles(on surfaceID: SnowSurfaceID, snowmenOnly: Bool = false) -> [SnowmanObstacle] {
        guard let runtime = surfaces[surfaceID] else { return [] }
        return structures.values
            .filter { $0.surface == surfaceID && (!snowmenOnly || $0.isSnowman) }
            .map { SnowmanObstacle(id: $0.id, x: runtime.localX + $0.anchorX, halfWidth: $0.maxRadius + 3) }
    }

    private func patrolChoice(x: CGFloat, facing: CGFloat, segments: [ClosedRange<CGFloat>]) -> (target: CGFloat, facing: CGFloat)? {
        guard !segments.isEmpty else { return nil }
        if let segment = segments.first(where: { $0.contains(x) }) {
            if facing > 0 {
                if x < segment.upperBound - 1 { return (segment.upperBound, 1) }
                return (segment.lowerBound, -1)
            } else {
                if x > segment.lowerBound + 1 { return (segment.lowerBound, -1) }
                return (segment.upperBound, 1)
            }
        }
        var best: (CGFloat, CGFloat)?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for segment in segments {
            let candidates: [(CGFloat, CGFloat)] = [(segment.lowerBound, segment.lowerBound >= x ? 1 : -1), (segment.upperBound, segment.upperBound >= x ? 1 : -1)]
            for (candidate, direction) in candidates {
                let distance = abs(candidate - x)
                if distance < bestDistance {
                    bestDistance = distance
                    best = (candidate, direction)
                }
            }
        }
        return best
    }

    // MARK: - Autonomous behaviour

    private enum AutonomousChoice {
        case dive(SnowSurfaceID, CGFloat)
        case belly(SnowSurfaceID, CGFloat, CGFloat)
        case build(SnowSurfaceID, CGFloat)
        case dance(TimeInterval)
    }

    private func tryStartAutonomous(_ penguin: PenguinRuntime, ledge: PenguinLedge, ledges: [PenguinLedge]) -> Bool {
        guard !penguin.fsm.hovered else { return false }
        var choices: [AutonomousChoice] = []

        if let surfaceID = ledge.surface, let runtime = surfaces[surfaceID], runtime.isLive {
            let capX = clamp(penguin.position.x - runtime.localX, 0, runtime.width)
            if runtime.heightmap.height(atX: capX) >= 12 {
                choices.append(.dive(surfaceID, penguin.position.x))
            }
            let freeForSlide = freePatrolSegments(on: ledge, snowmenOnly: true)
            for segment in freeForSlide where segment.upperBound - segment.lowerBound >= 120 {
                let x = penguin.position.x
                let mid = (segment.lowerBound + segment.upperBound) / 2
                let direction: CGFloat = x <= mid ? 1 : -1
                let available = direction > 0 ? segment.upperBound - x : x - segment.lowerBound
                let maxSlide = min(90, max(0, available))
                if maxSlide >= 50, !runtime.heightmap.isEmpty {
                    let slideDistance = CGFloat.random(in: 50...maxSlide)
                    choices.append(.belly(surfaceID, direction, x + direction * slideDistance))
                    break
                }
            }
            if runtime.heightmap.peakHeight >= 8 {
                let freeForBuild = freePatrolSegments(on: ledge, snowmenOnly: false)
                let buildable = freeForBuild.filter { $0.upperBound - $0.lowerBound >= 70 }
                if let segment = buildable.randomElement() {
                    let target = (segment.lowerBound + segment.upperBound) / 2
                    choices.append(.build(surfaceID, target))
                }
            }
        }
        if choices.isEmpty || Int.random(in: 0..<4) == 0 {
            choices.append(.dance(TimeInterval.random(in: 2.5...4.0)))
        }
        guard let choice = choices.randomElement() else { return false }

        let effects: [PenguinEffect]
        switch choice {
        case .dive(let surfaceID, let targetX):
            effects = penguin.fsm.handle(.startDivingInSnow(surface: surfaceID, targetX: targetX))
        case .belly(let surfaceID, let direction, let targetX):
            effects = penguin.fsm.handle(.startBellySliding(surface: surfaceID, direction: direction, targetX: targetX))
        case .build(let surfaceID, let targetX):
            effects = penguin.fsm.handle(.startBuildingSnowman(surface: surfaceID, targetX: targetX))
        case .dance(let duration):
            effects = penguin.fsm.handle(.startDancing(duration: duration))
        }
        guard !effects.isEmpty else { return false }
        applyPenguinEffects(effects)
        return true
    }

    private func updatePenguinPatrol(
        _ penguin: PenguinRuntime,
        ledge: PenguinLedge,
        ledges: [PenguinLedge],
        fallback: PenguinLedge,
        canShovel: Bool,
        dt: TimeInterval
    ) {
        // Ambient reactions while patrolling: random, spaced-out so the penguin mostly just walks.
        if !penguin.fsm.hovered {
            if settings.focusBehavior == .melt, penguin.meltNervousCooldown <= 0,
               let surfaceID = ledge.surface, let runtime = surfaces[surfaceID],
               runtime.isLive, !runtime.isBackground, !runtime.heightmap.isEmpty {
                penguin.meltNervousCooldown = TimeInterval.random(in: 18...40)
                if Int.random(in: 0..<10) < 5 {
                    let effects = penguin.fsm.handle(.startNervous)
                    if !effects.isEmpty {
                        applyPenguinEffects(effects)
                        penguin.position.y = feetY(on: ledge, at: penguin.position.x)
                        return
                    }
                }
            }
            if settings.snowIntensity >= 0.7, penguin.shakingCooldown <= 0 {
                penguin.shakingCooldown = TimeInterval.random(in: 18...42)
                if Int.random(in: 0..<10) < 6 {
                    let effects = penguin.fsm.handle(.startShakingOffSnow)
                    if !effects.isEmpty {
                        applyPenguinEffects(effects)
                        penguin.position.y = feetY(on: ledge, at: penguin.position.x)
                        return
                    }
                }
            }
            if penguin.autonomousCooldown <= 0 {
                penguin.autonomousCooldown = TimeInterval.random(in: 16...36)
                if Int.random(in: 0..<10) < 6, tryStartAutonomous(penguin, ledge: ledge, ledges: ledges) {
                    penguin.position.y = feetY(on: ledge, at: penguin.position.x)
                    return
                }
            }
        }

        // Admire a snowman when encountering one on the same ledge (occasionally, not constantly).
        if let surfaceID = ledge.surface, !penguin.fsm.hovered, penguin.admireCooldown <= 0 {
            let snowmen = structures.values
                .filter { $0.surface == surfaceID && $0.isSnowman && !penguin.ignoredSnowmen.contains($0.id) }
                .map { SnowmanObstacle(id: $0.id, x: (surfaces[surfaceID]?.localX ?? ledge.localX) + $0.anchorX, halfWidth: $0.maxRadius) }
            if let seen = PenguinPatrolPlanner.nearestObstacleID(to: penguin.position.x, obstacles: snowmen, within: 40, facing: penguin.facing) {
                penguin.admireCooldown = TimeInterval.random(in: 18...42)
                penguin.ignoredSnowmen.insert(seen)
                applyPenguinEffects(penguin.fsm.handle(.snowmanSpotted(seen)))
                penguin.position.y = feetY(on: ledge, at: penguin.position.x)
                return
            }
        }

        // Shovel occasionally (with its own random cooldown) when snow is deep enough.
        if canShovel, !penguin.fsm.hovered, penguin.shovelCooldown <= 0 {
            if Int.random(in: 0..<10) < 6 {
                penguin.shovelCooldown = TimeInterval.random(in: 14...32)
                applyPenguinEffects(penguin.fsm.handle(.beginShoveling))
                penguin.position.y = feetY(on: ledge, at: penguin.position.x)
                return
            } else {
                penguin.shovelCooldown = TimeInterval.random(in: 3...7)
            }
        }

        // Periodically (and probabilistically) switch between windows and the Dock.
        penguin.patrolTimeLeft -= dt
        if penguin.patrolTimeLeft <= 0 {
            penguin.patrolTimeLeft = TimeInterval.random(in: 12.0...28.0)
            if Int.random(in: 0..<10) < 5 {
                let alternatives = nearbyAlternatives(from: ledge, atX: penguin.position.x, ledges: ledges)
                if let next = alternatives.randomElement() {
                    startRelocation(penguin, to: next)
                    return
                }
            }
        }

        let free = freePatrolSegments(on: ledge, snowmenOnly: false)
        guard let choice = patrolChoice(x: penguin.position.x, facing: penguin.facing, segments: free) else {
            penguin.position.y = feetY(on: ledge, at: penguin.position.x)
            return
        }
        if choice.facing != penguin.facing {
            penguin.facing = choice.facing
            penguin.node.setFacing(choice.facing)
            penguin.position.y = feetY(on: ledge, at: penguin.position.x)
            return
        }

        let speed = CGFloat(36.0 * energyProfile.penguinSpeedScale)
        let step = speed * CGFloat(dt)
        var newX = penguin.position.x + penguin.facing * step
        if penguin.facing > 0 {
            newX = min(newX, choice.target)
        } else {
            newX = max(newX, choice.target)
        }
        newX = clamp(newX, ledge.minX, ledge.maxX)
        penguin.position.x = newX
        penguin.position.y = feetY(on: ledge, at: newX)
        penguin.isWalking = true

        if abs(newX - choice.target) < 0.05 {
            penguin.facing = -penguin.facing
            penguin.node.setFacing(penguin.facing)
        }
    }

    private func updateBellySlide(
        _ penguin: PenguinRuntime,
        ledge: PenguinLedge,
        surface: SnowSurfaceID,
        direction: CGFloat,
        targetX: CGFloat,
        dt: TimeInterval
    ) {
        guard surface == ledge.surface else {
            penguin.position.y = feetY(on: ledge, at: penguin.position.x)
            return
        }
        let speed = CGFloat(36.0 * 2.2 * energyProfile.penguinSpeedScale)
        var newX = penguin.position.x + direction * speed * CGFloat(dt)
        if direction > 0 {
            newX = min(newX, targetX)
        } else {
            newX = max(newX, targetX)
        }
        newX = clamp(newX, ledge.minX, ledge.maxX)
        let moved = abs(newX - penguin.position.x)
        penguin.position.x = newX
        penguin.position.y = feetY(on: ledge, at: newX)
        penguin.facing = direction >= 0 ? 1 : -1
        penguin.isWalking = false

        penguin.trailTimer += dt
        if penguin.trailTimer >= 0.04, moved > 0.01 {
            penguin.trailTimer = 0
            let trailPoint = CGPoint(
                x: newX - direction * CGFloat(settings.penguinSize) * 0.35,
                y: penguin.position.y + 3
            )
            spawnSnowTrailPuff(at: trailPoint, direction: direction)
        }
    }

    private func updateBuildingSnowman(
        _ penguin: PenguinRuntime,
        ledge: PenguinLedge,
        surface: SnowSurfaceID,
        targetX: CGFloat,
        stage: Int,
        dt: TimeInterval
    ) {
        guard let runtime = surfaces[surface], runtime.isLive else {
            penguin.position.y = feetY(on: ledge, at: penguin.position.x)
            return
        }
        // Stand beside the construction spot and face it.
        let approachedFromLeft = penguin.position.x <= targetX
        let standOffset = CGFloat(settings.penguinSize) * 0.42 + 10
        let standX = clamp(targetX + (approachedFromLeft ? -standOffset : standOffset), ledge.minX, ledge.maxX)
        let dx = standX - penguin.position.x
        let speed = CGFloat(36.0 * energyProfile.penguinSpeedScale)
        if abs(dx) > 1.5 {
            let step = min(abs(dx), speed * CGFloat(dt))
            penguin.position.x += dx > 0 ? step : -step
            penguin.facing = dx > 0 ? 1 : -1
            penguin.isWalking = true
        } else {
            penguin.facing = targetX >= penguin.position.x ? 1 : -1
            penguin.isWalking = false
        }
        penguin.position.x = clamp(penguin.position.x, ledge.minX, ledge.maxX)
        penguin.position.y = feetY(on: ledge, at: penguin.position.x)

        // Carve snow from the cap around the construction spot.
        let capX = clamp(targetX - runtime.localX, 0, runtime.width)
        let radius = 15 + CGFloat(stage) * 1.5
        let removed = runtime.heightmap.removeSnow(atX: capX, radius: radius, maxArea: Float(150.0 * dt) + 0.6)
        if removed > 0 {
            runtime.dirty = true
            runtime.forceRedraw = true
            refreshStructures(on: surface)
        }

        // Little snow puffs while rolling/shaping each ball.
        penguin.fxTimer -= dt
        if penguin.fxTimer <= 0 {
            penguin.fxTimer = 0.22
            let snowY = runtime.localY + CGFloat(runtime.heightmap.height(atX: capX)) + 4
            spawnSmallSnowParticle(
                at: CGPoint(x: targetX, y: snowY),
                velocity: CGVector(
                    dx: -penguin.facing * CGFloat.random(in: 12...36),
                    dy: CGFloat.random(in: 24...60)
                ),
                radius: CGFloat.random(in: 1.2...2.4),
                lifetime: 0.45,
                gravity: -320
            )
        }

        penguin.buildStageTimer += dt
        if penguin.buildStageTimer >= 1.25 {
            penguin.buildStageTimer = 0
            applyPenguinEffects(penguin.fsm.handle(.advanceBuildingSnowman))
        }
    }

    private func updatePenguinAmbientFx(_ penguin: PenguinRuntime, dt: TimeInterval) {
        switch penguin.fsm.state {
        case .dancing:
            penguin.fxTimer -= dt
            if penguin.fxTimer <= 0 {
                penguin.fxTimer = 0.55
                spawnEmoji("🎵", at: penguin.position, count: 1, yOffset: CGFloat(settings.penguinSize) + 8)
            }
        case .shakingOffSnow:
            penguin.fxTimer -= dt
            if penguin.fxTimer <= 0 {
                penguin.fxTimer = 0.3
                spawnSnowBurst(
                    at: CGPoint(x: penguin.position.x, y: penguin.position.y + CGFloat(settings.penguinSize) * 0.65),
                    radius: 8,
                    count: 3
                )
            }
        default:
            break
        }
    }

    private func updateShovelMovement(_ penguin: PenguinRuntime, ledge: PenguinLedge, dt: TimeInterval) {
        let speed = CGFloat(13.0 * energyProfile.penguinSpeedScale)
        var nextX = penguin.position.x + penguin.facing * speed * CGFloat(dt)
        let ranges = visibleRanges(for: ledge)
        if let range = ranges.first(where: { $0.contains(penguin.position.x) }) {
            nextX = clamp(nextX, range.lowerBound, range.upperBound)
        } else {
            nextX = clamp(nextX, ledge.minX, ledge.maxX)
        }
        penguin.position.x = nextX
        penguin.position.y = feetY(on: ledge, at: nextX)
    }

    private func brushX(for penguin: PenguinRuntime, ledge: PenguinLedge) -> CGFloat {
        let points = CGFloat(settings.penguinSize)
        return clamp(penguin.position.x + penguin.facing * (14 + 0.18 * points), ledge.minX, ledge.maxX)
    }

    private func penguinCanShovel(_ penguin: PenguinRuntime, ledge: PenguinLedge) -> Bool {
        guard let surfaceID = ledge.surface, let runtime = surfaces[surfaceID], runtime.isLive else { return false }
        let bx = brushX(for: penguin, ledge: ledge)
        let capX = bx - runtime.localX
        guard capX >= 0, capX <= runtime.width, isVisibleLocalX(capX, on: runtime) else { return false }
        guard runtime.heightmap.height(atX: capX) > 4.0 else { return false }

        // Do not shovel under or right next to any placed snow structure.
        let clearance = 12 + CGFloat(settings.penguinSize) * 0.22
        for structure in structures.values where structure.surface == surfaceID {
            let structureX = runtime.localX + structure.anchorX
            if abs(structureX - bx) <= structure.maxRadius + clearance {
                return false
            }
        }
        return true
    }

    private func shovelSnow(_ penguin: PenguinRuntime, deltaTime: TimeInterval) {
        guard let ledge = penguin.ledge, let surfaceID = ledge.surface, let runtime = surfaces[surfaceID], runtime.isLive else { return }
        let bx = brushX(for: penguin, ledge: ledge)
        let capX = bx - runtime.localX
        guard capX >= 0, capX <= runtime.width, isVisibleLocalX(capX, on: runtime) else { return }
        // Clear an elongated swath along the edge (not just one round pit): several overlapping
        // samples spread around the brush, sharing the same per-frame snow budget.
        let radius = 11 + CGFloat(settings.penguinSize) * 0.09
        let stripHalf = 16 + CGFloat(settings.penguinSize) * 0.20
        let offsets: [CGFloat] = [-stripHalf, -stripHalf / 3, stripHalf / 3, stripHalf]
        let budget = (Float(650.0 * max(0, deltaTime)) + 4) / Float(offsets.count)
        var totalRemoved: Float = 0
        for offset in offsets {
            let sampleX = capX + offset
            guard sampleX >= 0, sampleX <= runtime.width, isVisibleLocalX(sampleX, on: runtime) else { continue }
            totalRemoved += runtime.heightmap.removeSnow(atX: sampleX, radius: radius, maxArea: budget)
        }
        if totalRemoved > 0 {
            runtime.dirty = true
            runtime.forceRedraw = true
            refreshStructures(on: surfaceID)
        }
    }

    // MARK: - Drag-and-drop fall physics

    private func startPenguinFall(_ penguin: PenguinRuntime) {
        let startY: CGFloat
        let velocityY: CGFloat
        if case .falling(let y, let vy) = penguin.fsm.state {
            startY = y
            velocityY = vy
        } else {
            startY = penguin.position.y
            velocityY = 0
        }
        penguin.relocation = nil
        penguin.fallStartY = startY
        penguin.fallStartVelocityY = velocityY
        penguin.fallVelocity = CGVector(dx: 0, dy: velocityY)
        penguin.isBodyFalling = true
        penguin.buriedSurface = nil
        penguin.fallLandingSurface = nil
        penguin.fallLandingX = penguin.position.x
        penguin.node.stopAnimations()
        penguin.node.zRotation = 0
    }

    private func updatePenguinFall(_ penguin: PenguinRuntime, dt: TimeInterval) {
        guard penguin.isBodyFalling else { return }
        let oldY = penguin.position.y
        penguin.fallVelocity.dy -= fallGravity * CGFloat(dt)
        let newY = oldY + penguin.fallVelocity.dy * CGFloat(dt)
        penguin.node.zRotation = 0

        if penguin.fallVelocity.dy <= 0,
           let landing = firstLandingSurface(x: penguin.position.x, fromY: oldY, toY: newY) {
            landPenguin(penguin, on: landing.runtime, landingX: landing.x, topY: landing.topY)
            return
        }

        penguin.position.y = newY
        let bottomY = safeBottomLocalY
        if newY <= bottomY {
            let bottomLedge = PenguinLedge(surface: nil, localX: 0, hardY: bottomY, width: max(1, size.width))
            let landingX = clamp(penguin.position.x, bottomLedge.minX, bottomLedge.maxX)
            let dropHeight = max(0, penguin.fallStartY - bottomLedge.hardY)
            penguin.position = CGPoint(x: landingX, y: bottomLedge.hardY)
            penguin.ledge = bottomLedge
            penguin.isBodyFalling = false
            penguin.fallVelocity = .zero
            penguin.fallLandingSurface = nil
            penguin.fallLandingX = landingX
            penguin.buriedSurface = nil
            penguin.patrolTimeLeft = TimeInterval.random(in: 12.0...28.0)
            applyPenguinEffects(penguin.fsm.handle(.landedWithImpact(dropHeight: dropHeight, snowHeight: 0)))
        }
    }

    private func firstLandingSurface(
        x: CGFloat,
        fromY: CGFloat,
        toY: CGFloat
    ) -> (runtime: SurfaceRuntime, x: CGFloat, topY: CGFloat)? {
        var best: (runtime: SurfaceRuntime, x: CGFloat, topY: CGFloat)?
        for runtime in surfaces.values where runtime.isLive {
            let capX = x - runtime.localX
            guard capX >= 0, capX <= runtime.width else { continue }
            guard isVisibleLocalX(capX, on: runtime) else { continue }
            let topY = runtime.localY + CGFloat(runtime.heightmap.height(atX: capX))
            guard fromY >= topY - 0.5, toY <= topY else { continue }
            if best == nil || topY > best!.topY {
                best = (runtime, x, topY)
            }
        }
        return best
    }

    private func landPenguin(_ penguin: PenguinRuntime, on runtime: SurfaceRuntime, landingX: CGFloat, topY: CGFloat) {
        let localCapX = clamp(landingX - runtime.localX, 0, runtime.width)
        let snowHeight = runtime.heightmap.height(atX: localCapX)
        let dropHeight = max(0, penguin.fallStartY - topY)

        penguin.position = CGPoint(x: landingX, y: topY)
        penguin.ledge = PenguinLedge(
            surface: runtime.id,
            localX: runtime.localX,
            hardY: runtime.localY,
            width: runtime.width
        )
        penguin.isBodyFalling = false
        penguin.fallVelocity = .zero
        penguin.node.zRotation = 0
        penguin.fallLandingSurface = runtime.id
        penguin.fallLandingX = landingX
        penguin.patrolTimeLeft = TimeInterval.random(in: 12.0...28.0)
        applyPenguinEffects(penguin.fsm.handle(.landedWithImpact(dropHeight: dropHeight, snowHeight: snowHeight)))
    }

    // MARK: - State transitions and effects

    private func synchronizePenguinState(_ penguin: PenguinRuntime) {
        let oldState = penguin.lastState
        let newState = penguin.fsm.state
        guard oldState != newState else { return }
        penguin.lastState = newState

        if case .buildingSnowman = oldState, case .buildingSnowman = newState {
            penguin.buildStageTimer = 0
        }

        switch newState {
        case .buriedInSnow:
            compressSnowUnderPenguin(penguin, count: 16)
            penguin.buriedSurface = penguin.ledge?.surface
        case .emergingFromSnow:
            penguin.buriedSurface = nil
        case .grabbed:
            penguin.isBodyFalling = false
            penguin.fallVelocity = .zero
            penguin.relocation = nil
        case .petting:
            if case .buildingSnowman(let surface, let targetX, let stage) = oldState, stage >= 2 {
                completeAutonomousSnowman(on: surface, atX: targetX)
            }
        case .bellySliding:
            penguin.trailTimer = 0
        default:
            break
        }
    }

    private func compressSnowUnderPenguin(_ penguin: PenguinRuntime, count: Int) {
        guard let ledge = penguin.ledge, let surfaceID = ledge.surface,
              let runtime = surfaces[surfaceID], runtime.isLive else {
            spawnSnowBurst(
                at: CGPoint(x: penguin.position.x, y: penguin.position.y + 2),
                radius: 12,
                count: count
            )
            return
        }
        let capX = clamp(penguin.position.x - runtime.localX, 0, runtime.width)
        let localHeight = runtime.heightmap.height(atX: capX)
        let compression = min(max(3, localHeight * 0.38), 8)
        runtime.heightmap.compress(atX: capX, radius: 16, compression: compression, ridge: compression * 0.45)
        runtime.dirty = true
        runtime.forceRedraw = true
        runtime.capNode.update(heightmap: runtime.heightmap)
        refreshStructures(on: surfaceID)
        spawnSnowBurst(
            at: CGPoint(x: penguin.position.x, y: runtime.localY + CGFloat(localHeight) + 2),
            radius: 18,
            count: count
        )
    }

    private func completeAutonomousSnowman(on surface: SnowSurfaceID, atX targetX: CGFloat) {
        guard let runtime = surfaces[surface], runtime.isLive else { return }
        var anchorX = clamp(targetX - runtime.localX, 24, max(24, runtime.width - 24))
        for other in structures.values where other.surface == surface {
            let otherX = other.anchorX
            if abs(otherX - anchorX) < other.maxRadius + 34 {
                let direction: CGFloat = anchorX >= otherX ? 1 : -1
                anchorX = clamp(otherX + direction * (other.maxRadius + 40), 24, max(24, runtime.width - 24))
            }
        }
        // Use the same builder and natural size-class variation as user-rolled snowballs so
        // penguin-built snowmen are indistinguishable from hand-built ones.
        let baseRadius = CGFloat.random(in: SnowballSizeClass.largeRange)
        let middleRadius = CGFloat.random(in: SnowballSizeClass.mediumRange)
        let headRadius = CGFloat.random(in: SnowballSizeClass.smallRange)
        var model = PlacedSnowStack(surface: surface, anchorX: anchorX)
        var rng = SystemRandomNumberGenerator()
        _ = SnowmanBuilder.appendTier(radius: baseRadius, to: &model, using: &rng)
        _ = SnowmanBuilder.appendTier(radius: middleRadius, to: &model, using: &rng)
        _ = SnowmanBuilder.appendTier(radius: headRadius, to: &model, using: &rng)
        addStructure(model: model, anchorX: anchorX)
        if let stack = structures[model.id] {
            finishSnowmanAssembly(stack)
        }
        structuresDidMutate()
    }

    private func applyPenguinEffects(_ effects: [PenguinEffect]) {
        guard let penguin else { return }
        for effect in effects {
            switch effect {
            case .setEmotion(let emotion):
                penguin.node.setEmotion(emotion)
            case .emitHearts:
                spawnEmoji("❤️", at: penguin.position, count: 2, yOffset: CGFloat(settings.penguinSize) + 12)
            case .emitStars:
                spawnEmoji("✨", at: penguin.position, count: 2, yOffset: CGFloat(settings.penguinSize) + 16)
            case .emitNotes:
                spawnEmoji("🎵", at: penguin.position, count: 2, yOffset: CGFloat(settings.penguinSize) + 10)
            case .emitPuff:
                spawnSnowBurst(at: CGPoint(x: penguin.position.x, y: penguin.position.y + CGFloat(settings.penguinSize) * 0.4), radius: 8, count: 5)
            case .shake:
                penguin.node.playShake()
            case .fall:
                startPenguinFall(penguin)
            case .showDizzy:
                spawnEmoji("💫", at: penguin.position, count: 2, yOffset: CGFloat(settings.penguinSize) + 12)
            case .hideDizzy:
                break
            case .shovel(let shovelDt):
                shovelSnow(penguin, deltaTime: shovelDt)
            case .stopShoveling:
                break
            }
        }
        synchronizePenguinState(penguin)
        // Animation syncing is deferred to updatePenguin's movement phase. Syncing here would
        // briefly switch patrolling to idle before movement sets `isWalking`, restarting the walk
        // cycle every frame and making the penguin glide instead of animate.
    }

    // MARK: - Context menu commands

    func triggerMenuCommand(_ command: PenguinMenuCommand) {
        guard let penguin else { return }
        if penguin.fsm.hovered {
            applyPenguinEffects(penguin.fsm.handle(.cursorExited))
        }
        let ledges = availableLedges()
        let fallback = ledges.first(where: { $0.surface == nil }) ?? PenguinLedge(surface: nil, localX: 0, hardY: safeBottomLocalY, width: max(1, size.width))
        if penguin.ledge == nil {
            let start = ledges.first ?? fallback
            let x = nearestVisibleX(to: start.midX, on: start)
            penguin.ledge = start
            penguin.position = CGPoint(x: x, y: feetY(on: start, at: x))
        }
        let ledge = penguin.ledge ?? fallback
        let pointX = penguin.position.x

        func resetToPatrolIfNeeded() {
            switch penguin.fsm.state {
            case .idle, .patrolling, .shoveling:
                break
            default:
                applyPenguinEffects(penguin.fsm.handle(.startWalking))
            }
        }

        switch command {
        case .idle:
            applyPenguinEffects(penguin.fsm.handle(.startIdle))
        case .walk:
            applyPenguinEffects(penguin.fsm.handle(.startWalking))
            penguin.patrolTimeLeft = TimeInterval.random(in: 10.0...20.0)
        case .bellySlide:
            resetToPatrolIfNeeded()
            if let surfaceID = ledge.surface, let runtime = surfaces[surfaceID] {
                let mid = runtime.localX + runtime.width / 2
                let direction: CGFloat = pointX <= mid ? 1 : -1
                let target = clamp(pointX + direction * 80, ledge.minX, ledge.maxX)
                applyPenguinEffects(penguin.fsm.handle(.startBellySliding(surface: surfaceID, direction: direction, targetX: target)))
            }
        case .shovel:
            applyPenguinEffects(penguin.fsm.handle(.startWalking))
            applyPenguinEffects(penguin.fsm.handle(.beginShoveling))
        case .roll:
            resetToPatrolIfNeeded()
            if let surfaceID = ledge.surface {
                let free = freePatrolSegments(on: ledge, snowmenOnly: false)
                let target: CGFloat
                if let segment = free.first(where: { $0.contains(pointX + 40) }) {
                    target = clamp(pointX + 40, segment.lowerBound, segment.upperBound)
                } else if let segment = free.first {
                    target = (segment.lowerBound + segment.upperBound) / 2
                } else {
                    target = clamp(pointX + 40, ledge.minX, ledge.maxX)
                }
                applyPenguinEffects(penguin.fsm.handle(.startBuildingSnowman(surface: surfaceID, targetX: target)))
            }
        case .diveEmerge:
            resetToPatrolIfNeeded()
            if let surfaceID = ledge.surface {
                applyPenguinEffects(penguin.fsm.handle(.startDivingInSnow(surface: surfaceID, targetX: pointX)))
            }
        case .dance:
            applyPenguinEffects(penguin.fsm.handle(.startDancing(duration: 3.0)))
        case .snowfall:
            applyPenguinEffects(penguin.fsm.handle(.startShakingOffSnow))
        case .nervous:
            applyPenguinEffects(penguin.fsm.handle(.startNervous))
        case .happy:
            applyPenguinEffects(penguin.fsm.handle(.startHappy))
        case .angry:
            applyPenguinEffects(penguin.fsm.handle(.startAngry))
        default:
            break
        }
        syncPenguinNode(penguin)
        rebuildInteractiveBounds()
        notifyReasonsIfChanged()
    }
}

private extension SnowSurfaceID {
    var isDock: Bool {
        if case .dock = self { return true }
        return false
    }
}
