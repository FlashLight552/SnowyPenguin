import CoreGraphics
import Foundation

public enum PenguinState: Equatable {
    case idle
    case patrolling
    case shoveling
    case attentive
    /// Happy state entered by a single left click / petting.
    case petting
    case admiring(snowmanID: UUID)
    /// One-shot hit reaction shown before becoming `angry`.
    case hit
    case angry
    /// Penguin is held by the mouse and follows the cursor.
    case grabbed
    /// Free fall after being released from the mouse (gravity applied by the scene).
    case falling(startY: CGFloat, velocityY: CGFloat)
    /// Penguin plunged into a deep cap after a high drop and is temporarily stuck.
    case buriedInSnow
    /// Penguin pops back out of the drift after being buried.
    case emergingFromSnow
    case dazed
    case recovering
    case relocating
    /// Autonomous snowman construction (three stages: base, middle, head).
    case buildingSnowman(surface: SnowSurfaceID, targetX: CGFloat, stage: Int)
    /// Autonomous belly slide across a flat snowy span.
    case bellySliding(surface: SnowSurfaceID, direction: CGFloat, targetX: CGFloat)
    /// Autonomous dive head-first into deep snow.
    case divingInSnow(surface: SnowSurfaceID, targetX: CGFloat)
    /// Autonomous dance for the requested duration.
    case dancing(duration: TimeInterval)
    /// Autonomous shake-off during heavy snowfall.
    case shakingOffSnow
    /// Short startled reaction (melting snow, projectile overhead, etc.).
    case nervous
}

public enum PenguinEmotion: String, Equatable {
    case neutral
    case curious
    case happy
    case proud
    case angry
    case shocked
    case dizzy
    case grumpy
}

public enum PenguinEvent: Equatable {
    case cursorEntered
    case cursorExited
    case clicked
    case beginShoveling
    case snowmanSpotted(UUID)
    case snowballHit(intensity: Float)
    case grabbed
    case released(startY: CGFloat, velocityY: CGFloat)
    /// Generic landing from a fall (kept for backwards compatibility): enters the dazed state.
    case landed
    /// Landing with impact metrics. Deep snow + high drop buries the penguin; a very high drop
    /// onto a bare surface triggers a short recovering reaction; otherwise normal landing.
    case landedWithImpact(dropHeight: CGFloat, snowHeight: Float)
    case finishedRelocating
    case startBuildingSnowman(surface: SnowSurfaceID, targetX: CGFloat)
    case advanceBuildingSnowman
    case startBellySliding(surface: SnowSurfaceID, direction: CGFloat, targetX: CGFloat)
    case startDivingInSnow(surface: SnowSurfaceID, targetX: CGFloat)
    case startDancing(duration: TimeInterval)
    case startShakingOffSnow
    case startNervous
    case startIdle
    case startWalking
    case startHappy
    case startAngry
}

public enum PenguinEffect: Equatable {
    case setEmotion(PenguinEmotion)
    case emitHearts
    case emitStars
    case emitNotes
    case emitPuff
    case shake
    case fall
    case showDizzy
    case hideDizzy
    case shovel(deltaTime: TimeInterval)
    case stopShoveling
}

/// Pure finite state machine for the penguin. Rendering and physics are interpreted by the scene.
public struct PenguinStateMachine {
    public private(set) var state: PenguinState = .idle
    public private(set) var emotion: PenguinEmotion = .neutral
    public private(set) var stateTime: TimeInterval = 0
    public private(set) var hovered = false
    public private(set) var clickCount: Int = 0

    public let idleDuration: TimeInterval
    public let pettingDuration: TimeInterval
    public let admiringDuration: TimeInterval
    public let angryDuration: TimeInterval
    public let dazedDuration: TimeInterval
    public let recoveringDuration: TimeInterval
    public let hardHitThreshold: Float
    public let hitDuration: TimeInterval
    public let buriedDuration: TimeInterval
    public let emergeDuration: TimeInterval
    public let diveDuration: TimeInterval
    public let nervousDuration: TimeInterval
    public let bellySlideDuration: TimeInterval
    public let shakingDuration: TimeInterval
    public let clickComboWindow: TimeInterval
    public let clicksToAnger: Int

    public static let deepSnowMinimumHeight: Float = 10
    public static let deepDropThreshold: CGFloat = 120
    public static let bareHardDropThreshold: CGFloat = 220

    public init(
        idleDuration: TimeInterval = 0.9,
        pettingDuration: TimeInterval = 1.5,
        admiringDuration: TimeInterval = 2.2,
        angryDuration: TimeInterval = 2.0,
        dazedDuration: TimeInterval = 2.0,
        recoveringDuration: TimeInterval = 1.2,
        hardHitThreshold: Float = 0.55,
        hitDuration: TimeInterval = 0.52,
        buriedDuration: TimeInterval = 1.4,
        emergeDuration: TimeInterval = 0.56,
        diveDuration: TimeInterval = 0.52,
        nervousDuration: TimeInterval = 1.7,
        bellySlideDuration: TimeInterval = 1.1,
        shakingDuration: TimeInterval = 1.1,
        clickComboWindow: TimeInterval = 0.75,
        clicksToAnger: Int = 3
    ) {
        self.idleDuration = idleDuration
        self.pettingDuration = pettingDuration
        self.admiringDuration = admiringDuration
        self.angryDuration = angryDuration
        self.dazedDuration = dazedDuration
        self.recoveringDuration = recoveringDuration
        self.hardHitThreshold = hardHitThreshold
        self.hitDuration = hitDuration
        self.buriedDuration = buriedDuration
        self.emergeDuration = emergeDuration
        self.diveDuration = diveDuration
        self.nervousDuration = nervousDuration
        self.bellySlideDuration = bellySlideDuration
        self.shakingDuration = shakingDuration
        self.clickComboWindow = clickComboWindow
        self.clicksToAnger = max(1, clicksToAnger)
    }

    /// 60 FPS is requested only during an actual interaction/reaction with the penguin.
    public var wantsHighFPS: Bool {
        switch state {
        case .attentive, .petting, .admiring, .hit, .angry, .grabbed, .falling, .buriedInSnow,
             .emergingFromSnow, .dazed, .recovering, .buildingSnowman, .bellySliding,
             .divingInSnow, .dancing, .shakingOffSnow, .nervous:
            return true
        default:
            return false
        }
    }

    public var canMove: Bool {
        switch state {
        case .idle, .patrolling:
            return true
        default:
            return false
        }
    }

    public var isBuried: Bool {
        switch state {
        case .buriedInSnow, .emergingFromSnow:
            return true
        default:
            return false
        }
    }

    public mutating func beginRelocating() -> [PenguinEffect] {
        switch state {
        case .falling, .dazed, .recovering, .grabbed, .buriedInSnow, .emergingFromSnow:
            return []
        default:
            state = .relocating
            stateTime = 0
            emotion = .grumpy
            return [.setEmotion(.grumpy)]
        }
    }

    public mutating func handle(_ event: PenguinEvent) -> [PenguinEffect] {
        switch event {
        case .cursorEntered:
            hovered = true
            switch state {
            case .idle, .patrolling:
                state = .attentive
                stateTime = 0
                emotion = .curious
                return [.setEmotion(.curious)]
            case .shoveling:
                state = .attentive
                stateTime = 0
                emotion = .curious
                return [.stopShoveling, .setEmotion(.curious)]
            default:
                return []
            }

        case .cursorExited:
            hovered = false
            if state == .attentive {
                state = .patrolling
                stateTime = 0
                emotion = .neutral
                return [.setEmotion(.neutral)]
            }
            return []

        case .clicked:
            switch state {
            case .falling, .grabbed, .buriedInSnow, .emergingFromSnow, .divingInSnow,
                 .dazed, .recovering, .relocating, .hit:
                return []
            default:
                if case .petting = state, stateTime <= clickComboWindow {
                    clickCount += 1
                } else {
                    clickCount = 1
                }
                if clickCount >= clicksToAnger {
                    clickCount = 0
                    state = .hit
                    stateTime = 0
                    emotion = .angry
                    return [.setEmotion(.angry), .emitPuff, .shake]
                }
                state = .petting
                stateTime = 0
                emotion = .happy
                return [.setEmotion(.happy), .emitHearts]
            }

        case .beginShoveling:
            guard state == .patrolling, !hovered else { return [] }
            state = .shoveling
            stateTime = 0
            emotion = .proud
            return [.setEmotion(.proud)]

        case .snowmanSpotted(let id):
            guard state == .patrolling, !hovered else { return [] }
            state = .admiring(snowmanID: id)
            stateTime = 0
            emotion = .happy
            return [.setEmotion(.happy), .emitHearts, .emitStars]

        case .snowballHit:
            switch state {
            case .falling, .dazed, .buriedInSnow, .emergingFromSnow, .divingInSnow, .grabbed, .hit:
                return []
            default:
                clickCount = 0
                state = .hit
                stateTime = 0
                emotion = .angry
                return [.setEmotion(.angry), .emitPuff, .shake]
            }

        case .grabbed:
            if case .grabbed = state { return [] }
            clickCount = 0
            state = .grabbed
            stateTime = 0
            emotion = .shocked
            return [.setEmotion(.shocked), .emitPuff]

        case .released(let startY, let velocityY):
            guard case .grabbed = state else { return [] }
            state = .falling(startY: startY, velocityY: velocityY)
            stateTime = 0
            emotion = .shocked
            return [.setEmotion(.shocked), .fall]

        case .landed:
            guard case .falling = state else { return [] }
            state = .dazed
            stateTime = 0
            emotion = .dizzy
            return [.setEmotion(.dizzy), .showDizzy, .emitStars]

        case .landedWithImpact(let dropHeight, let snowHeight):
            guard case .falling = state else { return [] }
            clickCount = 0
            if dropHeight > Self.deepDropThreshold, snowHeight >= Self.deepSnowMinimumHeight {
                state = .buriedInSnow
                stateTime = 0
                emotion = .shocked
                return [.setEmotion(.shocked), .emitPuff]
            } else if dropHeight > Self.bareHardDropThreshold {
                state = .recovering
                stateTime = 0
                emotion = .grumpy
                return [.setEmotion(.grumpy), .emitPuff]
            } else {
                return resumeAfterTimedAction()
            }

        case .finishedRelocating:
            guard state == .relocating else { return [] }
            let nextEmotion: PenguinEmotion = hovered ? .curious : .neutral
            state = hovered ? .attentive : .patrolling
            stateTime = 0
            emotion = nextEmotion
            return [.setEmotion(nextEmotion)]

        case .startBuildingSnowman(let surface, let targetX):
            guard allowsAutonomousStart else { return [] }
            clickCount = 0
            state = .buildingSnowman(surface: surface, targetX: targetX, stage: 0)
            stateTime = 0
            emotion = .proud
            return [.setEmotion(.proud)]

        case .advanceBuildingSnowman:
            guard case .buildingSnowman(let surface, let targetX, let stage) = state else { return [] }
            if stage < 2 {
                state = .buildingSnowman(surface: surface, targetX: targetX, stage: stage + 1)
                stateTime = 0
                return []
            }
            state = .petting
            stateTime = 0
            emotion = .happy
            return [.setEmotion(.happy), .emitHearts, .emitStars]

        case .startBellySliding(let surface, let direction, let targetX):
            guard allowsAutonomousStart else { return [] }
            clickCount = 0
            state = .bellySliding(surface: surface, direction: direction >= 0 ? 1 : -1, targetX: targetX)
            stateTime = 0
            emotion = .happy
            return [.setEmotion(.happy)]

        case .startDivingInSnow(let surface, let targetX):
            guard allowsAutonomousStart else { return [] }
            clickCount = 0
            state = .divingInSnow(surface: surface, targetX: targetX)
            stateTime = 0
            emotion = .curious
            return [.setEmotion(.curious)]

        case .startDancing(let duration):
            guard !disallowsAmbientStart else { return [] }
            clickCount = 0
            state = .dancing(duration: max(0.1, duration))
            stateTime = 0
            emotion = .happy
            return [.setEmotion(.happy), .emitNotes]

        case .startShakingOffSnow:
            guard !disallowsAmbientStart else { return [] }
            clickCount = 0
            state = .shakingOffSnow
            stateTime = 0
            emotion = .grumpy
            return [.setEmotion(.grumpy), .emitPuff]

        case .startNervous:
            switch state {
            case .idle, .patrolling, .shoveling, .attentive, .petting, .admiring, .angry,
                 .bellySliding, .dancing, .shakingOffSnow, .buildingSnowman:
                break
            default:
                return []
            }
            clickCount = 0
            state = .nervous
            stateTime = 0
            emotion = .shocked
            return [.setEmotion(.shocked)]

        case .startIdle:
            clickCount = 0
            state = .idle
            stateTime = 0
            emotion = .neutral
            return [.setEmotion(.neutral)]

        case .startWalking:
            clickCount = 0
            state = .patrolling
            stateTime = 0
            emotion = .neutral
            return [.setEmotion(.neutral)]

        case .startHappy:
            clickCount = 0
            state = .petting
            stateTime = 0
            emotion = .happy
            return [.setEmotion(.happy), .emitHearts, .emitStars]

        case .startAngry:
            clickCount = 0
            state = .angry
            stateTime = 0
            emotion = .angry
            return [.setEmotion(.angry), .emitPuff]
        }
    }

    private var allowsAutonomousStart: Bool {
        switch state {
        case .idle, .patrolling, .shoveling:
            return true
        default:
            return false
        }
    }

    private var disallowsAmbientStart: Bool {
        switch state {
        case .falling, .grabbed, .buriedInSnow, .emergingFromSnow, .divingInSnow,
             .dazed, .recovering, .relocating, .hit:
            return true
        default:
            return false
        }
    }

    public mutating func update(deltaTime: TimeInterval, canShovel: Bool) -> [PenguinEffect] {
        guard deltaTime > 0 else { return [] }
        stateTime += deltaTime

        switch state {
        case .idle:
            guard stateTime >= idleDuration else { return [] }
            return resumeAfterTimedAction()

        case .shoveling:
            if canShovel {
                return [.shovel(deltaTime: deltaTime)]
            }
            state = .patrolling
            stateTime = 0
            emotion = .neutral
            return [.stopShoveling, .setEmotion(.neutral)]

        case .petting:
            return stateTime >= pettingDuration ? resumeAfterTimedAction() : []

        case .admiring:
            return stateTime >= admiringDuration ? resumeAfterTimedAction() : []

        case .hit:
            guard stateTime >= hitDuration else { return [] }
            state = .angry
            stateTime = 0
            emotion = .angry
            return [.setEmotion(.angry)]

        case .angry:
            return stateTime >= angryDuration ? resumeAfterTimedAction() : []

        case .grabbed:
            return []

        case .falling:
            return []

        case .buriedInSnow:
            guard stateTime >= buriedDuration else { return [] }
            state = .emergingFromSnow
            stateTime = 0
            emotion = .grumpy
            return [.setEmotion(.grumpy), .emitPuff]

        case .emergingFromSnow:
            return stateTime >= emergeDuration ? resumeAfterTimedAction() : []

        case .divingInSnow:
            guard stateTime >= diveDuration else { return [] }
            state = .buriedInSnow
            stateTime = 0
            emotion = .shocked
            return [.setEmotion(.shocked), .emitPuff]

        case .bellySliding:
            return stateTime >= bellySlideDuration ? resumeAfterTimedAction() : []

        case .dancing(let duration):
            return stateTime >= duration ? resumeAfterTimedAction() : []

        case .shakingOffSnow:
            return stateTime >= shakingDuration ? resumeAfterTimedAction() : []

        case .nervous:
            return stateTime >= nervousDuration ? resumeAfterTimedAction() : []

        case .buildingSnowman:
            return []

        case .dazed:
            guard stateTime >= dazedDuration else { return [] }
            state = .recovering
            stateTime = 0
            emotion = .grumpy
            return [.hideDizzy, .setEmotion(.grumpy)]

        case .recovering:
            return stateTime >= recoveringDuration ? resumeAfterTimedAction() : []

        case .attentive, .patrolling, .relocating:
            return []
        }
    }

    private mutating func resumeAfterTimedAction() -> [PenguinEffect] {
        let nextEmotion: PenguinEmotion = hovered ? .curious : .neutral
        state = hovered ? .attentive : .patrolling
        stateTime = 0
        emotion = nextEmotion
        return [.setEmotion(nextEmotion)]
    }
}
