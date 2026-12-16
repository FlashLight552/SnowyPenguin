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

    func testSmartCapFromLargeBaseStopsNewBallAtMediumRadius() {
        let surface = SnowSurfaceID.dock(screenID: 1)
        let base = PlacedSnowStack(surface: surface, anchorX: 100, tiers: [SnowTier(radius: 32)])
        let cap = SnowballRolling.smartCapRadius(for: base)
        XCTAssertEqual(cap ?? 0, SnowballRolling.mediumCapRadius, accuracy: 0.001)
        XCTAssertEqual(cap ?? 0, 26, accuracy: 0.001)

        let grown = SnowballRolling.radius(afterCollectingArea: 100_000, currentRadius: 8, cap: cap)
        XCTAssertEqual(grown, 26, accuracy: 0.001)
        XCTAssertEqual(SnowballRolling.remainingCapacityArea(from: 26, cap: cap), 0, accuracy: 0.001)
        XCTAssertGreaterThan(SnowballRolling.remainingCapacityArea(from: 8, cap: cap), 0)
    }

    func testSmartCapFromLargeAndMediumStackStopsNewBallAtSmallRadius() {
        let surface = SnowSurfaceID.dock(screenID: 1)
        let stack = PlacedSnowStack(
            surface: surface,
            anchorX: 100,
            tiers: [SnowTier(radius: 32), SnowTier(radius: 22)]
        )
        let cap = SnowballRolling.smartCapRadius(for: stack)
        XCTAssertEqual(cap ?? 0, SnowballRolling.smallCapRadius, accuracy: 0.001)
        XCTAssertEqual(cap ?? 0, 16, accuracy: 0.001)
        let grown = SnowballRolling.radius(afterCollectingArea: 100_000, currentRadius: 8, cap: cap)
        XCTAssertEqual(grown, 16, accuracy: 0.001)
    }

    func testSmartCapIgnoresMediumBaseCompleteStacksAndOtherSurfaces() {
        let surface = SnowSurfaceID.dock(screenID: 1)
        let otherSurface = SnowSurfaceID.dock(screenID: 2)
        let mediumBase = PlacedSnowStack(surface: surface, anchorX: 10, tiers: [SnowTier(radius: 22)])
        XCTAssertNil(SnowballRolling.smartCapRadius(for: mediumBase))

        var complete = PlacedSnowStack(
            surface: surface,
            anchorX: 30,
            tiers: [SnowTier(radius: 32), SnowTier(radius: 22), SnowTier(radius: 14)]
        )
        complete.appearance = SnowmanAppearance(hat: .topHat, scarf: .red)
        XCTAssertNil(SnowballRolling.smartCapRadius(for: complete))

        let base = PlacedSnowStack(surface: surface, anchorX: 100, tiers: [SnowTier(radius: 30)])
        let twoTier = PlacedSnowStack(surface: surface, anchorX: 200, tiers: [SnowTier(radius: 34), SnowTier(radius: 20)])
        let other = PlacedSnowStack(surface: otherSurface, anchorX: 50, tiers: [SnowTier(radius: 32)])
        let combined = SnowballRolling.smartCapRadius(for: [base, twoTier, complete, other], on: surface)
        XCTAssertEqual(combined ?? 0, 16, accuracy: 0.001)
        XCTAssertNil(SnowballRolling.smartCapRadius(for: [other], on: surface))

        // Without any unfinished stack the ball grows to the regular maximum.
        let free = SnowballRolling.radius(afterCollectingArea: 100_000, currentRadius: 8, cap: nil)
        XCTAssertEqual(free, 36, accuracy: 0.001)
    }
}
