import Foundation

public enum PenguinState: Equatable {
    case idle
    case patrolling
    case shoveling
    case attentive
    case petting
    case admiring(snowmanID: UUID)
    case angry
    case falling
    case dazed
    case recovering
    case relocating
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
    case landed
    case finishedRelocating
}

public enum PenguinEffect: Equatable {
    case setEmotion(PenguinEmotion)
    case emitHearts
    case emitStars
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

    public let idleDuration: TimeInterval
    public let pettingDuration: TimeInterval
    public let admiringDuration: TimeInterval
    public let angryDuration: TimeInterval
    public let dazedDuration: TimeInterval
    public let recoveringDuration: TimeInterval
    public let hardHitThreshold: Float

    public init(
        idleDuration: TimeInterval = 0.9,
        pettingDuration: TimeInterval = 1.7,
        admiringDuration: TimeInterval = 2.2,
        angryDuration: TimeInterval = 1.8,
        dazedDuration: TimeInterval = 2.0,
        recoveringDuration: TimeInterval = 1.2,
        hardHitThreshold: Float = 0.55
    ) {
        self.idleDuration = idleDuration
        self.pettingDuration = pettingDuration
        self.admiringDuration = admiringDuration
        self.angryDuration = angryDuration
        self.dazedDuration = dazedDuration
        self.recoveringDuration = recoveringDuration
        self.hardHitThreshold = hardHitThreshold
    }

    /// 60 FPS is requested only during an actual interaction/reaction with the penguin.
    public var wantsHighFPS: Bool {
        switch state {
        case .attentive, .petting, .admiring, .angry, .falling, .dazed, .recovering:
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

    public mutating func beginRelocating() -> [PenguinEffect] {
        switch state {
        case .falling, .dazed, .recovering:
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
            case .falling, .dazed, .recovering, .relocating:
                return []
            default:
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

        case .snowballHit(let intensity):
            switch state {
            case .falling, .dazed:
                return []
            default:
                if intensity >= hardHitThreshold {
                    state = .falling
                    stateTime = 0
                    emotion = .shocked
                    return [.setEmotion(.shocked), .emitPuff, .fall]
                } else {
                    state = .angry
                    stateTime = 0
                    emotion = .angry
                    return [.setEmotion(.angry), .emitPuff, .shake]
                }
            }

        case .landed:
            guard state == .falling else { return [] }
            state = .dazed
            stateTime = 0
            emotion = .dizzy
            return [.setEmotion(.dizzy), .showDizzy, .emitStars]

        case .finishedRelocating:
            guard state == .relocating else { return [] }
            let nextEmotion: PenguinEmotion = hovered ? .curious : .neutral
            state = hovered ? .attentive : .patrolling
            stateTime = 0
            emotion = nextEmotion
            return [.setEmotion(nextEmotion)]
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

        case .angry:
            return stateTime >= angryDuration ? resumeAfterTimedAction() : []

        case .dazed:
            guard stateTime >= dazedDuration else { return [] }
            state = .recovering
            stateTime = 0
            emotion = .grumpy
            return [.hideDizzy, .setEmotion(.grumpy)]

        case .recovering:
            return stateTime >= recoveringDuration ? resumeAfterTimedAction() : []

        case .attentive, .patrolling, .falling, .relocating:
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
