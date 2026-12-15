import CoreGraphics
import Foundation

public enum PowerSourceState: String, Equatable {
    case ac
    case battery
    case unknown
}

public enum ThermalLevel: Int, Equatable, Comparable {
    case nominal = 0
    case fair = 1
    case serious = 2
    case critical = 3

    public static func < (lhs: ThermalLevel, rhs: ThermalLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public struct EnergyInput: Equatable {
    public var batterySaverEnabled: Bool
    public var powerSource: PowerSourceState
    public var lowPowerModeEnabled: Bool
    public var thermal: ThermalLevel
    /// Minutes remaining on battery, when known. Nil for AC, charging or unknown estimates.
    public var minutesRemaining: Double?

    public init(
        batterySaverEnabled: Bool = true,
        powerSource: PowerSourceState = .ac,
        lowPowerModeEnabled: Bool = false,
        thermal: ThermalLevel = .nominal,
        minutesRemaining: Double? = nil
    ) {
        self.batterySaverEnabled = batterySaverEnabled
        self.powerSource = powerSource
        self.lowPowerModeEnabled = lowPowerModeEnabled
        self.thermal = thermal
        self.minutesRemaining = minutesRemaining
    }
}

public enum EnergyMode: String, Equatable {
    case normal
    case eco
    case pausedThermal
}

public struct EnergyProfile: Equatable {
    public let mode: EnergyMode
    public let idleFPS: Int
    public let interactionFPS: Int
    public let snowBirthRateScale: Double
    public let includesFarSnowLayer: Bool
    public let capRedrawHz: Double
    public let penguinSpeedScale: Double

    public init(
        mode: EnergyMode,
        idleFPS: Int,
        interactionFPS: Int,
        snowBirthRateScale: Double,
        includesFarSnowLayer: Bool,
        capRedrawHz: Double,
        penguinSpeedScale: Double
    ) {
        self.mode = mode
        self.idleFPS = idleFPS
        self.interactionFPS = interactionFPS
        self.snowBirthRateScale = snowBirthRateScale
        self.includesFarSnowLayer = includesFarSnowLayer
        self.capRedrawHz = capRedrawHz
        self.penguinSpeedScale = penguinSpeedScale
    }

    public static let normal = EnergyProfile(
        mode: .normal,
        idleFPS: 24,
        interactionFPS: 60,
        snowBirthRateScale: 1.0,
        includesFarSnowLayer: true,
        capRedrawHz: 12,
        penguinSpeedScale: 1.0
    )

    public static let eco = EnergyProfile(
        mode: .eco,
        idleFPS: 12,
        interactionFPS: 60,
        snowBirthRateScale: 0.4,
        includesFarSnowLayer: false,
        capRedrawHz: 6,
        penguinSpeedScale: 0.6
    )

    public static let thermalPaused = EnergyProfile(
        mode: .pausedThermal,
        idleFPS: 0,
        interactionFPS: 0,
        snowBirthRateScale: 0,
        includesFarSnowLayer: false,
        capRedrawHz: 0,
        penguinSpeedScale: 0
    )
}

public enum EnergyPolicy {
    /// On battery, an estimate at or below this value also enables the eco profile when the toggle is on.
    public static let lowBatteryMinutesThreshold: Double = 30

    public static func evaluate(_ input: EnergyInput) -> EnergyProfile {
        if input.thermal == .critical {
            return .thermalPaused
        }

        let thermalPressure = input.thermal == .serious
        let batteryPressure: Bool = {
            guard input.batterySaverEnabled else { return false }
            if input.powerSource == .battery { return true }
            if input.lowPowerModeEnabled { return true }
            if let minutes = input.minutesRemaining, minutes <= lowBatteryMinutesThreshold {
                return true
            }
            return false
        }()

        return (thermalPressure || batteryPressure) ? .eco : .normal
    }
}
