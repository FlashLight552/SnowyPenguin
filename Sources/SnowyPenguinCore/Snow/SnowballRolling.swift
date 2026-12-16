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

    /// Smart caps for unfinished snowman stacks on a surface:
    /// a large base ball caps the next ball at the medium maximum (~26 pt);
    /// a large+medium stack caps the head at the small maximum (~16 pt).
    public static let mediumCapRadius: CGFloat = 26
    public static let smallCapRadius: CGFloat = 16

    /// Cross-section area still needed to reach the maximum radius.
    public static func remainingCapacityArea(from radius: CGFloat, cap: CGFloat? = nil) -> Float {
        let maxRadius = min(maximumRadius, max(minimumRadius, cap ?? maximumRadius))
        let clamped = min(maxRadius, max(minimumRadius, radius))
        return Float.pi * Float(maxRadius * maxRadius - clamped * clamped)
    }

    /// Converts collected snow area into a new ball radius, clamped to 8...36 pt.
    /// When `cap` is supplied (smart snowman cap), growth stops at that radius instead.
    public static func radius(afterCollectingArea area: Float, currentRadius: CGFloat, cap: CGFloat? = nil) -> CGFloat {
        let maxRadius = min(maximumRadius, max(minimumRadius, cap ?? maximumRadius))
        guard area > 0 else { return min(maxRadius, max(minimumRadius, currentRadius)) }
        let clamped = min(maxRadius, max(minimumRadius, currentRadius))
        let currentArea = Float.pi * Float(clamped * clamped)
        let newArea = currentArea + area
        let newRadius = sqrt(max(0, newArea) / Float.pi)
        return min(maxRadius, max(minimumRadius, CGFloat(newRadius)))
    }

    /// Smart cap imposed by one unfinished stack, if it expects another tier.
    public static func smartCapRadius(for stack: PlacedSnowStack) -> CGFloat? {
        guard !stack.isComplete, let expected = SnowmanBuilder.nextExpectedSize(for: stack.tiers) else {
            return nil
        }
        switch expected {
        case .medium: return mediumCapRadius
        case .small: return smallCapRadius
        case .large: return nil
        }
    }

    /// Smallest smart cap imposed by unfinished stacks on a surface.
    public static func smartCapRadius(for stacks: [PlacedSnowStack], on surface: SnowSurfaceID) -> CGFloat? {
        let caps = stacks
            .filter { $0.surface == surface && !$0.isComplete }
            .compactMap { smartCapRadius(for: $0) }
        return caps.min()
    }

    public static func areaToGrow(from startRadius: CGFloat, to endRadius: CGFloat) -> Float {
        let start = Float(startRadius)
        let end = Float(endRadius)
        return Float.pi * (end * end - start * start)
    }
}
