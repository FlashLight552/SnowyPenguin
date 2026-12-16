import Foundation

/// Reasons that temporarily raise the interactive scene to the profile's interaction FPS.
public struct InteractionReasons: OptionSet, Hashable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let rollingSnowball = InteractionReasons(rawValue: 1 << 0)
    public static let snowballFlight = InteractionReasons(rawValue: 1 << 1)
    public static let snowmanAssembly = InteractionReasons(rawValue: 1 << 2)
    public static let snowmanInteraction = InteractionReasons(rawValue: 1 << 3)
    public static let snowmanDestruction = InteractionReasons(rawValue: 1 << 4)
    public static let penguinInteraction = InteractionReasons(rawValue: 1 << 5)
    /// A window carrying snow is moving/dragging; keep animation and cap redraws smooth.
    public static let windowMotion = InteractionReasons(rawValue: 1 << 6)
}

public enum FrameRatePolicy {
    /// Paused/thermal-critical scenes must not be rendered at all (returns 0).
    public static func framesPerSecond(profile: EnergyProfile, reasons: InteractionReasons) -> Int {
        guard profile.mode != .pausedThermal else { return 0 }
        return reasons.isEmpty ? profile.idleFPS : profile.interactionFPS
    }

    public static func shouldRender(profile: EnergyProfile) -> Bool {
        profile.mode != .pausedThermal
    }
}
