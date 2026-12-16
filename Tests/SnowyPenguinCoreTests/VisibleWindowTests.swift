import CoreGraphics
import XCTest
@testable import SnowyPenguinCore

final class VisibleWindowTests: XCTestCase {
    private let screen = ScreenDescriptor(
        id: 1,
        frame: CGRect(x: 0, y: 0, width: 1000, height: 800),
        visibleFrame: CGRect(x: 0, y: 0, width: 1000, height: 775)
    )

    private func token(_ value: UInt64, pid: Int32 = 10) -> WindowToken {
        WindowToken(pid: pid, value: value)
    }

    func testUncoveredBackgroundTopEdgeIsFullyVisible() {
        let back = VisibleWindowCandidate(
            token: token(1),
            frame: CGRect(x: 100, y: 300, width: 500, height: 300) // topY = 600
        )
        let result = VisibleWindowGeometry.resolve(candidates: [back], screens: [screen])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].token, token(1))
        XCTAssertEqual(result[0].screenID, 1)
        XCTAssertTrue(result[0].hasVisibleTopEdge)
        XCTAssertEqual(result[0].visibleSegments.count, 1)
        XCTAssertEqual(result[0].visibleSegments[0].lowerBound, 100, accuracy: 0.001)
        XCTAssertEqual(result[0].visibleSegments[0].upperBound, 600, accuracy: 0.001)
    }

    func testFrontWindowSplitsBackgroundTopEdgeIntoVisibleSegments() {
        let front = VisibleWindowCandidate(
            token: token(2),
            frame: CGRect(x: 250, y: 400, width: 200, height: 300) // covers y=600, x 250...450
        )
        let back = VisibleWindowCandidate(
            token: token(1),
            frame: CGRect(x: 100, y: 300, width: 500, height: 300) // topY = 600
        )
        let result = VisibleWindowGeometry.resolve(candidates: [front, back], screens: [screen])
        guard let backResult = result.first(where: { $0.token == token(1) }) else {
            return XCTFail("Expected the background window to remain visible at the sides")
        }
        XCTAssertEqual(backResult.visibleSegments.count, 2)
        XCTAssertEqual(backResult.visibleSegments[0].lowerBound, 100, accuracy: 0.001)
        XCTAssertEqual(backResult.visibleSegments[0].upperBound, 250, accuracy: 0.001)
        XCTAssertEqual(backResult.visibleSegments[1].lowerBound, 450, accuracy: 0.001)
        XCTAssertEqual(backResult.visibleSegments[1].upperBound, 600, accuracy: 0.001)
        XCTAssertEqual(backResult.visibleWidth, 300, accuracy: 0.001)

        guard let frontResult = result.first(where: { $0.token == token(2) }) else {
            return XCTFail("Expected the front window to be visible")
        }
        XCTAssertEqual(frontResult.visibleSegments.count, 1)
        XCTAssertEqual(frontResult.visibleSegments[0].lowerBound, 250, accuracy: 0.001)
        XCTAssertEqual(frontResult.visibleSegments[0].upperBound, 450, accuracy: 0.001)
    }

    func testFullyCoveredTopEdgeIsNotReported() {
        let front = VisibleWindowCandidate(
            token: token(2),
            frame: CGRect(x: 50, y: 200, width: 700, height: 500) // covers whole back top edge
        )
        let back = VisibleWindowCandidate(
            token: token(1),
            frame: CGRect(x: 100, y: 300, width: 500, height: 300) // topY = 600
        )
        let result = VisibleWindowGeometry.resolve(candidates: [front, back], screens: [screen])
        XCTAssertFalse(result.contains(where: { $0.token == token(1) }))

        let segments = VisibleWindowGeometry.uncoveredSegments(
            topY: 600,
            xRange: 100...600,
            occluders: [front.frame]
        )
        XCTAssertTrue(segments.isEmpty)
    }

    func testWindowBelowTopEdgeDoesNotOccludeIt() {
        let lowerFront = VisibleWindowCandidate(
            token: token(2),
            frame: CGRect(x: 200, y: 100, width: 200, height: 200) // maxY = 300 < 600
        )
        let back = VisibleWindowCandidate(
            token: token(1),
            frame: CGRect(x: 100, y: 300, width: 500, height: 300) // topY = 600
        )
        let result = VisibleWindowGeometry.resolve(candidates: [lowerFront, back], screens: [screen])
        guard let backResult = result.first(where: { $0.token == token(1) }) else {
            return XCTFail("Expected background window")
        }
        XCTAssertEqual(backResult.visibleSegments.count, 1)
        XCTAssertEqual(backResult.visibleSegments[0].lowerBound, 100, accuracy: 0.001)
        XCTAssertEqual(backResult.visibleSegments[0].upperBound, 600, accuracy: 0.001)
    }

    func testTopEdgeUnderMenuBarAndOffscreenWindowsAreIgnored() {
        let underMenuBar = VisibleWindowCandidate(
            token: token(1),
            frame: CGRect(x: 100, y: 300, width: 500, height: 500) // topY = 800 > visibleFrame.maxY 775
        )
        let offscreen = VisibleWindowCandidate(
            token: token(2, pid: 11),
            frame: CGRect(x: 2000, y: 300, width: 500, height: 300)
        )
        let result = VisibleWindowGeometry.resolve(candidates: [underMenuBar, offscreen], screens: [screen])
        XCTAssertTrue(result.isEmpty)
    }

    func testTransparentWindowDoesNotOccludeOrAppear() {
        let transparent = VisibleWindowCandidate(
            token: token(2),
            frame: CGRect(x: 0, y: 0, width: 1000, height: 700),
            alpha: 0.01
        )
        let back = VisibleWindowCandidate(
            token: token(1),
            frame: CGRect(x: 100, y: 300, width: 500, height: 300)
        )
        let result = VisibleWindowGeometry.resolve(candidates: [transparent, back], screens: [screen])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].token, token(1))
        XCTAssertEqual(result[0].visibleSegments.count, 1)
        XCTAssertEqual(result[0].visibleSegments[0].lowerBound, 100, accuracy: 0.001)
        XCTAssertEqual(result[0].visibleSegments[0].upperBound, 600, accuracy: 0.001)
    }

    func testTopEdgeIsClippedHorizontallyToScreenBounds() {
        let spanning = VisibleWindowCandidate(
            token: token(1),
            frame: CGRect(x: -100, y: 300, width: 700, height: 300) // top edge visible x 0...600
        )
        let result = VisibleWindowGeometry.resolve(candidates: [spanning], screens: [screen])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].visibleSegments.count, 1)
        XCTAssertEqual(result[0].visibleSegments[0].lowerBound, 0, accuracy: 0.001)
        XCTAssertEqual(result[0].visibleSegments[0].upperBound, 600, accuracy: 0.001)
    }
}
