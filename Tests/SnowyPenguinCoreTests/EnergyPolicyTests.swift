import XCTest
@testable import SnowyPenguinCore

final class EnergyPolicyTests: XCTestCase {
    func testACNominalUsesNormalProfile() {
        let profile = EnergyPolicy.evaluate(EnergyInput(batterySaverEnabled: true, powerSource: .ac))
        XCTAssertEqual(profile.mode, .normal)
        XCTAssertEqual(profile.idleFPS, 24)
        XCTAssertEqual(profile.interactionFPS, 60)
        XCTAssertEqual(profile.snowBirthRateScale, 1.0)
        XCTAssertTrue(profile.includesFarSnowLayer)
    }

    func testBatteryWithSaverEnabledUsesEcoProfile() {
        let profile = EnergyPolicy.evaluate(EnergyInput(batterySaverEnabled: true, powerSource: .battery))
        XCTAssertEqual(profile.mode, .eco)
        XCTAssertEqual(profile.idleFPS, 12)
        XCTAssertEqual(profile.interactionFPS, 60)
        XCTAssertEqual(profile.snowBirthRateScale, 0.4)
        XCTAssertFalse(profile.includesFarSnowLayer)
        XCTAssertLessThan(profile.penguinSpeedScale, 1.0)
    }

    func testBatteryWithSaverDisabledStaysNormal() {
        let profile = EnergyPolicy.evaluate(EnergyInput(batterySaverEnabled: false, powerSource: .battery, lowPowerModeEnabled: false))
        XCTAssertEqual(profile.mode, .normal)
        XCTAssertEqual(profile.idleFPS, 24)
    }

    func testLowPowerModeTriggersEcoWhenSaverEnabled() {
        let on = EnergyPolicy.evaluate(EnergyInput(batterySaverEnabled: true, powerSource: .ac, lowPowerModeEnabled: true))
        XCTAssertEqual(on.mode, .eco)
        let off = EnergyPolicy.evaluate(EnergyInput(batterySaverEnabled: false, powerSource: .ac, lowPowerModeEnabled: true))
        XCTAssertEqual(off.mode, .normal)
    }

    func testLowRemainingTimeTriggersEcoWhenSaverEnabled() {
        let on = EnergyPolicy.evaluate(EnergyInput(batterySaverEnabled: true, powerSource: .ac, minutesRemaining: 20))
        XCTAssertEqual(on.mode, .eco)
        let off = EnergyPolicy.evaluate(EnergyInput(batterySaverEnabled: false, powerSource: .battery, minutesRemaining: 10))
        XCTAssertEqual(off.mode, .normal)
        let plenty = EnergyPolicy.evaluate(EnergyInput(batterySaverEnabled: true, powerSource: .ac, minutesRemaining: EnergyPolicy.lowBatteryMinutesThreshold + 30))
        XCTAssertEqual(plenty.mode, .normal)
    }

    func testSeriousThermalUsesEcoEvenWhenSaverDisabled() {
        let profile = EnergyPolicy.evaluate(EnergyInput(batterySaverEnabled: false, powerSource: .ac, thermal: .serious))
        XCTAssertEqual(profile.mode, .eco)
    }

    func testCriticalThermalPausesEverything() {
        let profile = EnergyPolicy.evaluate(EnergyInput(batterySaverEnabled: false, powerSource: .ac, thermal: .critical))
        XCTAssertEqual(profile.mode, .pausedThermal)
        XCTAssertEqual(profile.idleFPS, 0)
        XCTAssertEqual(profile.interactionFPS, 0)
        XCTAssertEqual(profile.snowBirthRateScale, 0)
        XCTAssertFalse(FrameRatePolicy.shouldRender(profile: profile))
    }

    func testNominalThermalWithSaverDisabledIsNormal() {
        let profile = EnergyPolicy.evaluate(EnergyInput(batterySaverEnabled: false, powerSource: .ac, thermal: .fair))
        XCTAssertEqual(profile.mode, .normal)
    }
}
