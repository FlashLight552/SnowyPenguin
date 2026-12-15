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
    var heightmap: SnowCapHeightmap
    let capNode: SnowCapNode
    var dirty = true
    var forceRedraw = true
    var lastRedrawTime: TimeInterval = -10

    init(id: SnowSurfaceID, layout: SurfaceLayout, localX: CGFloat, localY: CGFloat, width: CGFloat, heightmap: SnowCapHeightmap, capNode: SnowCapNode) {
        self.id = id
        self.layout = layout
        self.localX = localX
        self.localY = localY
        self.width = width
        self.isLive = layout.isLive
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

private final class PenguinRuntime {
    let node: PenguinNode
    var fsm = PenguinStateMachine()
    var position: CGPoint = .zero
    var facing: CGFloat = 1
    var ledge: PenguinLedge?
    var relocation: PenguinRelocation?
    var ignoredSnowmen: Set<UUID> = []
    var patrolTimeLeft: TimeInterval = 5.5
    var fallVelocity: CGVector = .zero
    var fallLandingSurface: SnowSurfaceID?
    var fallLandingX: CGFloat = 0
    var isBodyFalling = false

    init(size: Double) {
        self.node = PenguinNode(size: size)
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

    private var assemblyTimeLeft: TimeInterval = 0
    private var snowmanInteractionTimeLeft: TimeInterval = 0
    private var destructionTimeLeft: TimeInterval = 0

    private let projectileGravity: CGFloat = 900
    private let fallGravity: CGFloat = 1000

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

        worldMaskNode.fillColor = .white
        worldMaskNode.strokeColor = .clear
        worldMaskNode.isAntialiased = false

        let crop = SKCropNode()
        crop.maskNode = worldMaskNode
        crop.zPosition = 10
        worldContainer.addChild(crop)

        capContainer.zPosition = 10
        structureContainer.zPosition = 20
        crop.addChild(capContainer)
        crop.addChild(structureContainer)

        activeLayer.zPosition = 30
        addChild(activeLayer)
        fxLayer.zPosition = 40
        addChild(fxLayer)

        updateWorldMask()
    }

    // MARK: - Public configuration

    func resetClock() {
        lastUpdateTime = nil
    }

    /// Cancels transient pointer/projectile state on full pause while keeping snow caps and snowmen.
    func suspendInteractions() {
        if let held = heldBall {
            held.node.removeFromParent()
            heldBall = nil
        }
        pointerSamples.removeAll()
        hideAllSnapHighlights(except: nil)
        for projectile in projectiles {
            projectile.node.removeFromParent()
        }
        projectiles.removeAll()
        assemblyTimeLeft = 0
        snowmanInteractionTimeLeft = 0
        destructionTimeLeft = 0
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
        let bounds = CGRect(origin: .zero, size: size)
        let path = CGMutablePath()

        guard let hole = holeLocalRect,
              hole.width > 0.5,
              hole.height > 0.5,
              hole.intersects(bounds) else {
            // No active window: the whole world layer is visible.
            path.addRect(bounds)
            worldMaskNode.path = path
            return
        }

        let clipped = hole.intersection(bounds)
        // SKShapeNode has no even-odd fill rule, so the crop mask is built from four
        // non-overlapping rectangles forming a rectangular ring around the active window.
        let left = CGRect(x: bounds.minX, y: bounds.minY, width: max(0, clipped.minX - bounds.minX), height: bounds.height)
        let right = CGRect(x: clipped.maxX, y: bounds.minY, width: max(0, bounds.maxX - clipped.maxX), height: bounds.height)
        let bottom = CGRect(x: clipped.minX, y: bounds.minY, width: clipped.width, height: max(0, clipped.minY - bounds.minY))
        let top = CGRect(x: clipped.minX, y: clipped.maxY, width: clipped.width, height: max(0, bounds.maxY - clipped.maxY))

        for rect in [left, right, bottom, top] where rect.width > 0.01 && rect.height > 0.01 {
            path.addRect(rect)
        }
        worldMaskNode.path = path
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
    }

    private func addSurface(id: SnowSurfaceID, layout: SurfaceLayout) {
        let width = max(1, layout.width)
        let heightmap = SnowCapHeightmap(width: width)
        let capNode = SnowCapNode()
        let localX = layout.baseX - screen.frame.minX
        let localY = layout.topY - screen.frame.minY
        let runtime = SurfaceRuntime(
            id: id,
            layout: layout,
            localX: localX,
            localY: localY,
            width: width,
            heightmap: heightmap,
            capNode: capNode
        )
        capNode.position = CGPoint(x: localX, y: localY)
        capNode.update(heightmap: heightmap)
        capContainer.addChild(capNode)
        surfaces[id] = runtime
    }

    private func updateSurface(_ runtime: SurfaceRuntime, layout: SurfaceLayout) {
        runtime.layout = layout
        runtime.localX = layout.baseX - screen.frame.minX
        runtime.localY = layout.topY - screen.frame.minY
        runtime.width = max(1, layout.width)
        runtime.isLive = layout.isLive

        if abs(runtime.heightmap.width - runtime.width) > 0.5 {
            runtime.heightmap.resample(toWidth: runtime.width)
        }
        runtime.capNode.position = CGPoint(x: runtime.localX, y: runtime.localY)
        runtime.dirty = true
        runtime.forceRedraw = true
        refreshStructures(on: runtime.id)
    }

    private func removeSurfaceInternal(_ id: SnowSurfaceID) {
        if let runtime = surfaces.removeValue(forKey: id) {
            runtime.capNode.removeFromParent()
        }
        removeStructuresInternal(on: id)
    }

    private func clearActiveWindowCaps() {
        for runtime in surfaces.values where runtime.isLive {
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
        structures[model.id] = runtime
        refreshStructure(runtime)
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
                    runtime.heightmap.accumulate(deltaTime: dt, rate: settings.capAccumulationRate)
                }
            case .window:
                switch settings.focusBehavior {
                case .accumulate:
                    if settings.capActive {
                        runtime.heightmap.accumulate(deltaTime: dt, rate: settings.capAccumulationRate)
                    }
                case .melt:
                    runtime.heightmap.melt(deltaTime: dt, rate: settings.capMeltRate)
                case .bare:
                    if !runtime.heightmap.isEmpty {
                        runtime.heightmap.clearAll()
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
    }

    // MARK: - Reasons / FPS

    private func computeReasons() -> InteractionReasons {
        var reasons: InteractionReasons = []
        if heldBall != nil { reasons.insert(.rollingSnowball) }
        if !projectiles.isEmpty { reasons.insert(.snowballFlight) }
        if assemblyTimeLeft > 0 { reasons.insert(.snowmanAssembly) }
        if snowmanInteractionTimeLeft > 0 { reasons.insert(.snowmanInteraction) }
        if destructionTimeLeft > 0 { reasons.insert(.snowmanDestruction) }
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
        if let penguin, penguinHitRect(penguin).insetBy(dx: -3, dy: -3).contains(point) {
            return true
        }
        for structure in structures.values where structure.isSnowman {
            for (index, center) in structure.tierCenters.enumerated() {
                let radius = index < structure.model.radii.count ? structure.model.radii[index] : 10
                if Collision2D.circlesOverlap(point, 3, center, radius + 2) {
                    return true
                }
            }
        }
        return liveCapSurface(at: point) != nil
    }

    func updateCursor(_ point: CGPoint?) {
        guard let penguin else { return }
        let hoverNow = point.map { penguinHitRect(penguin).insetBy(dx: -4, dy: -4).contains($0) } ?? false
        guard hoverNow != penguin.fsm.hovered else { return }
        applyPenguinEffects(penguin.fsm.handle(hoverNow ? .cursorEntered : .cursorExited))
        rebuildInteractiveBounds()
        notifyReasonsIfChanged()
    }

    private func liveCapSurface(at point: CGPoint) -> SurfaceRuntime? {
        for runtime in surfaces.values where runtime.isLive {
            let capX = point.x - runtime.localX
            guard capX >= 0, capX <= runtime.width else { continue }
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

        for structure in structures.values where structure.isSnowman {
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
        guard heldBall == nil else { return }

        // 1. Penguin petting / click.
        if let penguin, penguinHitRect(penguin).insetBy(dx: -4, dy: -4).contains(point) {
            applyPenguinEffects(penguin.fsm.handle(.clicked))
            penguin.node.playPetBounce()
            rebuildInteractiveBounds()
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
        guard var held = heldBall else { return }

        let now = CACurrentMediaTime()
        recordPointerSample(PointerSample(time: now, point: point))

        let previousCenter = held.center
        let target = CGPoint(x: point.x + held.grabOffset.dx, y: point.y + held.grabOffset.dy)
        held.center = target
        held.isTouching = false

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
            for surface in surfaces.values where surface.isLive {
                let capX = held.center.x - surface.localX
                guard capX >= -held.radius, capX <= surface.width + held.radius else { continue }
                let snowTop = surface.localY + CGFloat(surface.heightmap.height(atX: capX))
                let bottom = held.center.y - held.radius
                guard bottom <= snowTop + 3.0, held.center.y >= surface.localY - held.radius * 0.5 else { continue }

                held.isTouching = true
                held.center.y = surface.localY + CGFloat(surface.heightmap.height(atX: capX)) + held.radius - SnowballRolling.contactSink

                let horizontalMove = abs(held.center.x - previousCenter.x)
                if horizontalMove > 0.05 {
                    let capacity = SnowballRolling.remainingCapacityArea(from: held.radius)
                    // At maximum size the ball still carves snow under it, it just cannot grow further.
                    let allowedArea: Float? = capacity > 0.5 ? capacity : nil
                    let removed = surface.heightmap.removeSnow(
                        atX: capX,
                        radius: SnowballRolling.footprintRadius(for: held.radius),
                        maxArea: allowedArea
                    )
                    if removed > 0 {
                        let newRadius = SnowballRolling.radius(afterCollectingArea: removed, currentRadius: held.radius)
                        held.radius = newRadius
                        held.node.setRadius(newRadius)
                        surface.dirty = true
                        surface.forceRedraw = true
                        refreshStructures(on: surface.id)
                        let updatedHeight = CGFloat(surface.heightmap.height(atX: capX))
                        held.center.y = surface.localY + updatedHeight + newRadius - SnowballRolling.contactSink
                    }
                }

                let dx = held.center.x - previousCenter.x
                held.node.zRotation -= dx / max(4, held.radius)
                break
            }
        }

        held.node.position = held.center
        heldBall = held
    }

    func endInteraction(at point: CGPoint) {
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
                    refreshStructure(stack)
                    finishSnowmanAssembly(stack)
                } else {
                    stack.stackNode?.update(radii: model.radii)
                    refreshStructure(stack)
                }
                clearPointerSamples()
                hideAllSnapHighlights(except: nil)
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
        notifyReasonsIfChanged()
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

    private func liveCapSurface(touchingCenter: CGPoint, radius: CGFloat) -> SurfaceRuntime? {
        for runtime in surfaces.values where runtime.isLive {
            let capX = touchingCenter.x - runtime.localX
            guard capX >= -radius, capX <= runtime.width + radius else { continue }
            let snowTop = runtime.localY + CGFloat(runtime.heightmap.height(atX: capX))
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

    private func destroyStructure(_ id: UUID) {
        guard let structure = structures.removeValue(forKey: id) else { return }
        structure.stackNode?.removeFromParent()
        structure.snowmanNode?.removeFromParent()
        if heldBall?.snappedStackID == id {
            heldBall?.snappedStackID = nil
        }
        spawnSnowBurst(at: structure.basePosition, radius: structure.maxRadius, count: structure.isSnowman ? 30 : 16)
        destructionTimeLeft = max(destructionTimeLeft, 0.7)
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
            let start = ledges.first ?? PenguinLedge(surface: nil, localX: 0, hardY: 0, width: max(1, size.width))
            runtime.ledge = start
            runtime.position = CGPoint(x: start.midX, y: feetY(on: start, at: start.midX))
            runtime.node.position = runtime.position
            runtime.node.setSize(settings.penguinSize)
            activeLayer.addChild(runtime.node)
            penguin = runtime
        } else if let penguin {
            penguin.node.removeFromParent()
            self.penguin = nil
            // The target display changed: drop transient balls/projectiles owned by this stage.
            suspendInteractions()
        }
        rebuildInteractiveBounds()
        notifyReasonsIfChanged()
    }

    private func availableLedges() -> [PenguinLedge] {
        var result: [PenguinLedge] = []
        for runtime in surfaces.values where runtime.isLive {
            // Skip surfaces whose top edge is far off-screen; the penguin falls back to the Dock/bottom ledge.
            guard runtime.width >= 28, runtime.localY >= 8, runtime.localY <= size.height - 8 else { continue }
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
            result.append(PenguinLedge(surface: nil, localX: 0, hardY: 0, width: max(1, size.width)))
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

    private func updatePenguin(deltaTime dt: TimeInterval) {
        guard let penguin else { return }
        let ledges = availableLedges()
        let fallback = ledges.first(where: { $0.surface == nil }) ?? PenguinLedge(surface: nil, localX: 0, hardY: 0, width: max(1, size.width))

        // 1. Relocation hop between window and Dock / fallback.
        if penguin.fsm.state == .relocating, var relocation = penguin.relocation {
            relocation.elapsed += dt
            let progress = min(1, relocation.elapsed / max(0.01, relocation.duration))
            let targetLedge = ledges.first(where: { $0.surface == relocation.targetSurface }) ?? fallback
            let targetY = feetY(on: targetLedge, at: relocation.targetX)
            let target = CGPoint(x: relocation.targetX, y: targetY)
            let eased = CGFloat(progress * progress * (3 - 2 * progress))
            let arc = sin(CGFloat(progress) * .pi) * 26
            penguin.position = CGPoint(
                x: relocation.start.x + (target.x - relocation.start.x) * eased,
                y: relocation.start.y + (target.y - relocation.start.y) * eased + arc
            )
            penguin.relocation = relocation
            penguin.node.position = penguin.position

            if progress >= 1 {
                penguin.position = target
                penguin.ledge = targetLedge
                penguin.relocation = nil
                penguin.patrolTimeLeft = TimeInterval.random(in: 5.0...9.0)
                penguin.ignoredSnowmen.removeAll()
                applyPenguinEffects(penguin.fsm.handle(.finishedRelocating))
                penguin.node.position = penguin.position
            }
            return
        } else if penguin.fsm.state != .relocating {
            penguin.relocation = nil
        }

        // 2. Falling after a hard hit.
        if penguin.fsm.state == .falling {
            updatePenguinFall(penguin, ledges: ledges, fallback: fallback, dt: dt)
            syncPenguinNode(penguin)
            return
        }

        // 3. Dazed / recovering: stay put, advance FSM timers.
        if penguin.fsm.state == .dazed || penguin.fsm.state == .recovering {
            if let current = penguin.ledge {
                if let surface = current.surface, let updated = ledges.first(where: { $0.surface == surface }) {
                    penguin.ledge = updated
                    penguin.position.y = feetY(on: updated, at: penguin.position.x)
                } else if current.surface == nil {
                    penguin.ledge = fallback
                    penguin.position.y = feetY(on: fallback, at: penguin.position.x)
                } else {
                    penguin.ledge = fallback
                    penguin.position = CGPoint(
                        x: clamp(penguin.position.x, fallback.minX, fallback.maxX),
                        y: feetY(on: fallback, at: clamp(penguin.position.x, fallback.minX, fallback.maxX))
                    )
                }
            }
            let effects = penguin.fsm.update(deltaTime: dt, canShovel: false)
            applyPenguinEffects(effects)
            syncPenguinNode(penguin)
            return
        }

        // 4. Make sure the current ledge still exists.
        if penguin.ledge == nil {
            let start = ledges.first ?? fallback
            penguin.ledge = start
            penguin.position = CGPoint(x: start.midX, y: feetY(on: start, at: start.midX))
        }
        if let current = penguin.ledge, let surface = current.surface {
            if let updated = ledges.first(where: { $0.surface == surface }) {
                penguin.ledge = updated
            } else {
                let alternative = ledges.first(where: { $0.surface != surface }) ?? fallback
                startRelocation(penguin, to: alternative)
                syncPenguinNode(penguin)
                return
            }
        }
        guard let ledge = penguin.ledge else { return }
        penguin.position.x = clamp(penguin.position.x, ledge.minX, ledge.maxX)

        // 5. Advance timed FSM states / shoveling.
        let canShovel = penguinCanShovel(penguin, ledge: ledge)
        let effects = penguin.fsm.update(deltaTime: dt, canShovel: canShovel)
        applyPenguinEffects(effects)

        // 6. State-specific movement.
        switch penguin.fsm.state {
        case .idle, .shoveling, .attentive, .petting, .admiring, .angry:
            penguin.position.y = feetY(on: ledge, at: penguin.position.x)
        case .patrolling:
            updatePenguinPatrol(penguin, ledge: ledge, ledges: ledges, fallback: fallback, canShovel: canShovel, dt: dt)
        case .relocating, .falling, .dazed, .recovering:
            break
        }

        syncPenguinNode(penguin)
    }

    private func syncPenguinNode(_ penguin: PenguinRuntime) {
        penguin.node.position = penguin.position
        penguin.node.setFacing(penguin.facing)
    }

    private func startRelocation(_ penguin: PenguinRuntime, to target: PenguinLedge) {
        let effects = penguin.fsm.beginRelocating()
        guard !effects.isEmpty, penguin.fsm.state == .relocating else { return }
        applyPenguinEffects(effects)

        let span = max(0, target.maxX - target.minX)
        let targetX: CGFloat
        if span > 1 {
            targetX = target.minX + span * CGFloat.random(in: 0.25...0.75)
        } else {
            targetX = target.midX
        }
        penguin.relocation = PenguinRelocation(
            start: penguin.position,
            targetX: targetX,
            targetSurface: target.surface,
            duration: 0.55
        )
        penguin.facing = targetX >= penguin.position.x ? 1 : -1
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

    private func updatePenguinPatrol(
        _ penguin: PenguinRuntime,
        ledge: PenguinLedge,
        ledges: [PenguinLedge],
        fallback: PenguinLedge,
        canShovel: Bool,
        dt: TimeInterval
    ) {
        // Admire a snowman when encountering one on the same ledge.
        if let surfaceID = ledge.surface, !penguin.fsm.hovered {
            let snowmen = structures.values
                .filter { $0.surface == surfaceID && $0.isSnowman && !penguin.ignoredSnowmen.contains($0.id) }
                .map { SnowmanObstacle(id: $0.id, x: (surfaces[surfaceID]?.localX ?? ledge.localX) + $0.anchorX, halfWidth: $0.maxRadius) }
            if let seen = PenguinPatrolPlanner.nearestObstacleID(to: penguin.position.x, obstacles: snowmen, within: 40, facing: penguin.facing) {
                penguin.ignoredSnowmen.insert(seen)
                applyPenguinEffects(penguin.fsm.handle(.snowmanSpotted(seen)))
                penguin.position.y = feetY(on: ledge, at: penguin.position.x)
                return
            }
        }

        // Shovel when snow is deep enough and no snowman/structure is in the way.
        if canShovel, !penguin.fsm.hovered {
            applyPenguinEffects(penguin.fsm.handle(.beginShoveling))
            penguin.position.y = feetY(on: ledge, at: penguin.position.x)
            return
        }

        // Periodically switch between the window top and the Dock.
        penguin.patrolTimeLeft -= dt
        if penguin.patrolTimeLeft <= 0 {
            penguin.patrolTimeLeft = TimeInterval.random(in: 5.0...9.0)
            let alternatives = ledges.filter { $0.surface != ledge.surface && $0.span > 8 }
            if let next = alternatives.randomElement() {
                startRelocation(penguin, to: next)
                return
            }
        }

        let range = ledge.minX...ledge.maxX
        let clearance = CGFloat(settings.penguinSize) * 0.34
        let surfaceObstacles = ledge.surface.map { obstacles(on: $0) } ?? []
        let free = PenguinPatrolPlanner.freeSegments(in: range, obstacles: surfaceObstacles, clearance: clearance)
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
        newX = clamp(newX, range.lowerBound, range.upperBound)
        penguin.position.x = newX
        penguin.position.y = feetY(on: ledge, at: newX)

        if abs(newX - choice.target) < 0.05 {
            penguin.facing = -penguin.facing
            penguin.node.setFacing(penguin.facing)
        }
    }

    private func brushX(for penguin: PenguinRuntime, ledge: PenguinLedge) -> CGFloat {
        let points = CGFloat(settings.penguinSize)
        return clamp(penguin.position.x + penguin.facing * (14 + 0.18 * points), ledge.minX, ledge.maxX)
    }

    private func penguinCanShovel(_ penguin: PenguinRuntime, ledge: PenguinLedge) -> Bool {
        guard let surfaceID = ledge.surface, let runtime = surfaces[surfaceID], runtime.isLive else { return false }
        let bx = brushX(for: penguin, ledge: ledge)
        let capX = bx - runtime.localX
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
        let radius = 13 + CGFloat(settings.penguinSize) * 0.12
        let removed = runtime.heightmap.removeSnow(atX: capX, radius: radius, maxArea: Float(650.0 * max(0, deltaTime)) + 4)
        if removed > 0 {
            runtime.dirty = true
            runtime.forceRedraw = true
            refreshStructures(on: surfaceID)
        }
    }

    private func startPenguinFall(_ penguin: PenguinRuntime) {
        let ledges = availableLedges()
        let fallback = ledges.first(where: { $0.surface == nil }) ?? PenguinLedge(surface: nil, localX: 0, hardY: 0, width: max(1, size.width))

        if let current = penguin.ledge, let surface = current.surface, surface.isDock {
            penguin.fallLandingSurface = surface
            penguin.fallLandingX = clamp(penguin.position.x, current.minX, current.maxX)
        } else if let dock = ledges.first(where: { $0.surface?.isDock == true }) {
            penguin.fallLandingSurface = dock.surface
            penguin.fallLandingX = clamp(penguin.position.x, dock.minX, dock.maxX)
        } else {
            penguin.fallLandingSurface = nil
            penguin.fallLandingX = clamp(penguin.position.x, fallback.minX, fallback.maxX)
        }

        penguin.relocation = nil
        penguin.fallVelocity = CGVector(dx: 0, dy: 190)
        penguin.isBodyFalling = true
        penguin.node.stopAnimations()
        penguin.node.zRotation = 0
    }

    private func updatePenguinFall(_ penguin: PenguinRuntime, ledges: [PenguinLedge], fallback: PenguinLedge, dt: TimeInterval) {
        guard penguin.isBodyFalling else { return }
        let targetLedge = ledges.first(where: { $0.surface == penguin.fallLandingSurface }) ?? fallback
        let landingX = clamp(penguin.fallLandingX, targetLedge.minX, targetLedge.maxX)
        let landingY = feetY(on: targetLedge, at: landingX)

        penguin.fallVelocity.dy -= fallGravity * CGFloat(dt)
        penguin.position.y += penguin.fallVelocity.dy * CGFloat(dt)
        penguin.position.x += (landingX - penguin.position.x) * CGFloat(min(1, dt * 10))
        penguin.node.zRotation = min(1.25, penguin.node.zRotation + CGFloat(dt) * 3.2)

        if penguin.position.y <= landingY, penguin.fallVelocity.dy < 0 {
            penguin.position = CGPoint(x: landingX, y: landingY)
            penguin.ledge = targetLedge
            penguin.isBodyFalling = false
            penguin.fallVelocity = .zero
            penguin.node.zRotation = 0
            penguin.patrolTimeLeft = TimeInterval.random(in: 5.0...9.0)
            applyPenguinEffects(penguin.fsm.handle(.landed))
        }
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
    }
}

private extension SnowSurfaceID {
    var isDock: Bool {
        if case .dock = self { return true }
        return false
    }
}
