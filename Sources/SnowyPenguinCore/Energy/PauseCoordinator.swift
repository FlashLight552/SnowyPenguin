import Foundation

public enum PauseReason: String, CaseIterable, Hashable {
    case accessibilityUnavailable
    case screenLocked
    case displayAsleep
    case sessionInactive
    case fullscreen
    case thermalCritical

    public var displayName: String {
        switch self {
        case .accessibilityUnavailable: return "Немає дозволу Accessibility"
        case .screenLocked: return "Екран заблоковано"
        case .displayAsleep: return "Дисплей спить"
        case .sessionInactive: return "Сесія неактивна"
        case .fullscreen: return "Повноекранний режим"
        case .thermalCritical: return "Критична температура"
        }
    }
}

/// Union of independent pause reasons: the overlays stay paused until every reason is cleared.
public struct PauseCoordinator: Equatable {
    public private(set) var reasons: Set<PauseReason>

    public init(reasons: Set<PauseReason> = []) {
        self.reasons = reasons
    }

    public var isPaused: Bool {
        !reasons.isEmpty
    }

    /// Returns true when the aggregate paused state changed.
    @discardableResult
    public mutating func set(_ reason: PauseReason, active: Bool) -> Bool {
        let wasPaused = isPaused
        if active {
            reasons.insert(reason)
        } else {
            reasons.remove(reason)
        }
        return wasPaused != isPaused
    }

    public mutating func clear() {
        reasons.removeAll()
    }

    public var summary: String {
        guard !reasons.isEmpty else { return "Активно" }
        let ordered = PauseReason.allCases.filter { reasons.contains($0) }.map(\.displayName)
        return "Пауза: " + ordered.joined(separator: ", ")
    }
}
