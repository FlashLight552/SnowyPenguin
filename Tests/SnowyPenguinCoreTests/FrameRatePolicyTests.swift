import XCTest
@testable import SnowyPenguinCore

final class FrameRatePolicyTests: XCTestCase {
    func testNormalProfileIdleAndInteractionFPS() {
        XCTAssertEqual(FrameRatePolicy.framesPerSecond(profile: .normal, reasons: []), 24)
        XCTAssertEqual(FrameRatePolicy.framesPerSecond(profile: .normal, reasons: [.rollingSnowball]), 60)
        XCTAssertEqual(FrameRatePolicy.framesPerSecond(profile: .normal, reasons: [.snowballFlight]), 60)
        XCTAssertEqual(FrameRatePolicy.framesPerSecond(profile: .normal, reasons: [.snowmanAssembly]), 60)
        XCTAssertEqual(FrameRatePolicy.framesPerSecond(profile: .normal, reasons: [.penguinInteraction]), 60)
        XCTAssertEqual(FrameRatePolicy.framesPerSecond(profile: .normal, reasons: [.rollingSnowball, .penguinInteraction]), 60)
        XCTAssertEqual(FrameRatePolicy.framesPerSecond(profile: .normal, reasons: [.windowMotion]), 60)
        XCTAssertTrue(FrameRatePolicy.shouldRender(profile: .normal))
    }

    func testEcoProfileLowersOnlyIdleFPS() {
        XCTAssertEqual(FrameRatePolicy.framesPerSecond(profile: .eco, reasons: []), 12)
        XCTAssertEqual(FrameRatePolicy.framesPerSecond(profile: .eco, reasons: [.snowmanDestruction]), 60)
        XCTAssertTrue(FrameRatePolicy.shouldRender(profile: .eco))
    }

    func testThermalPausedNeverRenders() {
        XCTAssertEqual(FrameRatePolicy.framesPerSecond(profile: .thermalPaused, reasons: []), 0)
        XCTAssertEqual(FrameRatePolicy.framesPerSecond(profile: .thermalPaused, reasons: [.rollingSnowball]), 0)
        XCTAssertFalse(FrameRatePolicy.shouldRender(profile: .thermalPaused))
    }

    func testReasonSetAlgebra() {
        var reasons: InteractionReasons = [.rollingSnowball, .snowmanInteraction]
        XCTAssertTrue(reasons.contains(.rollingSnowball))
        XCTAssertFalse(reasons.contains(.penguinInteraction))
        reasons.insert(.penguinInteraction)
        reasons.remove(.rollingSnowball)
        XCTAssertEqual(reasons, [.snowmanInteraction, .penguinInteraction])
        XCTAssertEqual(InteractionReasons().rawValue, 0)
    }
}
