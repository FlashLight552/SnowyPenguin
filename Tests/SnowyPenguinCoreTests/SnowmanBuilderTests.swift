import CoreGraphics
import XCTest
@testable import SnowyPenguinCore

private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state
    }
}

final class SnowmanBuilderTests: XCTestCase {
    private let surface = SnowSurfaceID.dock(screenID: 1)

    func testExpectedNextSize() {
        XCTAssertNil(SnowmanBuilder.nextExpectedSize(for: []))
        XCTAssertEqual(SnowmanBuilder.nextExpectedSize(for: [SnowTier(radius: 32)]), .medium)
        XCTAssertEqual(SnowmanBuilder.nextExpectedSize(for: [SnowTier(radius: 32), SnowTier(radius: 22)]), .small)
        XCTAssertNil(SnowmanBuilder.nextExpectedSize(for: [SnowTier(radius: 22)]))
        XCTAssertNil(SnowmanBuilder.nextExpectedSize(for: [SnowTier(radius: 32), SnowTier(radius: 22), SnowTier(radius: 12)]))
    }

    func testAppendingLargeMediumSmallCompletesSnowmanWithAppearance() {
        var rng = SeededGenerator(state: 42)
        var stack = PlacedSnowStack(surface: surface, anchorX: 100)
        XCTAssertTrue(SnowmanBuilder.appendTier(radius: 32, to: &stack, using: &rng))
        XCTAssertFalse(stack.isComplete)
        XCTAssertNil(stack.appearance)

        XCTAssertTrue(SnowmanBuilder.appendTier(radius: 22, to: &stack, using: &rng))
        XCTAssertFalse(stack.isComplete)

        XCTAssertTrue(SnowmanBuilder.appendTier(radius: 12, to: &stack, using: &rng))
        XCTAssertTrue(stack.isComplete)
        XCTAssertNotNil(stack.appearance)
        XCTAssertEqual(stack.tiers.count, 3)
    }

    func testWrongSizeOrderIsRejected() {
        var rng = SeededGenerator(state: 7)
        var stack = PlacedSnowStack(surface: surface, anchorX: 0)
        XCTAssertTrue(SnowmanBuilder.appendTier(radius: 32, to: &stack, using: &rng))
        XCTAssertFalse(SnowmanBuilder.appendTier(radius: 12, to: &stack, using: &rng))
        XCTAssertEqual(stack.tiers.count, 1)

        var mediumBase = PlacedSnowStack(surface: surface, anchorX: 0)
        XCTAssertTrue(SnowmanBuilder.appendTier(radius: 22, to: &mediumBase, using: &rng))
        XCTAssertNil(SnowmanBuilder.nextExpectedSize(for: mediumBase.tiers))
        XCTAssertFalse(SnowmanBuilder.appendTier(radius: 12, to: &mediumBase, using: &rng))
    }

    func testAppearanceIsDeterministicForSameSeed() {
        var first = SeededGenerator(state: 99)
        var second = SeededGenerator(state: 99)
        XCTAssertEqual(
            SnowmanBuilder.randomAppearance(using: &first),
            SnowmanBuilder.randomAppearance(using: &second)
        )
    }

    func testTierCentersStackBottomUp() {
        let radii: [CGFloat] = [32, 22, 12]
        let centers = SnowmanBuilder.relativeTierCenters(radii: radii)
        XCTAssertEqual(centers.count, 3)
        XCTAssertEqual(centers[0].y, 32 - SnowmanBuilder.baseEmbed, accuracy: 0.001)
        XCTAssertGreaterThan(centers[1].y, centers[0].y)
        XCTAssertGreaterThan(centers[2].y, centers[1].y)
        XCTAssertEqual(centers[1].y - centers[0].y, 32 + 22 - SnowmanBuilder.tierOverlap, accuracy: 0.001)
        XCTAssertEqual(centers[2].y - centers[1].y, 22 + 12 - SnowmanBuilder.tierOverlap, accuracy: 0.001)
        XCTAssertEqual(SnowmanBuilder.stackHeight(radii: radii), centers[2].y + 12, accuracy: 0.001)
    }

    func testGhostPreviewOnlyShowsForNeededBallSize() {
        var rng = SeededGenerator(state: 11)
        var stack = PlacedSnowStack(surface: surface, anchorX: 100)
        XCTAssertNil(SnowmanBuilder.ghostPreviewCenter(for: stack, anchorX: 100, baseY: 300, rollingRadius: 22))
        XCTAssertTrue(SnowmanBuilder.appendTier(radius: 32, to: &stack, using: &rng))

        // Large base expects a medium ball; a medium rolling ball previews above the base.
        guard let mediumGhost = SnowmanBuilder.ghostPreviewCenter(
            for: stack,
            anchorX: 100,
            baseY: 300,
            rollingRadius: 22
        ) else {
            return XCTFail("Expected ghost preview for a required medium ball")
        }
        XCTAssertEqual(mediumGhost.x, 100, accuracy: 0.001)
        XCTAssertGreaterThan(mediumGhost.y, 300 + 32)
        XCTAssertNil(SnowmanBuilder.ghostPreviewCenter(for: stack, anchorX: 100, baseY: 300, rollingRadius: 12))
        XCTAssertNil(SnowmanBuilder.ghostPreviewCenter(for: stack, anchorX: 100, baseY: 300, rollingRadius: 30))

        // Two tiers expect a small head ball.
        XCTAssertTrue(SnowmanBuilder.appendTier(radius: 22, to: &stack, using: &rng))
        XCTAssertNotNil(SnowmanBuilder.ghostPreviewCenter(for: stack, anchorX: 100, baseY: 300, rollingRadius: 12))
        XCTAssertNil(SnowmanBuilder.ghostPreviewCenter(for: stack, anchorX: 100, baseY: 300, rollingRadius: 22))
        XCTAssertEqual(SnowmanBuilder.rollingCapRadius(for: stack) ?? 0, 16, accuracy: 0.001)
    }

    func testMagneticSnapRequiresCorrectSizeAndHoveringFromAbove() {
        var rng = SeededGenerator(state: 5)
        var stack = PlacedSnowStack(surface: surface, anchorX: 100)
        XCTAssertTrue(SnowmanBuilder.appendTier(radius: 32, to: &stack, using: &rng))

        guard let socket = SnowmanBuilder.socketPosition(for: stack, anchorX: 100, baseY: 300) else {
            return XCTFail("Expected a socket above a large base")
        }
        XCTAssertEqual(socket.sizeClass, .medium)

        // Medium ball hovering above the socket snaps.
        let medium = SnowmanBuilder.snapDecision(
            ballCenter: CGPoint(x: socket.center.x + 10, y: socket.center.y + 22),
            ballRadius: 22,
            over: stack,
            anchorX: 100,
            baseY: 300
        )
        XCTAssertNotNil(medium)
        XCTAssertEqual(medium?.stackID, stack.id)
        XCTAssertEqual(medium?.tierIndex, 1)

        // Small ball does not snap onto a large base.
        XCTAssertNil(SnowmanBuilder.snapDecision(
            ballCenter: CGPoint(x: socket.center.x, y: socket.center.y + 10),
            ballRadius: 12,
            over: stack,
            anchorX: 100,
            baseY: 300
        ))

        // Too far horizontally / below the socket does not snap.
        XCTAssertNil(SnowmanBuilder.snapDecision(
            ballCenter: CGPoint(x: socket.center.x + 120, y: socket.center.y + 10),
            ballRadius: 22,
            over: stack,
            anchorX: 100,
            baseY: 300
        ))
        XCTAssertNil(SnowmanBuilder.snapDecision(
            ballCenter: CGPoint(x: socket.center.x, y: socket.center.y - 40),
            ballRadius: 22,
            over: stack,
            anchorX: 100,
            baseY: 300
        ))

        // Add a medium tier; a small ball now snaps from above.
        XCTAssertTrue(SnowmanBuilder.appendTier(radius: 22, to: &stack, using: &rng))
        guard let topSocket = SnowmanBuilder.socketPosition(for: stack, anchorX: 100, baseY: 300) else {
            return XCTFail("Expected a socket above a large+medium stack")
        }
        XCTAssertNotNil(SnowmanBuilder.snapDecision(
            ballCenter: CGPoint(x: topSocket.center.x, y: topSocket.center.y + 20),
            ballRadius: 12,
            over: stack,
            anchorX: 100,
            baseY: 300
        ))
        XCTAssertNil(SnowmanBuilder.snapDecision(
            ballCenter: CGPoint(x: topSocket.center.x, y: topSocket.center.y + 20),
            ballRadius: 22,
            over: stack,
            anchorX: 100,
            baseY: 300
        ))
    }
}
