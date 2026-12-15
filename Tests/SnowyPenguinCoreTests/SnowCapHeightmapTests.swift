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
        XCTAssertEqual(map.snowArea, 20 * 8 * 5, accuracy: 0.01)
        map.accumulate(deltaTime: 10, rate: 10)
        XCTAssertEqual(map.peakHeight, 30, accuracy: 0.001)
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
        XCTAssertEqual(map.height(atX: 158), 30, accuracy: 0.01)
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
        XCTAssertEqual(bounds.minX, 0, accuracy: 0.01)
        XCTAssertEqual(bounds.maxX, 64, accuracy: 0.01)
        XCTAssertEqual(bounds.minY, 5, accuracy: 0.01)
        XCTAssertEqual(bounds.maxY, 17, accuracy: 0.01)
    }
}
