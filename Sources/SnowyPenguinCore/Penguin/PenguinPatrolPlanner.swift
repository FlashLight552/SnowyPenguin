import CoreGraphics
import Foundation

public struct SnowmanObstacle: Equatable {
    public let id: UUID
    public let x: CGFloat
    public let halfWidth: CGFloat

    public init(id: UUID, x: CGFloat, halfWidth: CGFloat) {
        self.id = id
        self.x = x
        self.halfWidth = halfWidth
    }
}

/// Builds free patrol spans while treating snowmen and placed stacks as obstacles.
public enum PenguinPatrolPlanner {
    public static func freeSegments(
        in range: ClosedRange<CGFloat>,
        obstacles: [SnowmanObstacle],
        clearance: CGFloat
    ) -> [ClosedRange<CGFloat>] {
        guard range.lowerBound <= range.upperBound else { return [] }
        let safeClearance = max(0, clearance)

        var blocked: [ClosedRange<CGFloat>] = []
        for obstacle in obstacles {
            let width = max(0, obstacle.halfWidth) + safeClearance
            let lower = max(range.lowerBound, obstacle.x - width)
            let upper = min(range.upperBound, obstacle.x + width)
            if lower <= upper { blocked.append(lower...upper) }
        }
        blocked.sort { $0.lowerBound < $1.lowerBound }

        var merged: [ClosedRange<CGFloat>] = []
        for interval in blocked {
            if let last = merged.last, interval.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound...max(last.upperBound, interval.upperBound)
            } else {
                merged.append(interval)
            }
        }

        var free: [ClosedRange<CGFloat>] = []
        var cursor = range.lowerBound
        for interval in merged {
            if interval.lowerBound > cursor + 0.5 {
                free.append(cursor...min(interval.lowerBound, range.upperBound))
            }
            cursor = max(cursor, interval.upperBound)
            if cursor >= range.upperBound { break }
        }
        if cursor < range.upperBound - 0.5 {
            free.append(cursor...range.upperBound)
        }
        if free.isEmpty, blocked.isEmpty, range.upperBound - range.lowerBound >= 0.5 {
            free.append(range)
        }
        return free
    }

    public static func nearestFreeX(to x: CGFloat, in segments: [ClosedRange<CGFloat>]) -> CGFloat? {
        guard !segments.isEmpty else { return nil }
        for segment in segments where segment.contains(x) {
            return x
        }
        var best: CGFloat?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for segment in segments {
            let candidate: CGFloat
            if x < segment.lowerBound {
                candidate = segment.lowerBound
            } else if x > segment.upperBound {
                candidate = segment.upperBound
            } else {
                candidate = x
            }
            let distance = abs(candidate - x)
            if distance < bestDistance {
                bestDistance = distance
                best = candidate
            }
        }
        return best
    }

    public static func nearestObstacleID(
        to x: CGFloat,
        obstacles: [SnowmanObstacle],
        within distance: CGFloat,
        facing: CGFloat? = nil,
        clearance: CGFloat = 0
    ) -> UUID? {
        var bestID: UUID?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for obstacle in obstacles {
            let gap = abs(obstacle.x - x)
            let reach = distance + max(0, obstacle.halfWidth) + max(0, clearance)
            guard gap <= reach else { continue }
            if let facing {
                if facing > 0, obstacle.x < x - 2 { continue }
                if facing < 0, obstacle.x > x + 2 { continue }
            }
            if gap < bestDistance {
                bestDistance = gap
                bestID = obstacle.id
            }
        }
        return bestID
    }
}
