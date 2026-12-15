import CoreGraphics
import Foundation

/// Three snowball size classes. Only a large base, medium middle and small top form a snowman.
public enum SnowballSizeClass: String, CaseIterable, Equatable {
    case small
    case medium
    case large

    public static let smallRange: Range<CGFloat> = 8..<18
    public static let mediumRange: Range<CGFloat> = 18..<28
    public static let largeRange: ClosedRange<CGFloat> = 28...36

    public static func classify(radius: CGFloat) -> SnowballSizeClass {
        if radius < 18 { return .small }
        if radius < 28 { return .medium }
        return .large
    }
}

public enum SnowballRolling {
    public static let minimumRadius: CGFloat = 8
    public static let maximumRadius: CGFloat = 36
    /// Slight sink into the snow so a resting ball looks embedded.
    public static let contactSink: CGFloat = 1.5

    public static func footprintRadius(for radius: CGFloat) -> CGFloat {
        max(12, radius * 0.9)
    }

    /// Cross-section area still needed to reach the maximum radius.
    public static func remainingCapacityArea(from radius: CGFloat) -> Float {
        let clamped = min(maximumRadius, max(minimumRadius, radius))
        return Float.pi * Float(maximumRadius * maximumRadius - clamped * clamped)
    }

    /// Converts collected snow area into a new ball radius, clamped to 8...36 pt.
    public static func radius(afterCollectingArea area: Float, currentRadius: CGFloat) -> CGFloat {
        guard area > 0 else { return min(maximumRadius, max(minimumRadius, currentRadius)) }
        let clamped = min(maximumRadius, max(minimumRadius, currentRadius))
        let currentArea = Float.pi * Float(clamped * clamped)
        let newArea = currentArea + area
        let newRadius = sqrt(max(0, newArea) / Float.pi)
        return min(maximumRadius, max(minimumRadius, CGFloat(newRadius)))
    }

    public static func areaToGrow(from startRadius: CGFloat, to endRadius: CGFloat) -> Float {
        let start = Float(startRadius)
        let end = Float(endRadius)
        return Float.pi * (end * end - start * start)
    }
}
