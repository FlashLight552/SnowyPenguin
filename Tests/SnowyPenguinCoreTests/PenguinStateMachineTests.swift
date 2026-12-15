import XCTest
@testable import SnowyPenguinCore

final class PenguinStateMachineTests: XCTestCase {
    private func makeFSM() -> PenguinStateMachine {
        PenguinStateMachine(
            idleDuration: 0.5,
            pettingDuration: 1.0,
            admiringDuration: 1.0,
            angryDuration: 0.8,
            dazedDuration: 1.2,
            recoveringDuration: 0.6
        )
    }

    func testIdleBecomesPatrollingAfterDelay() {
        var fsm = makeFSM()
        XCTAssertEqual(fsm.state, .idle)
        XCTAssertTrue(fsm.update(deltaTime: 0.2, canShovel: false).isEmpty)
        _ = fsm.update(deltaTime: 0.4, canShovel: false)
        XCTAssertEqual(fsm.state, .patrolling)
        XCTAssertFalse(fsm.wantsHighFPS)
    }

    func testHoverAttentiveAndExit() {
        var fsm = makeFSM()
        _ = fsm.update(deltaTime: 0.6, canShovel: false)
        XCTAssertEqual(fsm.state, .patrolling)

        let entered = fsm.handle(.cursorEntered)
        XCTAssertEqual(fsm.state, .attentive)
        XCTAssertTrue(fsm.wantsHighFPS)
        XCTAssertTrue(entered.contains(.setEmotion(.curious)))

        _ = fsm.update(deltaTime: 5.0, canShovel: false)
        XCTAssertEqual(fsm.state, .attentive)

        _ = fsm.handle(.cursorExited)
        XCTAssertEqual(fsm.state, .patrolling)
        XCTAssertFalse(fsm.wantsHighFPS)
    }

    func testClickPetsAndReturnsToPatrol() {
        var fsm = makeFSM()
        _ = fsm.update(deltaTime: 0.6, canShovel: false)
        let effects = fsm.handle(.clicked)
        XCTAssertEqual(fsm.state, .petting)
        XCTAssertTrue(effects.contains(.emitHearts))
        XCTAssertTrue(fsm.wantsHighFPS)

        _ = fsm.update(deltaTime: 0.6, canShovel: false)
        XCTAssertEqual(fsm.state, .petting)
        _ = fsm.update(deltaTime: 0.5, canShovel: false)
        XCTAssertEqual(fsm.state, .patrolling)
    }

    func testShovelingEmitsShovelEffectAndStopsWithoutSnow() {
        var fsm = makeFSM()
        _ = fsm.update(deltaTime: 0.6, canShovel: false)
        _ = fsm.handle(.beginShoveling)
        XCTAssertEqual(fsm.state, .shoveling)

        let effects = fsm.update(deltaTime: 0.25, canShovel: true)
        XCTAssertTrue(effects.contains(.shovel(deltaTime: 0.25)))
        XCTAssertFalse(fsm.wantsHighFPS)

        let stopped = fsm.update(deltaTime: 0.1, canShovel: false)
        XCTAssertEqual(fsm.state, .patrolling)
        XCTAssertTrue(stopped.contains(.stopShoveling))
    }

    func testSnowmanEncounterMakesPenguinAdmire() {
        var fsm = makeFSM()
        _ = fsm.update(deltaTime: 0.6, canShovel: false)
        let id = UUID()
        let effects = fsm.handle(.snowmanSpotted(id))
        XCTAssertEqual(fsm.state, .admiring(snowmanID: id))
        XCTAssertTrue(effects.contains(.emitHearts))
        XCTAssertTrue(effects.contains(.emitStars))
        XCTAssertTrue(fsm.wantsHighFPS)

        _ = fsm.update(deltaTime: 1.1, canShovel: false)
        XCTAssertEqual(fsm.state, .patrolling)
    }

    func testSnowmanEncounterIgnoredWhileHovered() {
        var fsm = makeFSM()
        _ = fsm.update(deltaTime: 0.6, canShovel: false)
        _ = fsm.handle(.cursorEntered)
        XCTAssertTrue(fsm.handle(.snowmanSpotted(UUID())).isEmpty)
        XCTAssertEqual(fsm.state, .attentive)
    }

    func testWeakHitMakesAngry() {
        var fsm = makeFSM()
        _ = fsm.update(deltaTime: 0.6, canShovel: false)
        let effects = fsm.handle(.snowballHit(intensity: 0.2))
        XCTAssertEqual(fsm.state, .angry)
        XCTAssertTrue(effects.contains(.shake))
        XCTAssertTrue(fsm.wantsHighFPS)

        _ = fsm.update(deltaTime: 0.9, canShovel: false)
        XCTAssertEqual(fsm.state, .patrolling)
    }

    func testHardHitFallsThenDazedRecoveringPatrol() {
        var fsm = makeFSM()
        _ = fsm.update(deltaTime: 0.6, canShovel: false)
        let hit = fsm.handle(.snowballHit(intensity: 0.9))
        XCTAssertEqual(fsm.state, .falling)
        XCTAssertTrue(hit.contains(.fall))

        // Clicking or landing twice is ignored until the fall completes.
        XCTAssertTrue(fsm.handle(.clicked).isEmpty)
        XCTAssertTrue(fsm.update(deltaTime: 2.0, canShovel: false).isEmpty)
        XCTAssertEqual(fsm.state, .falling)

        let landed = fsm.handle(.landed)
        XCTAssertEqual(fsm.state, .dazed)
        XCTAssertTrue(landed.contains(.showDizzy))
        XCTAssertTrue(fsm.wantsHighFPS)

        _ = fsm.update(deltaTime: 1.3, canShovel: false)
        XCTAssertEqual(fsm.state, .recovering)

        _ = fsm.update(deltaTime: 0.7, canShovel: false)
        XCTAssertEqual(fsm.state, .patrolling)
        XCTAssertFalse(fsm.wantsHighFPS)
    }

    func testRelocatingReturnsToAttentiveWhenHovered() {
        var fsm = makeFSM()
        _ = fsm.update(deltaTime: 0.6, canShovel: false)
        let started = fsm.beginRelocating()
        XCTAssertEqual(fsm.state, .relocating)
        XCTAssertTrue(started.contains(.setEmotion(.grumpy)))
        XCTAssertFalse(fsm.wantsHighFPS)

        _ = fsm.handle(.cursorEntered)
        XCTAssertTrue(fsm.hovered)
        XCTAssertEqual(fsm.state, .relocating)

        _ = fsm.handle(.finishedRelocating)
        XCTAssertEqual(fsm.state, .attentive)
        XCTAssertTrue(fsm.wantsHighFPS)
    }
}
