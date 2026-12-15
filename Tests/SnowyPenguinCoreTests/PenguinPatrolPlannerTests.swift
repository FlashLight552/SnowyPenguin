import CoreGraphics
import XCTest
@testable import SnowyPenguinCore

final class PenguinPatrolPlannerTests: XCTestCase {
    func testNoObstaclesReturnsWholeRange() {
        let segments = PenguinPatrolPlanner.freeSegments(in: 0...200, obstacles: [], clearance: 10)
        XCTAssertEqual(segments.count, 1)
        XCTAssertEqual(segments[0].lowerBound, 0)
        XCTAssertEqual(segments[0].upperBound, 200)
    }

    func testObstacleSplitsRangeWithClearance() {
        let obstacle = SnowmanObstacle(id: UUID(), x: 100, halfWidth: 20)
        let segments = PenguinPatrolPlanner.freeSegments(in: 0...200, obstacles: [obstacle], clearance: 10)
        XCTAssertEqual(segments.count, 2)
        XCTAssertEqual(segments[0].lowerBound, 0)
        XCTAssertEqual(segments[0].upperBound, 70, accuracy: 0.001)
        XCTAssertEqual(segments[1].lowerBound, 130, accuracy: 0.001)
        XCTAssertEqual(segments[1].upperBound, 200, accuracy: 0.001)
    }

    func testOverlappingObstaclesAreMerged() {
        let first = SnowmanObstacle(id: UUID(), x: 80, halfWidth: 15)
        let second = SnowmanObstacle(id: UUID(), x: 110, halfWidth: 15)
        let segments = PenguinPatrolPlanner.freeSegments(in: 0...200, obstacles: [first, second], clearance: 5)
        XCTAssertEqual(segments.count, 2)
        XCTAssertEqual(segments[0].upperBound, 60, accuracy: 0.001)
        XCTAssertEqual(segments[1].lowerBound, 130, accuracy: 0.001)
    }

    func testObstacleCoveringEverythingLeavesNoSegments() {
        let obstacle = SnowmanObstacle(id: UUID(), x: 100, halfWidth: 150)
        let segments = PenguinPatrolPlanner.freeSegments(in: 0...200, obstacles: [obstacle], clearance: 10)
        XCTAssertTrue(segments.isEmpty)
    }

    func testObstacleAtEdgeDoesNotProduceTinyGap() {
        let obstacle = SnowmanObstacle(id: UUID(), x: 10, halfWidth: 15)
        let segments = PenguinPatrolPlanner.freeSegments(in: 0...100, obstacles: [obstacle], clearance: 5)
        XCTAssertEqual(segments.count, 1)
        XCTAssertEqual(segments[0].lowerBound, 30, accuracy: 0.001)
    }

    func testNearestFreeX() {
        let segments: [ClosedRange<CGFloat>] = [0...30, 70...100]
        XCTAssertEqual(PenguinPatrolPlanner.nearestFreeX(to: 12, in: segments), 12)
        XCTAssertEqual(PenguinPatrolPlanner.nearestFreeX(to: 45, in: segments), 30)
        XCTAssertEqual(PenguinPatrolPlanner.nearestFreeX(to: 200, in: segments), 100)
        XCTAssertNil(PenguinPatrolPlanner.nearestFreeX(to: 50, in: []))
    }

    func testNearestObstacleRespectsFacingAndRange() {
        let id = UUID()
        let obstacles = [SnowmanObstacle(id: id, x: 130, halfWidth: 10)]
        XCTAssertEqual(PenguinPatrolPlanner.nearestObstacleID(to: 100, obstacles: obstacles, within: 25, facing: 1), id)
        XCTAssertNil(PenguinPatrolPlanner.nearestObstacleID(to: 100, obstacles: obstacles, within: 25, facing: -1))
        XCTAssertNil(PenguinPatrolPlanner.nearestObstacleID(to: 20, obstacles: obstacles, within: 25, facing: 1))
    }
}
