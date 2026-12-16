import CoreGraphics
import Foundation

/// Stable identity of a tracked window inside one app session.
public struct WindowToken: Hashable {
    public let pid: Int32
    public let value: UInt64

    public init(pid: Int32, value: UInt64) {
        self.pid = pid
        self.value = value
    }
}

/// A horizontal snowy surface: the top edge of a window or the top ledge of the Dock.
public enum SnowSurfaceID: Hashable {
    case window(WindowToken)
    case dock(screenID: UInt32)

    public var windowToken: WindowToken? {
        if case .window(let token) = self { return token }
        return nil
    }
}

/// All geometry in this struct is expressed in AppKit global coordinates.
public struct SurfaceLayout: Equatable {
    public let id: SnowSurfaceID
    public let screenID: UInt32
    public let baseX: CGFloat
    public let topY: CGFloat
    public let width: CGFloat
    /// Live surfaces accumulate snow, can be rolled on and are patrolled by the penguin.
    /// Frozen surfaces only exist while they carry snow structures and simply move with their host.
    public let isLive: Bool
    /// Background windows snow independently of the focused-window behavior and are only
    /// snowed on along their uncovered top-edge segments.
    public let isBackground: Bool
    /// Global x ranges of the top edge that are not covered by higher windows.
    /// `nil` means the whole edge is visible. Used for both snow caps and walkable ledges.
    public let visibleXSegments: [ClosedRange<CGFloat>]?
    /// Global x ranges where a snow cap may accumulate (Dock: only portions not underneath a
    /// window above the Dock). `nil` falls back to `visibleXSegments`/the full width.
    public let snowXSegments: [ClosedRange<CGFloat>]?

    public init(
        id: SnowSurfaceID,
        screenID: UInt32,
        baseX: CGFloat,
        topY: CGFloat,
        width: CGFloat,
        isLive: Bool,
        isBackground: Bool = false,
        visibleXSegments: [ClosedRange<CGFloat>]? = nil,
        snowXSegments: [ClosedRange<CGFloat>]? = nil
    ) {
        self.id = id
        self.screenID = screenID
        self.baseX = baseX
        self.topY = topY
        self.width = width
        self.isLive = isLive
        self.isBackground = isBackground
        self.visibleXSegments = visibleXSegments
        self.snowXSegments = snowXSegments
    }
}
