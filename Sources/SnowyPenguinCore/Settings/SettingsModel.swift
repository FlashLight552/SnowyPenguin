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

/// Visual styles of falling snowflakes. The emitter draws a separate cell for every pattern,
/// so users can enable any single pattern, any subset, or all of them at once.
public enum SnowflakePattern: String, CaseIterable, Equatable, Hashable, Codable {
    /// Soft round glowing flake.
    case round
    /// Six-pointed rounded star.
    case star
    /// Detailed six-armed dendrite crystal.
    case crystal
    /// Hollow hexagonal plate with spokes.
    case hex
    /// Four-pointed elongated sparkle.
    case sparkle

    public static let all: Set<SnowflakePattern> = Set(SnowflakePattern.allCases)
}

public struct SnowSettings: Equatable, Codable {
    public var snowIntensity: Double
    public var capSpeed: Double
    public var focusBehavior: FocusSnowBehavior
    public var penguinSize: Double
    public var batterySaverEnabled: Bool
    /// Multiplier for snowflake size (0.5× … 2.0×).
    public var snowSize: Double
    /// Selected snowflake patterns. Never empty after `clamp()`; may contain all patterns.
    public var snowflakePatterns: Set<SnowflakePattern>
    /// Automatically check GitHub Releases and install a newer version when one is available.
    public var autoUpdateEnabled: Bool
    /// Maximum number of completed snowmen kept at the same time (oldest ones disappear first).
    public var snowmanLimit: Double
    /// Snowman lifetime in seconds; 0 means snowmen never melt on their own.
    public var snowmanLifetime: Double

    public static let snowIntensityRange: ClosedRange<Double> = 0.0...1.0
    public static let capSpeedRange: ClosedRange<Double> = 0.0...2.0
    public static let penguinSizeRange: ClosedRange<Double> = 32.0...96.0
    public static let snowSizeRange: ClosedRange<Double> = 0.5...2.0
    public static let snowmanLimitRange: ClosedRange<Double> = 1.0...30.0
    public static let snowmanLifetimeRange: ClosedRange<Double> = 0.0...300.0

    public static let defaultSnowIntensity = 0.55
    public static let defaultCapSpeed = 0.5
    public static let defaultPenguinSize = 56.0
    public static let defaultSnowSize = 1.0
    public static let defaultSnowmanLimit = 8.0
    public static let defaultSnowmanLifetime = 0.0

    private enum CodingKeys: String, CodingKey {
        case snowIntensity
        case capSpeed
        case focusBehavior
        case penguinSize
        case batterySaverEnabled
        case snowSize
        case snowflakePatterns
        case autoUpdateEnabled
        case snowmanLimit
        case snowmanLifetime
    }

    public init(
        snowIntensity: Double = SnowSettings.defaultSnowIntensity,
        capSpeed: Double = SnowSettings.defaultCapSpeed,
        focusBehavior: FocusSnowBehavior = .accumulate,
        penguinSize: Double = SnowSettings.defaultPenguinSize,
        batterySaverEnabled: Bool = true,
        snowSize: Double = SnowSettings.defaultSnowSize,
        snowflakePatterns: Set<SnowflakePattern> = SnowflakePattern.all,
        autoUpdateEnabled: Bool = true,
        snowmanLimit: Double = SnowSettings.defaultSnowmanLimit,
        snowmanLifetime: Double = SnowSettings.defaultSnowmanLifetime
    ) {
        self.snowIntensity = snowIntensity
        self.capSpeed = capSpeed
        self.focusBehavior = focusBehavior
        self.penguinSize = penguinSize
        self.batterySaverEnabled = batterySaverEnabled
        self.snowSize = snowSize
        self.snowflakePatterns = snowflakePatterns
        self.autoUpdateEnabled = autoUpdateEnabled
        self.snowmanLimit = snowmanLimit
        self.snowmanLifetime = snowmanLifetime
        clamp()
    }

    /// Tolerant decoding: settings saved by older versions (without the new keys) keep their old
    /// values and receive defaults for snow size and patterns.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.snowIntensity = try container.decodeIfPresent(Double.self, forKey: .snowIntensity) ?? Self.defaultSnowIntensity
        self.capSpeed = try container.decodeIfPresent(Double.self, forKey: .capSpeed) ?? Self.defaultCapSpeed
        self.focusBehavior = try container.decodeIfPresent(FocusSnowBehavior.self, forKey: .focusBehavior) ?? .accumulate
        self.penguinSize = try container.decodeIfPresent(Double.self, forKey: .penguinSize) ?? Self.defaultPenguinSize
        self.batterySaverEnabled = try container.decodeIfPresent(Bool.self, forKey: .batterySaverEnabled) ?? true
        self.snowSize = try container.decodeIfPresent(Double.self, forKey: .snowSize) ?? Self.defaultSnowSize
        self.snowflakePatterns = try container.decodeIfPresent(Set<SnowflakePattern>.self, forKey: .snowflakePatterns) ?? SnowflakePattern.all
        self.autoUpdateEnabled = try container.decodeIfPresent(Bool.self, forKey: .autoUpdateEnabled) ?? true
        self.snowmanLimit = try container.decodeIfPresent(Double.self, forKey: .snowmanLimit) ?? Self.defaultSnowmanLimit
        self.snowmanLifetime = try container.decodeIfPresent(Double.self, forKey: .snowmanLifetime) ?? Self.defaultSnowmanLifetime
        clamp()
    }

    public mutating func clamp() {
        snowIntensity = min(max(snowIntensity, Self.snowIntensityRange.lowerBound), Self.snowIntensityRange.upperBound)
        capSpeed = min(max(capSpeed, Self.capSpeedRange.lowerBound), Self.capSpeedRange.upperBound)
        penguinSize = min(max(penguinSize, Self.penguinSizeRange.lowerBound), Self.penguinSizeRange.upperBound)
        snowSize = min(max(snowSize, Self.snowSizeRange.lowerBound), Self.snowSizeRange.upperBound)
        snowmanLimit = min(max(snowmanLimit, Self.snowmanLimitRange.lowerBound), Self.snowmanLimitRange.upperBound).rounded()
        snowmanLifetime = min(max(snowmanLifetime, Self.snowmanLifetimeRange.lowerBound), Self.snowmanLifetimeRange.upperBound).rounded()
        if snowflakePatterns.isEmpty {
            snowflakePatterns = SnowflakePattern.all
        }
    }

    /// Integer limit used by the scene.
    public var snowmanLimitCount: Int {
        max(1, Int(snowmanLimit.rounded()))
    }

    /// Lifetime in seconds; 0 means unlimited.
    public var snowmanLifetimeSeconds: TimeInterval {
        snowmanLifetime >= 0.5 ? snowmanLifetime : 0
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
