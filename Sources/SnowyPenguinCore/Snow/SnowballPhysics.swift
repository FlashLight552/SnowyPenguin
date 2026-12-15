import CoreGraphics
import Foundation

public struct PointerSample: Equatable {
    public let time: TimeInterval
    public let point: CGPoint

    public init(time: TimeInterval, point: CGPoint) {
        self.time = time
        self.point = point
    }
}

public enum SnowballLaunch {
    public static let maximumSpeed: CGFloat = 1800
    public static let minimumThrowSpeed: CGFloat = 140
    public static let sampleWindow: TimeInterval = 0.12

    /// Estimates release velocity from recent pointer samples. A release slower than `minimumThrowSpeed`
    /// yields zero velocity, which makes the ball drop straight down.
    public static func velocity(from samples: [PointerSample]) -> CGVector {
        guard let last = samples.last else { return .zero }
        let cutoff = last.time - sampleWindow
        guard let first = samples.first(where: { $0.time >= cutoff }) ?? samples.first else { return .zero }
        let dt = last.time - first.time
        guard dt > 0.001 else { return .zero }
        var vx = (last.point.x - first.point.x) / CGFloat(dt)
        var vy = (last.point.y - first.point.y) / CGFloat(dt)

        let speed = hypot(vx, vy)
        guard speed >= minimumThrowSpeed else { return .zero }
        if speed > maximumSpeed {
            let scale = maximumSpeed / speed
            vx *= scale
            vy *= scale
        }
        return CGVector(dx: vx, dy: vy)
    }
}

public struct SnowballProjectile: Equatable {
    public var position: CGPoint
    public var velocity: CGVector
    public var radius: CGFloat

    public init(position: CGPoint, velocity: CGVector, radius: CGFloat) {
        self.position = position
        self.velocity = velocity
        self.radius = radius
    }

    public var speed: CGFloat {
        hypot(velocity.dx, velocity.dy)
    }

    /// Semi-implicit Euler step under gravity.
    public mutating func step(deltaTime: TimeInterval, gravity: CGFloat) {
        let dt = CGFloat(max(0, deltaTime))
        velocity.dy -= gravity * dt
        position.x += velocity.dx * dt
        position.y += velocity.dy * dt
    }

    public static func trajectory(
        from start: CGPoint,
        velocity: CGVector,
        gravity: CGFloat,
        steps: Int,
        deltaTime: TimeInterval = 1.0 / 60.0
    ) -> [CGPoint] {
        var projectile = SnowballProjectile(position: start, velocity: velocity, radius: 0)
        var points: [CGPoint] = [start]
        for _ in 0..<max(0, steps) {
            projectile.step(deltaTime: deltaTime, gravity: gravity)
            points.append(projectile.position)
        }
        return points
    }
}

public enum Collision2D {
    public static func circlesOverlap(_ a: CGPoint, _ radiusA: CGFloat, _ b: CGPoint, _ radiusB: CGFloat) -> Bool {
        let dx = a.x - b.x
        let dy = a.y - b.y
        let reach = radiusA + radiusB
        return dx * dx + dy * dy <= reach * reach
    }

    public static func circle(_ center: CGPoint, radius: CGFloat, intersects rect: CGRect) -> Bool {
        let nearestX = min(max(center.x, rect.minX), rect.maxX)
        let nearestY = min(max(center.y, rect.minY), rect.maxY)
        let dx = center.x - nearestX
        let dy = center.y - nearestY
        return dx * dx + dy * dy <= radius * radius
    }
}
