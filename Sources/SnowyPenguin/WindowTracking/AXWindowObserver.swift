import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import SnowyPenguinCore

/// A retained AX window together with the application element it belongs to.
struct WindowReference {
    let token: WindowToken
    let pid: pid_t
    let appElement: AXUIElement
    let windowElement: AXUIElement
}

struct ActiveWindowSnapshot: Equatable {
    let token: WindowToken
    /// AppKit global coordinates (bottom-left origin).
    let frame: CGRect
    let bundleIdentifier: String?

    init(token: WindowToken, frame: CGRect, bundleIdentifier: String? = nil) {
        self.token = token
        self.frame = frame
        self.bundleIdentifier = bundleIdentifier
    }
}

struct PinnedWindowSnapshot: Equatable {
    let token: WindowToken
    let frame: CGRect
}

private final class AXCallbackBox {
    let handler: (String, AXUIElement) -> Void

    init(handler: @escaping (String, AXUIElement) -> Void) {
        self.handler = handler
    }
}

private func axObserverCallback(
    _ observer: AXObserver,
    _ element: AXUIElement,
    _ notification: CFString,
    _ refcon: UnsafeMutableRawPointer?
) {
    guard let refcon else { return }
    let box = Unmanaged<AXCallbackBox>.fromOpaque(refcon).takeUnretainedValue()
    box.handler(notification as String, element)
}

/// Small wrapper around one AXObserver. Callbacks are delivered on the main run loop.
final class AXWindowObserver {
    let pid: pid_t
    private var observer: AXObserver?
    private let box: AXCallbackBox

    init?(pid: pid_t, handler: @escaping (String, AXUIElement) -> Void) {
        self.pid = pid
        self.box = AXCallbackBox(handler: handler)

        var created: AXObserver?
        let result = AXObserverCreate(pid, axObserverCallback, &created)
        guard result == .success, let created else { return nil }
        self.observer = created
        let source = AXObserverGetRunLoopSource(created)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    @discardableResult
    func add(element: AXUIElement, notification: String) -> Bool {
        guard let observer else { return false }
        let result = AXObserverAddNotification(observer, element, notification as CFString, nil)
        return result == .success
    }

    func remove(element: AXUIElement, notification: String) {
        guard let observer else { return }
        AXObserverRemoveNotification(observer, element, notification as CFString)
    }

    func invalidate() {
        guard let observer else { return }
        let source = AXObserverGetRunLoopSource(observer)
        CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        self.observer = nil
    }

    deinit {
        invalidate()
    }
}

enum AXGeometry {
    static var primaryScreenHeight: CGFloat {
        let screens = NSScreen.screens
        return screens.first(where: { $0.frame.origin == .zero })?.frame.height
            ?? screens.first?.frame.height
            ?? 0
    }

    static func copyAttribute(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard result == .success else { return nil }
        return value
    }

    static func axFrame(of window: AXUIElement) -> CGRect? {
        guard
            let positionValue = copyAttribute(window, kAXPositionAttribute),
            let sizeValue = copyAttribute(window, kAXSizeAttribute),
            CFGetTypeID(positionValue) == AXValueGetTypeID(),
            CFGetTypeID(sizeValue) == AXValueGetTypeID()
        else { return nil }

        var position = CGPoint.zero
        var size = CGSize.zero
        guard
            AXValueGetValue(positionValue as! AXValue, .cgPoint, &position),
            AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        else { return nil }

        return CGRect(origin: position, size: size)
    }

    static func appKitFrame(of window: AXUIElement) -> CGRect? {
        guard let ax = axFrame(of: window) else { return nil }
        return ScreenGeometry.appKitRect(fromAX: ax, primaryScreenHeight: primaryScreenHeight)
    }

    static func isMinimized(_ window: AXUIElement) -> Bool {
        guard let value = copyAttribute(window, kAXMinimizedAttribute) else { return false }
        guard CFGetTypeID(value) == CFBooleanGetTypeID() else { return false }
        return CFBooleanGetValue(value as! CFBoolean)
    }

    /// True only for normal document/app windows (`AXStandardWindow`), excluding tooltips,
    /// floating panels and system dialogs.
    static func isStandardWindow(_ window: AXUIElement) -> Bool {
        let subrole = (copyAttribute(window, kAXSubroleAttribute) as? String) ?? ""
        return subrole == (kAXStandardWindowSubrole as String)
    }

    /// Checks the window server's on-screen state for a window token. Synthetic fallback
    /// tokens (high bit set) cannot be looked up and are accepted here; AX minimized state
    /// still guards them.
    static func isWindowOnScreen(token: WindowToken) -> Bool {
        guard token.value < (UInt64(1) << 62) else { return true }
        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return false }
        for info in infoList {
            guard let number = (info[kCGWindowNumber as String] as? NSNumber)?.uint64Value,
                  number == token.value else { continue }
            guard let owner = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  owner == token.pid else { continue }
            let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1
            guard layer == 0 else { continue }
            let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            guard alpha > 0.01 else { continue }
            if let onScreen = (info[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue, !onScreen {
                continue
            }
            return true
        }
        return false
    }

    static func focusedWindow(of appElement: AXUIElement) -> AXUIElement? {
        if let value = copyAttribute(appElement, kAXFocusedWindowAttribute) {
            return value as! AXUIElement
        }
        if let value = copyAttribute(appElement, kAXMainWindowAttribute) {
            return value as! AXUIElement
        }
        return nil
    }

    static func configureTimeout(_ element: AXUIElement, seconds: Float = 0.2) {
        AXUIElementSetMessagingTimeout(element, seconds)
    }
}
