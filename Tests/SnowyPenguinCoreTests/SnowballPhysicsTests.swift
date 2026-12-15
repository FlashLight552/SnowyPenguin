import CoreGraphics
import XCTest
@testable import SnowyPenguinCore

final class SnowballPhysicsTests: XCTestCase {
    func testProjectileStepIntegratesGravity() {
        var projectile = SnowballProjectile(position: CGPoint(x: 10, y: 100), velocity: CGVector(dx: 50, dy: 0), radius: 10)
        projectile.step(deltaTime: 0.1, gravity: 1000)
        XCTAssertEqual(projectile.velocity.dx, 50, accuracy: 0.001)
        XCTAssertEqual(projectile.velocity.dy, -100, accuracy: 0.001)
        XCTAssertEqual(projectile.position.x, 15, accuracy: 0.001)
        XCTAssertEqual(projectile.position.y, 90, accuracy: 0.001)
    }

    func testTrajectoryPreviewHasExpectedShape() {
        let points = SnowballProjectile.trajectory(
            from: CGPoint(x: 0, y: 0),
            velocity: CGVector(dx: 100, dy: 400),
            gravity: 1000,
            steps: 30,
            deltaTime: 1.0 / 60.0
        )
        XCTAssertEqual(points.count, 31)
        XCTAssertEqual(points.first, CGPoint(x: 0, y: 0))
        let maxY = points.map(\.y).max() ?? 0
        XCTAssertGreaterThan(maxY, 50)
        XCTAssertLessThan(points.last?.y ?? 0, maxY)
    }

    func testPointerVelocityEstimator() {
        let samples = [
            PointerSample(time: 1.00, point: CGPoint(x: 0, y: 0)),
            PointerSample(time: 1.05, point: CGPoint(x: 40, y: 20)),
            PointerSample(time: 1.10, point: CGPoint(x: 80, y: 40))
        ]
        let velocity = SnowballLaunch.velocity(from: samples)
        XCTAssertEqual(velocity.dx, 800, accuracy: 0.1)
        XCTAssertEqual(velocity.dy, 400, accuracy: 0.1)
    }

    func testSlowReleaseDropsStraightDown() {
        let samples = [
            PointerSample(time: 1.00, point: CGPoint(x: 0, y: 0)),
            PointerSample(time: 1.10, point: CGPoint(x: 5, y: 2))
        ]
        let velocity = SnowballLaunch.velocity(from: samples)
        XCTAssertEqual(velocity.dx, 0, accuracy: 0.001)
        XCTAssertEqual(velocity.dy, 0, accuracy: 0.001)
        let empty = SnowballLaunch.velocity(from: [])
        XCTAssertEqual(empty.dx, 0, accuracy: 0.001)
        XCTAssertEqual(empty.dy, 0, accuracy: 0.001)
        let single = SnowballLaunch.velocity(from: [PointerSample(time: 2, point: .zero)])
        XCTAssertEqual(single.dx, 0, accuracy: 0.001)
        XCTAssertEqual(single.dy, 0, accuracy: 0.001)
    }

    func testPointerVelocityIsClamped() {
        let samples = [
            PointerSample(time: 1.00, point: CGPoint(x: 0, y: 0)),
            PointerSample(time: 1.02, point: CGPoint(x: 5000, y: 0))
        ]
        let velocity = SnowballLaunch.velocity(from: samples)
        XCTAssertEqual(velocity.dx, SnowballLaunch.maximumSpeed, accuracy: 0.1)
    }

    func testTwoDimensionalCollisions() {
        XCTAssertTrue(Collision2D.circlesOverlap(CGPoint(x: 0, y: 0), 10, CGPoint(x: 15, y: 0), 6))
        XCTAssertFalse(Collision2D.circlesOverlap(CGPoint(x: 0, y: 0), 10, CGPoint(x: 17, y: 0), 6))
        let rect = CGRect(x: 10, y: 10, width: 20, height: 20)
        XCTAssertTrue(Collision2D.circle(CGPoint(x: 5, y: 20), radius: 6, intersects: rect))
        XCTAssertFalse(Collision2D.circle(CGPoint(x: 0, y: 0), radius: 5, intersects: rect))
    }
}
