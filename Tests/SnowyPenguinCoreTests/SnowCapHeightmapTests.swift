import CoreGraphics
import XCTest
@testable import SnowyPenguinCore

final class SnowCapHeightmapTests: XCTestCase {
    func testInitCreatesZeroHeights() {
        let map = SnowCapHeightmap(width: 100, cellWidth: 10)
        XCTAssertEqual(map.sampleCount, 10)
        XCTAssertEqual(map.snowArea, 0)
        XCTAssertTrue(map.isEmpty)
        XCTAssertEqual(map.height(atX: 50), 0)
    }

    func testAccumulateRespectsCeilingAndDelta() {
        var map = SnowCapHeightmap(width: 40, cellWidth: 8, maxHeight: 30)
        map.accumulate(deltaTime: 2, rate: 10)
        XCTAssertEqual(map.peakHeight, 20, accuracy: 0.001)
        // The soft shoulder zones near x = 0 and x = width receive less snow than the interior.
        XCTAssertLessThan(map.snowArea, 20 * 8 * 5)
        XCTAssertGreaterThan(map.snowArea, 0)
        map.accumulate(deltaTime: 10, rate: 10)
        XCTAssertEqual(map.peakHeight, 30, accuracy: 0.001)
    }

    func testSnowSettlesSoftlyAtEdges() {
        var map = SnowCapHeightmap(width: 200, cellWidth: 8)
        map.accumulate(deltaTime: 10, rate: 2)

        XCTAssertEqual(map.peakHeight, 20, accuracy: 0.001)
        XCTAssertEqual(map.height(atX: 100), 20, accuracy: 0.001)
        // No cliffs at the window edges: snow is barely there and grows smoothly inward.
        XCTAssertLessThan(map.height(atX: 4), 4)
        XCTAssertLessThan(map.height(atX: 195), 4)
        XCTAssertLessThan(map.height(atX: 2), map.height(atX: 10))
        XCTAssertLessThan(map.height(atX: 10), map.height(atX: 26))
        XCTAssertEqual(map.height(atX: 36), 20, accuracy: 0.001)
        XCTAssertGreaterThan(map.height(atX: 190), 0)
    }

    func testResamplingWidenedWindowKeepsSoftEdges() {
        var map = SnowCapHeightmap(width: 100, cellWidth: 8)
        map.accumulate(deltaTime: 5, rate: 4)
        map.resample(toWidth: 300)
        XCTAssertEqual(map.width, 300)
        // New ends must not inherit tall snow from the middle of the old profile.
        XCTAssertLessThan(map.height(atX: 4), 4)
        XCTAssertLessThan(map.height(atX: 296), 4)
        XCTAssertGreaterThan(map.height(atX: 150), 15)
        XCTAssertGreaterThan(map.height(atX: 150), map.height(atX: 12))
        XCTAssertGreaterThan(map.height(atX: 150), map.height(atX: 288))
    }

    func testMeltAndClear() {
        var map = SnowCapHeightmap(width: 24, cellWidth: 8)
        map.accumulate(deltaTime: 1, rate: 20)
        map.melt(deltaTime: 0.5, rate: 10)
        XCTAssertEqual(map.peakHeight, 15, accuracy: 0.001)
        map.melt(deltaTime: 100, rate: 10)
        XCTAssertTrue(map.isEmpty)
        map.addBump(atX: 12, radius: 8, amount: 5)
        XCTAssertGreaterThan(map.peakHeight, 0)
        map.clearAll()
        XCTAssertTrue(map.isEmpty)
    }

    func testRemoveSnowReducesHeightAndReturnsArea() {
        var map = SnowCapHeightmap(width: 160, cellWidth: 8)
        map.accumulate(deltaTime: 1, rate: 30)
        let removed = map.removeSnow(atX: 80, radius: 16)
        XCTAssertGreaterThan(removed, 0)
        XCTAssertLessThan(map.height(atX: 80), 30)
        XCTAssertEqual(map.height(atX: 124), 30, accuracy: 0.01)
        XCTAssertLessThan(map.height(atX: 158), 5)
        XCTAssertEqual(map.removeSnow(atX: 500, radius: 16), 0)
    }

    func testRemoveSnowHonoursMaxArea() {
        var map = SnowCapHeightmap(width: 120, cellWidth: 8)
        map.accumulate(deltaTime: 1, rate: 40)
        let removed = map.removeSnow(atX: 60, radius: 20, maxArea: 12)
        XCTAssertEqual(removed, 12, accuracy: 0.01)
        XCTAssertGreaterThan(map.peakHeight, 0)
    }

    func testResamplePreservesWidthAndDensityShape() {
        var map = SnowCapHeightmap(width: 80, cellWidth: 8)
        map.addBump(atX: 40, radius: 30, amount: 20)
        let beforeArea = map.snowArea
        map.resample(toWidth: 160)
        XCTAssertEqual(map.width, 160)
        XCTAssertEqual(map.sampleCount, 20)
        XCTAssertGreaterThan(map.snowArea, beforeArea)
        XCTAssertEqual(map.height(atX: -1), 0)
        XCTAssertEqual(map.height(atX: 161), 0)
    }

    func testPathBoundsMatchCap() {
        var map = SnowCapHeightmap(width: 64, cellWidth: 8)
        map.accumulate(deltaTime: 1, rate: 12)
        let path = map.makePath(baseY: 5)
        let bounds = path.boundingBoxOfPath
        // The top profile peaks at the accumulated height and stays slightly inset from both
        // horizontal edges, never protruding past the surface or below the base line.
        XCTAssertEqual(bounds.maxY, 17, accuracy: 0.01)
        XCTAssertGreaterThan(bounds.minX, 0.5)
        XCTAssertLessThan(bounds.minX, 10)
        XCTAssertLessThan(bounds.maxX, 64)
        XCTAssertGreaterThan(bounds.maxX, 54)
        XCTAssertGreaterThanOrEqual(bounds.minX, 0)
        XCTAssertLessThanOrEqual(bounds.maxX, 64)
        XCTAssertEqual(bounds.minY, 5, accuracy: 0.01)
    }

    func testDefaultMaxHeightIsLowerThanLegacyFortyEight() {
        XCTAssertEqual(SnowCapHeightmap.defaultMaxHeight, 36, accuracy: 0.001)
        var map = SnowCapHeightmap(width: 80, cellWidth: 8)
        map.accumulate(deltaTime: 100, rate: 20)
        XCTAssertEqual(map.peakHeight, 36, accuracy: 0.001)
    }

    func testEmptyHeightmapPathHasNoDrapeOrArea() {
        let map = SnowCapHeightmap(width: 64, cellWidth: 8)
        let path = map.makePath(baseY: 5)
        let bounds = path.boundingBoxOfPath
        XCTAssertEqual(bounds.height, 0, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(bounds.minX, 0)
        XCTAssertLessThanOrEqual(bounds.maxX, 64)
    }

    func testAccumulateOnlyOnVisibleSegments() {
        var map = SnowCapHeightmap(width: 160, cellWidth: 8)
        map.accumulate(deltaTime: 2, rate: 10, segments: [0...40, 120...160])
        XCTAssertGreaterThan(map.height(atX: 20), 5)
        XCTAssertEqual(map.height(atX: 80), 0, accuracy: 0.001)
        XCTAssertGreaterThan(map.height(atX: 140), 5)
        XCTAssertLessThan(map.snowArea, 160 * 20)
    }

    func testTruncateRemovesSnowOutsideVisibleSegments() {
        var map = SnowCapHeightmap(width: 160, cellWidth: 8)
        map.accumulate(deltaTime: 2, rate: 10)
        let before = map.snowArea
        let removed = map.truncate(outside: [0...40])
        XCTAssertGreaterThan(removed, 0)
        XCTAssertLessThan(map.snowArea, before)
        XCTAssertEqual(map.height(atX: 100), 0, accuracy: 0.001)
        XCTAssertGreaterThan(map.height(atX: 20), 0)
        XCTAssertEqual(map.snowArea, before - removed, accuracy: 0.01)
    }

    func testShedReducesHeightsProportionallyToDistanceAndSpeed() {
        var map = SnowCapHeightmap(width: 200, cellWidth: 8)
        map.accumulate(deltaTime: 2, rate: 10)
        let beforePeak = map.peakHeight
        let beforeArea = map.snowArea
        let removed = map.shed(fraction: 0.25)
        XCTAssertEqual(map.peakHeight, beforePeak * 0.75, accuracy: 0.01)
        XCTAssertEqual(removed, beforeArea * 0.25, accuracy: 0.5)

        let afterFraction = map.peakHeight
        XCTAssertEqual(map.shed(windowDistance: 0, speed: 0), 0, accuracy: 0.0001)
        let dragged = map.shed(windowDistance: 80, speed: 900)
        XCTAssertGreaterThan(dragged, 0)
        XCTAssertLessThan(map.peakHeight, afterFraction)

        var fast = SnowCapHeightmap(width: 200, cellWidth: 8)
        fast.accumulate(deltaTime: 2, rate: 10)
        var slow = fast
        _ = fast.shed(windowDistance: 60, speed: 1500)
        _ = slow.shed(windowDistance: 60, speed: 100)
        XCTAssertLessThan(fast.peakHeight, slow.peakHeight)
    }

    func testNoDrapeDockPathStaysAboveBaseLine() {
        var map = SnowCapHeightmap(width: 200, cellWidth: 8)
        map.accumulate(deltaTime: 3, rate: 12)
        let path = map.makePath(baseY: 80, includeDrape: false)
        let bounds = path.boundingBoxOfPath
        XCTAssertGreaterThanOrEqual(bounds.minY, 80 - 0.001)
        XCTAssertGreaterThan(bounds.minX, 0)
        XCTAssertLessThan(bounds.maxX, 200)
        XCTAssertGreaterThan(bounds.maxX, 190)
        XCTAssertEqual(bounds.maxY, 80 + CGFloat(map.peakHeight), accuracy: 0.05)
    }

    func testCompressDipsCenterAndPushesRidgesToSides() {
        var map = SnowCapHeightmap(width: 240, cellWidth: 8, maxHeight: 48)
        map.accumulate(deltaTime: 2, rate: 10)
        let centerBefore = map.height(atX: 120)
        let ridgeX: CGFloat = 120 + 24
        let ridgeBefore = map.height(atX: ridgeX)
        XCTAssertGreaterThan(centerBefore, 15)
        XCTAssertGreaterThan(ridgeBefore, 15)

        map.compress(atX: 120, radius: 20, compression: 6, ridge: 3.5)
        XCTAssertLessThan(map.height(atX: 120), centerBefore - 3)
        XCTAssertGreaterThan(map.height(atX: ridgeX), ridgeBefore)
        XCTAssertGreaterThanOrEqual(map.height(atX: 120), 0)
    }
}
