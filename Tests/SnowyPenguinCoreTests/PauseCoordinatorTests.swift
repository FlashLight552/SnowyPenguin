import XCTest
@testable import SnowyPenguinCore

final class PauseCoordinatorTests: XCTestCase {
    func testAnyActiveReasonPauses() {
        var coordinator = PauseCoordinator(reasons: [.accessibilityUnavailable])
        XCTAssertTrue(coordinator.isPaused)

        XCTAssertTrue(coordinator.set(.accessibilityUnavailable, active: false))
        XCTAssertFalse(coordinator.isPaused)

        XCTAssertTrue(coordinator.set(.screenLocked, active: true))
        XCTAssertTrue(coordinator.isPaused)
        // Adding more reasons while already paused does not change the aggregate paused state.
        XCTAssertFalse(coordinator.set(.thermalCritical, active: true))
        XCTAssertFalse(coordinator.set(.displayAsleep, active: true))
        XCTAssertEqual(coordinator.reasons, [.screenLocked, .thermalCritical, .displayAsleep])
    }

    func testResumeOnlyWhenEveryReasonCleared() {
        var coordinator = PauseCoordinator()
        coordinator.set(.fullscreen, active: true)
        coordinator.set(.screenLocked, active: true)
        XCTAssertTrue(coordinator.isPaused)

        XCTAssertFalse(coordinator.set(.fullscreen, active: false))
        XCTAssertTrue(coordinator.isPaused)
        XCTAssertEqual(coordinator.reasons, [.screenLocked])

        XCTAssertTrue(coordinator.set(.screenLocked, active: false))
        XCTAssertFalse(coordinator.isPaused)
        XCTAssertTrue(coordinator.reasons.isEmpty)
    }

    func testSettingSameStateIsIdempotent() {
        var coordinator = PauseCoordinator()
        XCTAssertFalse(coordinator.set(.screenLocked, active: false))
        XCTAssertTrue(coordinator.set(.screenLocked, active: true))
        XCTAssertFalse(coordinator.set(.screenLocked, active: true))
        XCTAssertEqual(coordinator.reasons, [.screenLocked])
    }

    func testSummaryListsReasons() {
        var coordinator = PauseCoordinator()
        XCTAssertEqual(coordinator.summary, "Активно")
        coordinator.set(.screenLocked, active: true)
        coordinator.set(.fullscreen, active: true)
        XCTAssertTrue(coordinator.summary.contains("Екран заблоковано"))
        XCTAssertTrue(coordinator.summary.contains("Повноекранний режим"))
        coordinator.clear()
        XCTAssertEqual(coordinator.summary, "Активно")
    }
}
