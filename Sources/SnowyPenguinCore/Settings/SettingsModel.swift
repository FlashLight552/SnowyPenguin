import CoreGraphics
import Foundation

public enum FocusSnowBehavior: String, CaseIterable, Equatable, Hashable, Codable {
    /// Snow falls behind the focused window and a cap grows on its top edge.
    case accumulate
    /// The hole stays, but the active window's cap melts and does not accumulate.
    case melt
    /// No cap on the active window at all; the penguin still patrols its top edge.
    case bare
}

public struct SnowSettings: Equatable, Codable {
    public var snowIntensity: Double
    public var capSpeed: Double
    public var focusBehavior: FocusSnowBehavior
    public var penguinSize: Double
    public var batterySaverEnabled: Bool

    public static let snowIntensityRange: ClosedRange<Double> = 0.0...1.0
    public static let capSpeedRange: ClosedRange<Double> = 0.0...2.0
    public static let penguinSizeRange: ClosedRange<Double> = 32.0...96.0

    public static let defaultSnowIntensity = 0.55
    public static let defaultCapSpeed = 0.5
    public static let defaultPenguinSize = 56.0

    public init(
        snowIntensity: Double = SnowSettings.defaultSnowIntensity,
        capSpeed: Double = SnowSettings.defaultCapSpeed,
        focusBehavior: FocusSnowBehavior = .accumulate,
        penguinSize: Double = SnowSettings.defaultPenguinSize,
        batterySaverEnabled: Bool = true
    ) {
        self.snowIntensity = snowIntensity
        self.capSpeed = capSpeed
        self.focusBehavior = focusBehavior
        self.penguinSize = penguinSize
        self.batterySaverEnabled = batterySaverEnabled
        clamp()
    }

    public mutating func clamp() {
        snowIntensity = min(max(snowIntensity, Self.snowIntensityRange.lowerBound), Self.snowIntensityRange.upperBound)
        capSpeed = min(max(capSpeed, Self.capSpeedRange.lowerBound), Self.capSpeedRange.upperBound)
        penguinSize = min(max(penguinSize, Self.penguinSizeRange.lowerBound), Self.penguinSizeRange.upperBound)
    }

    public func clamped() -> SnowSettings {
        var copy = self
        copy.clamp()
        return copy
    }

    /// Snow accumulation rate in points per second for a live surface.
    public var capAccumulationRate: Float {
        let intensityFactor = 0.25 + 0.75 * snowIntensity
        return Float(1.9 * capSpeed * intensityFactor)
    }

    public var capMeltRate: Float {
        Float(4.0 * (0.6 + capSpeed * 0.5))
    }

    public var capActive: Bool {
        snowIntensity > 0.001 && capSpeed > 0.001
    }
}
