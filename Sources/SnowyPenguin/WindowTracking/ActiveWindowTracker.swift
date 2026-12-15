import AppKit
import ApplicationServices
import Foundation
import SnowyPenguinCore

/// Tracks only the currently focused external window using NSWorkspace activation notifications
/// and AXObserver notifications. No timers or periodic window scans are used.
final class ActiveWindowTracker {
    var onChange: ((ActiveWindowSnapshot?) -> Void)?

    let pinnedRegistry = PinnedWindowRegistry()

    private var workspaceObservers: [NSObjectProtocol] = []
    private var observer: AXWindowObserver?

    private var currentPID: pid_t?
    private var currentAppElement: AXUIElement?
    private var activeRef: WindowReference?
    private var currentSnapshot: ActiveWindowSnapshot?
    private var isMinimized = false
    private var nextTokenValue: UInt64 = 1
    private var started = false

    private static let windowNotifications = [
        kAXWindowMovedNotification,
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

        refreshFromFrontmost()
    }

    func stop() {
        guard started else { return }
        started = false
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { center.removeObserver($0) }
        workspaceObservers.removeAll()
        teardownCurrent()
        pinnedRegistry.noteActiveWindow(nil)
        emit(nil)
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

        let token = WindowToken(pid: Int32(pid), value: nextTokenValue)
        nextTokenValue += 1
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

    private func publishFrame(for ref: WindowReference) {
        guard let frame = AXGeometry.appKitFrame(of: ref.windowElement) else {
            emit(nil)
            return
        }
        emit(ActiveWindowSnapshot(token: ref.token, frame: frame))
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
        case kAXWindowMovedNotification, kAXWindowResizedNotification:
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
