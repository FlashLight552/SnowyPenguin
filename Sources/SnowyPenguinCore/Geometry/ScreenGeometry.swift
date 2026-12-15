import CoreGraphics
import Foundation

/// A display in AppKit global coordinates (origin at the bottom-left of the primary display).
public struct ScreenDescriptor: Equatable, Hashable {
    public let id: UInt32
    public let frame: CGRect
    public let visibleFrame: CGRect
    public let backingScaleFactor: CGFloat

    public init(id: UInt32, frame: CGRect, visibleFrame: CGRect, backingScaleFactor: CGFloat = 1) {
        self.id = id
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.backingScaleFactor = backingScaleFactor
    }
}

/// Geometry of the persistent Dock window. All coordinates are AppKit global.
public struct DockGeometry: Equatable {
    public enum Edge: String, Equatable {
        case bottom
        case left
        case right
    }

    public let edge: Edge
    public let dockRect: CGRect
    /// Global y of the horizontal top ledge the penguin and snow caps sit on.
    public let ledgeY: CGFloat
    /// Global x range of the top ledge.
    public let xRange: ClosedRange<CGFloat>

    public init(edge: Edge, dockRect: CGRect, ledgeY: CGFloat, xRange: ClosedRange<CGFloat>) {
        self.edge = edge
        self.dockRect = dockRect
        self.ledgeY = ledgeY
        self.xRange = xRange
    }

    public init(edge: Edge, dockRect: CGRect) {
        self.edge = edge
        self.dockRect = dockRect
        self.ledgeY = dockRect.maxY
        self.xRange = dockRect.minX...dockRect.maxX
    }

    public var ledgeWidth: CGFloat {
        max(0, xRange.upperBound - xRange.lowerBound)
    }

    /// Inset from the rounded ends of the Dock plate. Snow caps, snowmen and the penguin stay
    /// inside `snowRange`, so snow never hangs over the rounded corners of the Dock bar.
    public var snowCornerInset: CGFloat {
        min(26, max(0, ledgeWidth * 0.16))
    }

    public var snowRange: ClosedRange<CGFloat> {
        let inset = snowCornerInset
        let lower = xRange.lowerBound + inset
        let upper = max(lower, xRange.upperBound - inset)
        return lower...upper
    }

    public var snowWidth: CGFloat {
        max(1, snowRange.upperBound - snowRange.lowerBound)
    }
}

public enum ScreenGeometry {
    /// Converts a rect in AX / CG global coordinates (top-left origin of the primary display)
    /// into AppKit global coordinates (bottom-left origin of the primary display).
    public static func appKitRect(fromAX rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.minX,
            y: primaryScreenHeight - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    /// Converts an AppKit global rect into screen-local coordinates (origin bottom-left of the screen).
    public static func localize(_ rect: CGRect, in screen: ScreenDescriptor) -> CGRect {
        rect.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
    }

    public static func localize(point: CGPoint, in screen: ScreenDescriptor) -> CGPoint {
        CGPoint(x: point.x - screen.frame.minX, y: point.y - screen.frame.minY)
    }

    /// Intersection of a global rect with a screen, expressed in that screen's local coordinates.
    public static func localIntersection(of rect: CGRect, with screen: ScreenDescriptor) -> CGRect? {
        let intersection = rect.intersection(screen.frame)
        guard !intersection.isNull, intersection.width > 0.5, intersection.height > 0.5 else { return nil }
        return localize(intersection, in: screen)
    }

    /// An active window is considered fullscreen when it covers a whole display (within tolerance).
    public static func isFullscreen(windowFrame: CGRect, screens: [ScreenDescriptor], tolerance: CGFloat = 4) -> Bool {
        guard !windowFrame.isNull, windowFrame.width > 0, windowFrame.height > 0 else { return false }
        return screens.contains { screen in
            abs(windowFrame.minX - screen.frame.minX) <= tolerance &&
            abs(windowFrame.minY - screen.frame.minY) <= tolerance &&
            abs(windowFrame.width - screen.frame.width) <= tolerance &&
            abs(windowFrame.height - screen.frame.height) <= tolerance
        }
    }

    /// The screen with the largest intersection with the given global rect.
    public static func screen(containing rect: CGRect, screens: [ScreenDescriptor]) -> ScreenDescriptor? {
        var best: ScreenDescriptor?
        var bestArea: CGFloat = 0
        for screen in screens {
            let intersection = rect.intersection(screen.frame)
            guard !intersection.isNull else { continue }
            let area = intersection.width * intersection.height
            if area > bestArea {
                bestArea = area
                best = screen
            }
        }
        if let best { return best }
        // Degenerate / off-screen window: fall back to the screen whose center is nearest.
        let center = CGPoint(x: rect.midX, y: rect.midY)
        return screens.min { lhs, rhs in
            let dl = hypot(lhs.frame.midX - center.x, lhs.frame.midY - center.y)
            let dr = hypot(rhs.frame.midX - center.x, rhs.frame.midY - center.y)
            return dl < dr
        }
    }

    public static func primaryScreen(in screens: [ScreenDescriptor]) -> ScreenDescriptor? {
        screens.first(where: { $0.frame.origin == .zero }) ?? screens.first
    }

    /// Fallback Dock geometry derived from `visibleFrame`, used when the real Dock window cannot be read.
    public static func fallbackDockGeometry(for screen: ScreenDescriptor) -> DockGeometry? {
        let frame = screen.frame
        let visible = screen.visibleFrame
        let bottomInset = visible.minY - frame.minY
        let leftInset = visible.minX - frame.minX
        let rightInset = frame.maxX - visible.maxX

        if bottomInset > 1 {
            let rect = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: bottomInset)
            return DockGeometry(edge: .bottom, dockRect: rect, ledgeY: rect.maxY, xRange: rect.minX...rect.maxX)
        }
        if leftInset > 1 {
            let rect = CGRect(x: frame.minX, y: frame.minY, width: leftInset, height: frame.height)
            return DockGeometry(edge: .left, dockRect: rect)
        }
        if rightInset > 1 {
            let rect = CGRect(x: frame.maxX - rightInset, y: frame.minY, width: rightInset, height: frame.height)
            return DockGeometry(edge: .right, dockRect: rect)
        }
        return nil
    }

    /// Whether `visibleFrame` reserves space for a persistent (non auto-hidden) Dock.
    public static func hasReservedDockSpace(_ screen: ScreenDescriptor) -> Bool {
        fallbackDockGeometry(for: screen) != nil
    }
}
