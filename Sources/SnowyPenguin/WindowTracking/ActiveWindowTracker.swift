import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import QuartzCore
import SnowyPenguinCore

private final class ActiveDragGate {
    private var lastPassed: CFTimeInterval = 0
    // ~60 Hz while dragging so the snow cap and structures glide with the window.
    private let interval: CFTimeInterval = 1.0 / 60.0

    func shouldPass() -> Bool {
        let now = CACurrentMediaTime()
        guard now - lastPassed >= interval else { return false }
        lastPassed = now
        return true
    }

    func reset() {
        lastPassed = 0
    }
}

/// Tracks only the currently focused external window using NSWorkspace activation notifications
/// and AXObserver notifications. No timers or periodic window scans are used.
final class ActiveWindowTracker {
    var onChange: ((ActiveWindowSnapshot?) -> Void)?

    let pinnedRegistry = PinnedWindowRegistry()

    private var workspaceObservers: [NSObjectProtocol] = []
    private var dragGlobalMonitor: Any?
    private var dragLocalMonitor: Any?
    private let dragGate = ActiveDragGate()
    private var observer: AXWindowObserver?

    private var currentPID: pid_t?
    private var currentBundleIdentifier: String?
    private var currentAppElement: AXUIElement?
    private var activeRef: WindowReference?
    private var currentSnapshot: ActiveWindowSnapshot?
    private var isMinimized = false
    private var nextTokenValue: UInt64 = 1
    private var started = false

    private static let windowNotifications = [
        kAXMovedNotification,
        kAXWindowMovedNotification,
        kAXResizedNotification,
        kAXWindowResizedNotification,
        kAXWindowMiniaturizedNotification,
        kAXWindowDeminiaturizedNotification,
        kAXUIElementDestroyedNotification
    ]

    func start() {
        guard !started else { return }
        started = true

        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            else { return }
            self?.handleActivation(app)
        })

        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            else { return }
            self?.handleTermination(app.processIdentifier)
        })

        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.didHideApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            else { return }
            self?.handleHide(app.processIdentifier)
        })

        installDragMonitors()
        refreshFromFrontmost()
    }

    func stop() {
        guard started else { return }
        started = false
        removeDragMonitors()
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { center.removeObserver($0) }
        workspaceObservers.removeAll()
        teardownCurrent()
        pinnedRegistry.noteActiveWindow(nil)
        emit(nil)
    }

    // MARK: - Live drag updates (~30 Hz)

    private func installDragMonitors() {
        guard dragGlobalMonitor == nil, dragLocalMonitor == nil else { return }
        let gate = dragGate
        dragGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            let isUp = event.type == .leftMouseUp
            if isUp {
                gate.reset()
                DispatchQueue.main.async { self?.publishActiveFrameDuringDrag() }
            } else {
                guard gate.shouldPass() else { return }
                DispatchQueue.main.async { self?.publishActiveFrameDuringDrag() }
            }
        }
        dragLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            let isUp = event.type == .leftMouseUp
            if isUp {
                gate.reset()
                DispatchQueue.main.async { self?.publishActiveFrameDuringDrag() }
            } else if gate.shouldPass() {
                DispatchQueue.main.async { self?.publishActiveFrameDuringDrag() }
            }
            return event
        }
    }

    private func removeDragMonitors() {
        if let dragGlobalMonitor {
            NSEvent.removeMonitor(dragGlobalMonitor)
            self.dragGlobalMonitor = nil
        }
        if let dragLocalMonitor {
            NSEvent.removeMonitor(dragLocalMonitor)
            self.dragLocalMonitor = nil
        }
    }

    private func publishActiveFrameDuringDrag() {
        guard started, let ref = activeRef, observer != nil else { return }
        guard !AXGeometry.isMinimized(ref.windowElement) else { return }
        isMinimized = false
        // Prefer the window server's live frame (the token value is its CGWindowNumber); AX
        // geometry can lag a mouse drag and produce visible stepping.
        if let cgFrame = Self.cgFrame(forToken: ref.token) {
            emit(ActiveWindowSnapshot(token: ref.token, frame: cgFrame, bundleIdentifier: currentBundleIdentifier))
        } else {
            publishFrame(for: ref)
        }
    }

    private static func cgFrame(forToken token: WindowToken) -> CGRect? {
        // Synthetic fallback tokens use the high bit and have no CGWindowNumber.
        guard token.value < (UInt64(1) << 62) else { return nil }
        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return nil }
        let primaryHeight = ScreenProvider.primaryScreenHeight
        for info in infoList {
            guard let number = (info[kCGWindowNumber as String] as? NSNumber)?.uint64Value,
                  number == token.value else { continue }
            guard let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  ownerPID == token.pid else { continue }
            let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            guard layer == 0 else { continue }
            guard let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let x = (bounds["X"] as? NSNumber)?.doubleValue,
                  let y = (bounds["Y"] as? NSNumber)?.doubleValue,
                  let width = (bounds["Width"] as? NSNumber)?.doubleValue,
                  let height = (bounds["Height"] as? NSNumber)?.doubleValue else { continue }
            let cgRect = CGRect(x: x, y: y, width: width, height: height)
            return ScreenGeometry.appKitRect(fromAX: cgRect, primaryScreenHeight: primaryHeight)
        }
        return nil
    }

    /// Called after the Accessibility permission is granted or revoked.
    func refreshFromFrontmost() {
        guard started else { return }
        if let frontmost = NSWorkspace.shared.frontmostApplication {
            handleActivation(frontmost)
        } else {
            teardownCurrent()
            pinnedRegistry.noteActiveWindow(nil)
            emit(nil)
        }
    }

    func setPinnedTokens(_ tokens: Set<WindowToken>) {
        pinnedRegistry.setPinned(tokens)
    }

    // MARK: - Activation handling

    private func handleActivation(_ app: NSRunningApplication) {
        let pid = app.processIdentifier
        // Clicking our own menu bar item activates SnowyPenguin; keep tracking the last external window.
        guard pid != getpid() else { return }
        guard !app.isTerminated else {
            handleTermination(pid)
            return
        }

        if currentPID == pid, currentAppElement != nil, observer != nil {
            resolveFocusedWindow(forceNewToken: false)
            return
        }
        activate(app)
    }

    private func activate(_ app: NSRunningApplication) {
        teardownCurrent()

        let pid = app.processIdentifier
        let appElement = AXUIElementCreateApplication(pid)
        AXGeometry.configureTimeout(appElement, seconds: 0.2)

        currentPID = pid
        currentBundleIdentifier = app.bundleIdentifier
        currentAppElement = appElement

        guard let observer = AXWindowObserver(pid: pid, handler: { [weak self] notification, element in
            self?.handleAX(notification: notification, element: element)
        }) else {
            pinnedRegistry.noteActiveWindow(nil)
            emit(nil)
            return
        }
        self.observer = observer
        observer.add(element: appElement, notification: kAXFocusedWindowChangedNotification)
        resolveFocusedWindow(forceNewToken: true)
    }

    private func handleTermination(_ pid: pid_t) {
        // A terminated app may own inactive windows with pinned snow structures.
        pinnedRegistry.removeAll(forPID: pid)
        guard currentPID == pid else { return }
        teardownCurrent()
        pinnedRegistry.noteActiveWindow(nil)
        emit(nil)
    }

    private func handleHide(_ pid: pid_t) {
        // Hidden applications have no visible focused window and pinned overlays would float
        // over nothing, so snow structures on any of that app's windows are removed.
        pinnedRegistry.removeAll(forPID: pid)
        guard currentPID == pid else { return }
        activeRef = nil
        isMinimized = false
        pinnedRegistry.noteActiveWindow(nil)
        emit(nil)
    }

    private func teardownCurrent() {
        if let ref = activeRef, let observer {
            for notification in Self.windowNotifications {
                observer.remove(element: ref.windowElement, notification: notification)
            }
        }
        observer?.invalidate()
        observer = nil
        activeRef = nil
        currentAppElement = nil
        currentPID = nil
        currentBundleIdentifier = nil
        isMinimized = false
    }

    // MARK: - Focused window resolution

    private func resolveFocusedWindow(forceNewToken: Bool) {
        guard let appElement = currentAppElement, let pid = currentPID, let observer else {
            pinnedRegistry.noteActiveWindow(nil)
            emit(nil)
            return
        }

        guard let window = AXGeometry.focusedWindow(of: appElement) else {
            activeRef = nil
            isMinimized = false
            pinnedRegistry.noteActiveWindow(nil)
            emit(nil)
            return
        }
        AXGeometry.configureTimeout(window, seconds: 0.2)

        // Finder's desktop has no normal window: treat it as "no focused window" so snow keeps
        // falling across the whole screen (empty active mask) and fullscreen pause is not armed.
        if currentBundleIdentifier == "com.apple.finder",
           (!Self.finderHasNormalFocusedWindow(appElement: appElement, focusedWindow: window) ||
            !Self.finderHasNormalWindows()) {
            activeRef = nil
            isMinimized = false
            pinnedRegistry.noteActiveWindow(nil)
            emit(nil)
            return
        }

        if !forceNewToken, let existing = activeRef, CFEqual(existing.windowElement, window) {
            isMinimized = AXGeometry.isMinimized(window)
            if isMinimized {
                pinnedRegistry.windowDidDisappear(existing.token)
                pinnedRegistry.noteActiveWindow(nil)
                emit(nil)
            } else {
                pinnedRegistry.noteActiveWindow(existing)
                publishFrame(for: existing)
            }
            return
        }

        if let old = activeRef {
            for notification in Self.windowNotifications {
                observer.remove(element: old.windowElement, notification: notification)
            }
        }

        let token = stableToken(for: pid, window: window)
        let ref = WindowReference(token: token, pid: pid, appElement: appElement, windowElement: window)
        activeRef = ref

        for notification in Self.windowNotifications {
            observer.add(element: window, notification: notification)
        }

        isMinimized = AXGeometry.isMinimized(window)
        if isMinimized {
            pinnedRegistry.windowDidDisappear(token)
            pinnedRegistry.noteActiveWindow(nil)
            emit(nil)
        } else {
            pinnedRegistry.noteActiveWindow(ref)
            publishFrame(for: ref)
        }
    }

    /// Uses the window server's `CGWindowNumber` as the token value whenever possible so the
    /// focused AX window and its background-window surface share one stable id. This lets snowmen
    /// (whether built by the user or by the penguin) survive focus changes and occlusion.
    private func stableToken(for pid: pid_t, window: AXUIElement) -> WindowToken {
        if let frame = AXGeometry.appKitFrame(of: window),
           let number = Self.cgWindowNumber(pid: pid, matching: frame) {
            return WindowToken(pid: Int32(pid), value: number)
        }
        // Synthetic fallback kept far away from real CGWindowNumber values.
        let value = (UInt64(1) << 62) | nextTokenValue
        nextTokenValue += 1
        return WindowToken(pid: Int32(pid), value: value)
    }

    private static func cgWindowNumber(pid: pid_t, matching frame: CGRect) -> UInt64? {
        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return nil }
        let primaryHeight = ScreenProvider.primaryScreenHeight
        var best: (number: UInt64, distance: CGFloat)?

        for info in infoList {
            guard let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  ownerPID == pid else { continue }
            let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            guard layer == 0 else { continue }
            guard let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let x = (bounds["X"] as? NSNumber)?.doubleValue,
                  let y = (bounds["Y"] as? NSNumber)?.doubleValue,
                  let width = (bounds["Width"] as? NSNumber)?.doubleValue,
                  let height = (bounds["Height"] as? NSNumber)?.doubleValue else { continue }
            let number = (info[kCGWindowNumber as String] as? NSNumber)?.uint64Value ?? 0
            guard number != 0 else { continue }

            let cgRect = CGRect(x: x, y: y, width: width, height: height)
            let appKitRect = ScreenGeometry.appKitRect(fromAX: cgRect, primaryScreenHeight: primaryHeight)
            let distance = abs(appKitRect.minX - frame.minX) +
                abs(appKitRect.minY - frame.minY) +
                abs(appKitRect.width - frame.width) +
                abs(appKitRect.height - frame.height)
            if best == nil || distance < best!.distance {
                best = (number, distance)
            }
        }
        guard let best, best.distance <= 24 else { return nil }
        return best.number
    }

    private func publishFrame(for ref: WindowReference) {
        guard let frame = AXGeometry.appKitFrame(of: ref.windowElement) else {
            emit(nil)
            return
        }
        emit(ActiveWindowSnapshot(token: ref.token, frame: frame, bundleIdentifier: currentBundleIdentifier))
    }

    /// Finds a normal Finder document window. The desktop window (subrole AXDesktop or a
    /// screen-covering window without a standard-window subrole) does not count.
    /// Whether Finder currently owns at least one real normal on-screen window (layer 0,
    /// reasonably sized). The desktop backdrop/icons are not normal windows.
    static func finderHasNormalWindows() -> Bool {
        guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else {
            return false
        }
        return ownerHasNormalWindow(pid: finder.processIdentifier)
    }

    static func ownerHasNormalWindow(pid: pid_t) -> Bool {
        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return false }
        for info in infoList {
            guard let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  ownerPID == pid else { continue }
            let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1
            guard layer == 0 else { continue }
            if let onScreen = (info[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue, !onScreen {
                continue
            }
            let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            guard alpha > 0.05 else { continue }
            guard let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let width = (bounds["Width"] as? NSNumber)?.doubleValue,
                  let height = (bounds["Height"] as? NSNumber)?.doubleValue else { continue }
            guard width > 40, height > 60 else { continue }
            return true
        }
        return false
    }

    private static func finderHasNormalFocusedWindow(appElement: AXUIElement, focusedWindow: AXUIElement) -> Bool {
        let standardSubrole = kAXStandardWindowSubrole as String
        let focusedSubrole = (AXGeometry.copyAttribute(focusedWindow, kAXSubroleAttribute) as? String) ?? ""
        if focusedSubrole == "AXDesktop" { return false }
        if focusedSubrole == standardSubrole { return true }

        // Finder's desktop window has a non-standard/desktop subrole and there are no standard
        // Finder document windows; treat it as "no focused window" (full-screen snow, no pause).
        if let windowsValue = AXGeometry.copyAttribute(appElement, kAXWindowsAttribute),
           CFGetTypeID(windowsValue) == CFArrayGetTypeID(),
           let windows = windowsValue as? [AXUIElement] {
            for window in windows {
                let subrole = (AXGeometry.copyAttribute(window, kAXSubroleAttribute) as? String) ?? ""
                if subrole == standardSubrole { return true }
            }
        }
        return false
    }

    private func emit(_ snapshot: ActiveWindowSnapshot?) {
        guard currentSnapshot != snapshot else { return }
        currentSnapshot = snapshot
        onChange?(snapshot)
    }

    // MARK: - AX notifications

    private func handleAX(notification: String, element: AXUIElement) {
        if notification == kAXFocusedWindowChangedNotification {
            resolveFocusedWindow(forceNewToken: false)
            return
        }

        guard let ref = activeRef, CFEqual(element, ref.windowElement) else { return }

        switch notification {
        case kAXMovedNotification, kAXWindowMovedNotification,
             kAXResizedNotification, kAXWindowResizedNotification:
            if AXGeometry.isMinimized(ref.windowElement) {
                if !isMinimized {
                    isMinimized = true
                    pinnedRegistry.windowDidDisappear(ref.token)
                    pinnedRegistry.noteActiveWindow(nil)
                    emit(nil)
                }
            } else {
                isMinimized = false
                pinnedRegistry.noteActiveWindow(ref)
                publishFrame(for: ref)
            }

        case kAXWindowMiniaturizedNotification:
            isMinimized = true
            pinnedRegistry.windowDidDisappear(ref.token)
            pinnedRegistry.noteActiveWindow(nil)
            emit(nil)

        case kAXWindowDeminiaturizedNotification:
            isMinimized = AXGeometry.isMinimized(ref.windowElement)
            if isMinimized {
                pinnedRegistry.windowDidDisappear(ref.token)
                pinnedRegistry.noteActiveWindow(nil)
                emit(nil)
            } else {
                pinnedRegistry.noteActiveWindow(ref)
                publishFrame(for: ref)
            }

        case kAXUIElementDestroyedNotification:
            pinnedRegistry.windowDidDisappear(ref.token)
            activeRef = nil
            isMinimized = false
            resolveFocusedWindow(forceNewToken: true)

        default:
            break
        }
    }
}
