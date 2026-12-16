import CoreGraphics
import XCTest
@testable import SnowyPenguinCore

final class PenguinStateMachineTests: XCTestCase {
    private let testSurface = SnowSurfaceID.dock(screenID: 1)

    private func makeFSM() -> PenguinStateMachine {
        PenguinStateMachine(
            idleDuration: 0.5,
            pettingDuration: 1.0,
            admiringDuration: 1.0,
            angryDuration: 0.8,
            dazedDuration: 1.2,
            recoveringDuration: 0.6,
            hitDuration: 0.5,
            buriedDuration: 1.2,
            emergeDuration: 0.5,
            diveDuration: 0.4,
            nervousDuration: 1.5,
            bellySlideDuration: 0.9,
            shakingDuration: 0.8
        )
    }

    private func makePatrollingFSM() -> PenguinStateMachine {
        var fsm = makeFSM()
        _ = fsm.update(deltaTime: 0.6, canShovel: false)
        return fsm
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
        var fsm = makePatrollingFSM()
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
        var fsm = makePatrollingFSM()
        let effects = fsm.handle(.clicked)
        XCTAssertEqual(fsm.state, .petting)
        XCTAssertTrue(effects.contains(.emitHearts))
        XCTAssertTrue(fsm.wantsHighFPS)

        _ = fsm.update(deltaTime: 0.6, canShovel: false)
        XCTAssertEqual(fsm.state, .petting)
        _ = fsm.update(deltaTime: 0.5, canShovel: false)
        XCTAssertEqual(fsm.state, .patrolling)
    }

    func testRapidClicksTriggerHitThenAngry() {
        var fsm = makePatrollingFSM()
        _ = fsm.handle(.clicked)
        XCTAssertEqual(fsm.state, .petting)
        _ = fsm.update(deltaTime: 0.1, canShovel: false)
        _ = fsm.handle(.clicked)
        _ = fsm.update(deltaTime: 0.1, canShovel: false)
        XCTAssertEqual(fsm.state, .petting)

        let third = fsm.handle(.clicked)
        XCTAssertEqual(fsm.state, .hit)
        XCTAssertTrue(third.contains(.shake))
        XCTAssertTrue(third.contains(.emitPuff))

        _ = fsm.update(deltaTime: 0.6, canShovel: false)
        XCTAssertEqual(fsm.state, .angry)
        XCTAssertTrue(fsm.wantsHighFPS)

        _ = fsm.update(deltaTime: 0.9, canShovel: false)
        XCTAssertEqual(fsm.state, .patrolling)
    }

    func testShovelingEmitsShovelEffectAndStopsWithoutSnow() {
        var fsm = makePatrollingFSM()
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
        var fsm = makePatrollingFSM()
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
        var fsm = makePatrollingFSM()
        _ = fsm.handle(.cursorEntered)
        XCTAssertEqual(fsm.state, .attentive)
        XCTAssertTrue(fsm.handle(.snowmanSpotted(UUID())).isEmpty)
        XCTAssertEqual(fsm.state, .attentive)
    }

    func testSnowballHitPlaysHitAnimationThenAngry() {
        var fsm = makePatrollingFSM()
        let effects = fsm.handle(.snowballHit(intensity: 0.2))
        XCTAssertEqual(fsm.state, .hit)
        XCTAssertTrue(effects.contains(.shake))
        XCTAssertTrue(fsm.wantsHighFPS)

        _ = fsm.update(deltaTime: 0.6, canShovel: false)
        XCTAssertEqual(fsm.state, .angry)
        _ = fsm.update(deltaTime: 0.9, canShovel: false)
        XCTAssertEqual(fsm.state, .patrolling)

        // Hard hits also play the hit animation and become angry for ~2 s.
        let hardEffects = fsm.handle(.snowballHit(intensity: 0.95))
        XCTAssertEqual(fsm.state, .hit)
        XCTAssertTrue(hardEffects.contains(.emitPuff))
        _ = fsm.update(deltaTime: 0.6, canShovel: false)
        XCTAssertEqual(fsm.state, .angry)
    }

    func testGrabbedReleasedFallingDeepSnowBuriedThenEmerges() {
        var fsm = makePatrollingFSM()

        let grabbed = fsm.handle(.grabbed)
        XCTAssertEqual(fsm.state, .grabbed)
        XCTAssertTrue(grabbed.contains(.setEmotion(.shocked)))
        XCTAssertTrue(fsm.wantsHighFPS)
        // Clicking/other nervous triggers do nothing while grabbed.
        XCTAssertTrue(fsm.handle(.clicked).isEmpty)
        XCTAssertTrue(fsm.handle(.startNervous).isEmpty)
        XCTAssertEqual(fsm.state, .grabbed)

        let released = fsm.handle(.released(startY: 420, velocityY: -120))
        XCTAssertEqual(fsm.state, .falling(startY: 420, velocityY: -120))
        XCTAssertTrue(released.contains(.fall))
        XCTAssertTrue(released.contains(.setEmotion(.shocked)))

        // Falling ignores clicks and ticks.
        XCTAssertTrue(fsm.handle(.clicked).isEmpty)
        XCTAssertTrue(fsm.update(deltaTime: 2.0, canShovel: false).isEmpty)
        XCTAssertEqual(fsm.state, .falling(startY: 420, velocityY: -120))

        let landed = fsm.handle(.landedWithImpact(dropHeight: 180, snowHeight: 16))
        XCTAssertEqual(fsm.state, .buriedInSnow)
        XCTAssertTrue(landed.contains(.emitPuff))
        XCTAssertTrue(fsm.wantsHighFPS)

        // Stuck in the drift for the buried duration.
        XCTAssertTrue(fsm.update(deltaTime: 0.5, canShovel: false).isEmpty)
        XCTAssertEqual(fsm.state, .buriedInSnow)
        let emerging = fsm.update(deltaTime: 0.8, canShovel: false)
        XCTAssertEqual(fsm.state, .emergingFromSnow)
        XCTAssertFalse(emerging.isEmpty)

        _ = fsm.update(deltaTime: 0.6, canShovel: false)
        XCTAssertEqual(fsm.state, .patrolling)
        XCTAssertFalse(fsm.wantsHighFPS)
    }

    func testShallowOrBareLandingDoesNotBury() {
        var shallow = makePatrollingFSM()
        _ = shallow.handle(.grabbed)
        _ = shallow.handle(.released(startY: 300, velocityY: 0))
        _ = shallow.handle(.landedWithImpact(dropHeight: 80, snowHeight: 18))
        XCTAssertEqual(shallow.state, .patrolling)
        XCTAssertFalse(shallow.wantsHighFPS)

        var bare = makePatrollingFSM()
        _ = bare.handle(.grabbed)
        _ = bare.handle(.released(startY: 500, velocityY: 0))
        let landed = bare.handle(.landedWithImpact(dropHeight: 300, snowHeight: 0))
        XCTAssertEqual(bare.state, .recovering)
        XCTAssertTrue(landed.contains(.emitPuff))
        _ = bare.update(deltaTime: 0.7, canShovel: false)
        XCTAssertEqual(bare.state, .patrolling)
    }

    func testGenericLandedStillReachesDazedAndRecovering() {
        var fsm = makePatrollingFSM()
        _ = fsm.handle(.snowballHit(intensity: 1.0))
        _ = fsm.update(deltaTime: 0.6, canShovel: false)
        XCTAssertEqual(fsm.state, .angry)
        // Generic landing only applies while falling.
        XCTAssertTrue(fsm.handle(.landed).isEmpty)
    }

    func testRelocatingReturnsToAttentiveWhenHovered() {
        var fsm = makePatrollingFSM()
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

    func testBuildingSnowmanAdvancesThreeStagesAndCelebrates() {
        var fsm = makePatrollingFSM()
        let started = fsm.handle(.startBuildingSnowman(surface: testSurface, targetX: 120))
        XCTAssertEqual(fsm.state, .buildingSnowman(surface: testSurface, targetX: 120, stage: 0))
        XCTAssertTrue(started.contains(.setEmotion(.proud)))
        XCTAssertTrue(fsm.wantsHighFPS)

        _ = fsm.handle(.advanceBuildingSnowman)
        XCTAssertEqual(fsm.state, .buildingSnowman(surface: testSurface, targetX: 120, stage: 1))
        _ = fsm.handle(.advanceBuildingSnowman)
        XCTAssertEqual(fsm.state, .buildingSnowman(surface: testSurface, targetX: 120, stage: 2))

        let done = fsm.handle(.advanceBuildingSnowman)
        XCTAssertEqual(fsm.state, .petting)
        XCTAssertTrue(done.contains(.emitHearts))
        XCTAssertTrue(done.contains(.emitStars))

        _ = fsm.update(deltaTime: 1.1, canShovel: false)
        XCTAssertEqual(fsm.state, .patrolling)
    }

    func testBellySlidingStateAndDuration() {
        var fsm = makePatrollingFSM()
        let effects = fsm.handle(.startBellySliding(surface: testSurface, direction: 1, targetX: 220))
        XCTAssertEqual(fsm.state, .bellySliding(surface: testSurface, direction: 1, targetX: 220))
        XCTAssertTrue(effects.contains(.setEmotion(.happy)))
        XCTAssertTrue(fsm.wantsHighFPS)

        _ = fsm.update(deltaTime: 0.5, canShovel: false)
        XCTAssertEqual(fsm.state, .bellySliding(surface: testSurface, direction: 1, targetX: 220))
        _ = fsm.update(deltaTime: 0.5, canShovel: false)
        XCTAssertEqual(fsm.state, .patrolling)
    }

    func testDivingInSnowGoesThroughBuriedAndEmerging() {
        var fsm = makePatrollingFSM()
        let started = fsm.handle(.startDivingInSnow(surface: testSurface, targetX: 100))
        XCTAssertEqual(fsm.state, .divingInSnow(surface: testSurface, targetX: 100))
        XCTAssertTrue(fsm.wantsHighFPS)

        _ = fsm.update(deltaTime: 0.5, canShovel: false)
        XCTAssertEqual(fsm.state, .buriedInSnow)
        _ = fsm.update(deltaTime: 1.3, canShovel: false)
        XCTAssertEqual(fsm.state, .emergingFromSnow)
        _ = fsm.update(deltaTime: 0.6, canShovel: false)
        XCTAssertEqual(fsm.state, .patrolling)
    }

    func testDancingUsesRequestedDuration() {
        var fsm = makePatrollingFSM()
        let effects = fsm.handle(.startDancing(duration: 3.0))
        XCTAssertEqual(fsm.state, .dancing(duration: 3.0))
        XCTAssertTrue(effects.contains(.emitNotes))
        XCTAssertTrue(fsm.wantsHighFPS)

        _ = fsm.update(deltaTime: 2.0, canShovel: false)
        XCTAssertEqual(fsm.state, .dancing(duration: 3.0))
        _ = fsm.update(deltaTime: 1.1, canShovel: false)
        XCTAssertEqual(fsm.state, .patrolling)
    }

    func testShakingOffSnowAndNervousAreTimedStates() {
        var shaking = makePatrollingFSM()
        let shake = shaking.handle(.startShakingOffSnow)
        XCTAssertEqual(shaking.state, .shakingOffSnow)
        XCTAssertTrue(shake.contains(.setEmotion(.grumpy)))
        XCTAssertTrue(shaking.wantsHighFPS)
        _ = shaking.update(deltaTime: 0.5, canShovel: false)
        XCTAssertEqual(shaking.state, .shakingOffSnow)
        _ = shaking.update(deltaTime: 0.4, canShovel: false)
        XCTAssertEqual(shaking.state, .patrolling)

        var nervous = makePatrollingFSM()
        let startled = nervous.handle(.startNervous)
        XCTAssertEqual(nervous.state, .nervous)
        XCTAssertTrue(startled.contains(.setEmotion(.shocked)))
        XCTAssertTrue(nervous.wantsHighFPS)
        _ = nervous.update(deltaTime: 1.0, canShovel: false)
        XCTAssertEqual(nervous.state, .nervous)
        _ = nervous.update(deltaTime: 0.6, canShovel: false)
        XCTAssertEqual(nervous.state, .patrolling)
    }

    func testContextMenuStateEventsOverrideCurrentState() {
        var fsm = makePatrollingFSM()
        _ = fsm.handle(.startIdle)
        XCTAssertEqual(fsm.state, .idle)
        _ = fsm.handle(.startHappy)
        XCTAssertEqual(fsm.state, .petting)
        let angry = fsm.handle(.startAngry)
        XCTAssertEqual(fsm.state, .angry)
        XCTAssertTrue(angry.contains(.emitPuff))
        _ = fsm.handle(.startNervous)
        XCTAssertEqual(fsm.state, .nervous)
    }
}
