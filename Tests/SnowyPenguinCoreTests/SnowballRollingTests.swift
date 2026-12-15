import XCTest
@testable import SnowyPenguinCore

final class SnowballRollingTests: XCTestCase {
    func testSizeClassificationBoundaries() {
        XCTAssertEqual(SnowballSizeClass.classify(radius: 8), .small)
        XCTAssertEqual(SnowballSizeClass.classify(radius: 17.99), .small)
        XCTAssertEqual(SnowballSizeClass.classify(radius: 18), .medium)
        XCTAssertEqual(SnowballSizeClass.classify(radius: 27.99), .medium)
        XCTAssertEqual(SnowballSizeClass.classify(radius: 28), .large)
        XCTAssertEqual(SnowballSizeClass.classify(radius: 36), .large)
    }

    func testCollectingEnoughSnowReachesMaximumRadius() {
        let needed = SnowballRolling.areaToGrow(from: 8, to: 36)
        let grown = SnowballRolling.radius(afterCollectingArea: needed, currentRadius: 8)
        XCTAssertEqual(grown, 36, accuracy: 0.01)
    }

    func testRadiusIsClampedToRange() {
        XCTAssertEqual(SnowballRolling.radius(afterCollectingArea: 100000, currentRadius: 30), 36, accuracy: 0.001)
        XCTAssertEqual(SnowballRolling.radius(afterCollectingArea: 0, currentRadius: 4), 8, accuracy: 0.001)
        XCTAssertEqual(SnowballRolling.radius(afterCollectingArea: -10, currentRadius: 20), 20, accuracy: 0.001)
    }

    func testGrowthMatchesAreaFormula() {
        let start: CGFloat = 10
        let area: Float = 600
        let result = SnowballRolling.radius(afterCollectingArea: area, currentRadius: start)
        let expected = sqrt((Float.pi * Float(start * start) + area) / Float.pi)
        XCTAssertEqual(Float(result), expected, accuracy: 0.001)
    }

    func testRemainingCapacityShrinksAndEndsAtZero() {
        XCTAssertGreaterThan(SnowballRolling.remainingCapacityArea(from: 8), SnowballRolling.remainingCapacityArea(from: 30))
        XCTAssertEqual(SnowballRolling.remainingCapacityArea(from: 36), 0, accuracy: 0.001)
        XCTAssertEqual(SnowballRolling.remainingCapacityArea(from: 60), 0, accuracy: 0.001)
    }
}
