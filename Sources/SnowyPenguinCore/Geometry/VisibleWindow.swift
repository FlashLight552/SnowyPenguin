import CoreGraphics
import Foundation

/// A normal on-screen window reported by the window server, in AppKit global coordinates.
public struct VisibleWindowCandidate: Equatable {
    public let token: WindowToken
    /// AppKit global frame (bottom-left origin of the primary display).
    public let frame: CGRect
    public let alpha: CGFloat

    public init(token: WindowToken, frame: CGRect, alpha: CGFloat = 1) {
        self.token = token
        self.frame = frame
        self.alpha = alpha
    }
}

/// A background window together with the global x ranges of its uncovered top edge.
public struct VisibleWindowSnapshot: Equatable {
    public let token: WindowToken
    public let screenID: UInt32
    public let frame: CGRect
    /// Uncovered top-edge segments in global x coordinates, left to right.
    public let visibleSegments: [ClosedRange<CGFloat>]

    public init(
        token: WindowToken,
        screenID: UInt32,
        frame: CGRect,
        visibleSegments: [ClosedRange<CGFloat>]
    ) {
        self.token = token
        self.screenID = screenID
        self.frame = frame
        self.visibleSegments = visibleSegments
    }

    public var hasVisibleTopEdge: Bool {
        !visibleSegments.isEmpty
    }

    public var visibleWidth: CGFloat {
        visibleSegments.reduce(0) { $0 + max(0, $1.upperBound - $1.lowerBound) }
    }
}

/// Pure geometry for background-window snow surfaces. The window server returns windows ordered
/// front-to-back, so every earlier frame can occlude the top edge of a later window.
public enum VisibleWindowGeometry {
    public static let minimumWindowHeight: CGFloat = 60

    /// Visible (uncovered) horizontal pieces of a top edge.
    /// - Parameters:
    ///   - topY: top edge y coordinate.
    ///   - xRange: full horizontal extent of the edge.
    ///   - occluders: frames of windows that sit in front of this window.
    /// - Returns: remaining x segments, sorted left to right.
    public static func uncoveredSegments(
        topY: CGFloat,
        xRange: ClosedRange<CGFloat>,
        occluders: [CGRect]
    ) -> [ClosedRange<CGFloat>] {
        guard xRange.lowerBound < xRange.upperBound else { return [] }
        var blocked: [ClosedRange<CGFloat>] = []
        for rect in occluders {
            guard rect.width > 0.5, rect.height > 0.5 else { continue }
            // The front window covers the line y = topY only when the line lies within its vertical span.
            guard rect.minY < topY - 0.01, rect.maxY >= topY - 0.01 else { continue }
            let lower = max(xRange.lowerBound, rect.minX)
            let upper = min(xRange.upperBound, rect.maxX)
            if lower < upper - 0.01 {
                blocked.append(lower...upper)
            }
        }
        blocked.sort { $0.lowerBound < $1.lowerBound }

        var merged: [ClosedRange<CGFloat>] = []
        for interval in blocked {
            if let last = merged.last, interval.lowerBound <= last.upperBound + 0.01 {
                merged[merged.count - 1] = last.lowerBound...max(last.upperBound, interval.upperBound)
            } else {
                merged.append(interval)
            }
        }

        var result: [ClosedRange<CGFloat>] = []
        var cursor = xRange.lowerBound
        for interval in merged {
            if interval.lowerBound > cursor + 0.5 {
                result.append(cursor...min(interval.lowerBound, xRange.upperBound))
            }
            cursor = max(cursor, interval.upperBound)
            if cursor >= xRange.upperBound { break }
        }
        if cursor < xRange.upperBound - 0.5 {
            result.append(cursor...xRange.upperBound)
        }
        return result
    }

    /// Computes visible top-edge segments for every candidate intersecting a screen.
    public static func resolve(
        candidates: [VisibleWindowCandidate],
        screens: [ScreenDescriptor]
    ) -> [VisibleWindowSnapshot] {
        guard !candidates.isEmpty, !screens.isEmpty else { return [] }
        var result: [VisibleWindowSnapshot] = []
        var frontFrames: [CGRect] = []

        for candidate in candidates {
            let frame = candidate.frame
            guard candidate.alpha > 0.05,
                  frame.width > 1, frame.height > 1,
                  frame.minX.isFinite, frame.minY.isFinite else { continue }
            // Any valid front window occludes windows behind it, even if its own top edge is
            // skipped below (for example, hidden under the menu bar).
            defer { frontFrames.append(frame) }
            guard let screen = ScreenGeometry.screen(containing: frame, screens: screens) else { continue }
            let screenIntersection = frame.intersection(screen.frame)
            guard !screenIntersection.isNull, screenIntersection.width > 1 else { continue }

            // Top edge hidden under the menu bar is not visible as a snow ledge.
            let topY = frame.maxY
            guard topY <= screen.visibleFrame.maxY + 1.0 else { continue }
            let xLower = max(frame.minX, screen.frame.minX)
            let xUpper = min(frame.maxX, screen.frame.maxX)
            guard xUpper - xLower > 2 else { continue }

            let segments = uncoveredSegments(
                topY: topY,
                xRange: xLower...xUpper,
                occluders: frontFrames
            )
            guard !segments.isEmpty else { continue }
            result.append(VisibleWindowSnapshot(
                token: candidate.token,
                screenID: screen.id,
                frame: frame,
                visibleSegments: segments
            ))
        }
        return result
    }
}
