import CoreGraphics
import Foundation

public enum SnowmanHat: String, CaseIterable, Equatable {
    case topHat
    case beanie
    case bucket
    case earmuffs
}

public enum SnowmanScarf: String, CaseIterable, Equatable {
    case red
    case blue
    case green
    case mustard
}

public struct SnowmanAppearance: Equatable {
    public let hat: SnowmanHat
    public let scarf: SnowmanScarf
    public let tilt: CGFloat

    public init(hat: SnowmanHat, scarf: SnowmanScarf, tilt: CGFloat = 0) {
        self.hat = hat
        self.scarf = scarf
        self.tilt = tilt
    }
}

public struct SnowTier: Equatable {
    public let radius: CGFloat
    public let sizeClass: SnowballSizeClass

    public init(radius: CGFloat) {
        self.radius = radius
        self.sizeClass = SnowballSizeClass.classify(radius: radius)
    }
}

/// A placed snow stack. When tiers are [large, medium, small] and an appearance is assigned,
/// the stack is a completed snowman.
public struct PlacedSnowStack: Equatable, Identifiable {
    public let id: UUID
    public let surface: SnowSurfaceID
    public var anchorX: CGFloat
    public var tiers: [SnowTier]
    public var appearance: SnowmanAppearance?

    public init(id: UUID = UUID(), surface: SnowSurfaceID, anchorX: CGFloat, tiers: [SnowTier] = [], appearance: SnowmanAppearance? = nil) {
        self.id = id
        self.surface = surface
        self.anchorX = anchorX
        self.tiers = tiers
        self.appearance = appearance
    }

    public var isComplete: Bool {
        tiers.count == 3 && appearance != nil
    }

    public var radii: [CGFloat] {
        tiers.map(\.radius)
    }
}

public struct SnapResult: Equatable {
    public let stackID: UUID
    public let socketCenter: CGPoint
    public let tierIndex: Int
}

public enum SnowmanBuilder {
    /// Vertical overlap between neighbouring tiers so they visually fuse.
    public static let tierOverlap: CGFloat = 1.5
    /// How far the base ball sinks into the snow surface.
    public static let baseEmbed: CGFloat = 1.5
    public static let snapHorizontalTolerance: CGFloat = 42
    public static let snapVerticalBelowTolerance: CGFloat = 8
    public static let snapVerticalAboveTolerance: CGFloat = 78
    public static let maxTiers = 3

    /// Which size class can be magnetically attached to this stack next.
    public static func nextExpectedSize(for tiers: [SnowTier]) -> SnowballSizeClass? {
        guard let first = tiers.first, first.sizeClass == .large else { return nil }
        switch tiers.count {
        case 1: return .medium
        case 2: return .small
        default: return nil
        }
    }

    /// Centres of tiers relative to the stack base (x = 0, hard/snow surface at y = 0), bottom-up.
    public static func relativeTierCenters(radii: [CGFloat]) -> [CGPoint] {
        var centers: [CGPoint] = []
        var currentY: CGFloat = 0
        for (index, radius) in radii.enumerated() {
            if index == 0 {
                currentY = radius - baseEmbed
            } else {
                let previousRadius = radii[index - 1]
                let previousCenter = centers[index - 1].y
                currentY = previousCenter + previousRadius + radius - tierOverlap
            }
            centers.append(CGPoint(x: 0, y: currentY))
        }
        return centers
    }

    public static func stackHeight(radii: [CGFloat]) -> CGFloat {
        guard let last = relativeTierCenters(radii: radii).last else { return 0 }
        return last.y + (radii.last ?? 0)
    }

    /// Socket position (in scene coordinates) for the next tier.
    public static func socketPosition(for stack: PlacedSnowStack, anchorX: CGFloat, baseY: CGFloat) -> (center: CGPoint, sizeClass: SnowballSizeClass)? {
        guard let expected = nextExpectedSize(for: stack.tiers) else { return nil }
        let probeRadius = expected == .medium ? CGFloat(22) : CGFloat(13)
        let centers = relativeTierCenters(radii: stack.radii + [probeRadius])
        guard let last = centers.last else { return nil }
        return (CGPoint(x: anchorX, y: baseY + last.y), expected)
    }

    /// Magnetic snap test: the held ball must hover from above the stack, have the right size class
    /// and be horizontally close to the socket.
    public static func snapDecision(
        ballCenter: CGPoint,
        ballRadius: CGFloat,
        over stack: PlacedSnowStack,
        anchorX: CGFloat,
        baseY: CGFloat
    ) -> SnapResult? {
        guard !stack.isComplete, stack.tiers.count == 1 || stack.tiers.count == 2 else { return nil }
        guard let expected = nextExpectedSize(for: stack.tiers) else { return nil }
        guard SnowballSizeClass.classify(radius: ballRadius) == expected else { return nil }
        guard let socket = socketPosition(for: stack, anchorX: anchorX, baseY: baseY) else { return nil }

        let dx = abs(ballCenter.x - socket.center.x)
        let dy = ballCenter.y - socket.center.y
        guard dx <= snapHorizontalTolerance,
              dy >= -snapVerticalBelowTolerance,
              dy <= snapVerticalAboveTolerance else { return nil }

        return SnapResult(stackID: stack.id, socketCenter: socket.center, tierIndex: stack.tiers.count)
    }

    /// Smart rolling radius cap imposed by one unfinished stack, if it expects another tier.
    public static func rollingCapRadius(for stack: PlacedSnowStack) -> CGFloat? {
        SnowballRolling.smartCapRadius(for: stack)
    }

    /// Smallest smart rolling cap imposed by unfinished stacks on a surface.
    public static func rollingCapRadius(for stacks: [PlacedSnowStack], on surface: SnowSurfaceID) -> CGFloat? {
        SnowballRolling.smartCapRadius(for: stacks, on: surface)
    }

    /// Semi-transparent ghost preview position above an unfinished stack while a ball of the
    /// needed size class is being rolled. Returns nil when the stack is complete, expects nothing,
    /// or the rolled ball has the wrong size class.
    public static func ghostPreviewCenter(
        for stack: PlacedSnowStack,
        anchorX: CGFloat,
        baseY: CGFloat,
        rollingRadius: CGFloat
    ) -> CGPoint? {
        guard !stack.isComplete,
              let expected = nextExpectedSize(for: stack.tiers),
              SnowballSizeClass.classify(radius: rollingRadius) == expected else { return nil }
        let centers = relativeTierCenters(radii: stack.radii + [rollingRadius])
        guard let last = centers.last else { return nil }
        return CGPoint(x: anchorX, y: baseY + last.y)
    }

    /// Appends a tier. When the third (small) tier completes a large→medium→small stack,
    /// a random appearance is generated and the stack becomes a snowman.
    @discardableResult
    public static func appendTier<G: RandomNumberGenerator>(
        radius: CGFloat,
        to stack: inout PlacedSnowStack,
        using generator: inout G
    ) -> Bool {
        guard stack.tiers.count < maxTiers, !stack.isComplete else { return false }
        let tier = SnowTier(radius: radius)
        if stack.tiers.isEmpty {
            // Any ball can be placed as a base, but only a large base can ever complete a snowman.
            stack.tiers.append(tier)
            return true
        }
        guard let expected = nextExpectedSize(for: stack.tiers), tier.sizeClass == expected else { return false }
        stack.tiers.append(tier)
        if stack.tiers.count == maxTiers {
            stack.appearance = randomAppearance(using: &generator)
        }
        return true
    }

    public static func randomAppearance<G: RandomNumberGenerator>(using generator: inout G) -> SnowmanAppearance {
        let hats = SnowmanHat.allCases
        let scarves = SnowmanScarf.allCases
        let hat = hats[Int.random(in: 0..<hats.count, using: &generator)]
        let scarf = scarves[Int.random(in: 0..<scarves.count, using: &generator)]
        let tilt = CGFloat.random(in: -0.16...0.16, using: &generator)
        return SnowmanAppearance(hat: hat, scarf: scarf, tilt: tilt)
    }
}
