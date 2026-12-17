import AppKit
import ApplicationServices
import Foundation
import SnowyPenguinCore

/// Tracks windows that carry snow structures after they lose focus.
/// Observers exist only for pinned windows, so there is no polling or window scanning.
final class PinnedWindowRegistry {
    var onUpdate: ((PinnedWindowSnapshot) -> Void)?
    var onRemove: ((WindowToken) -> Void)?
    /// One-shot hint for the visible-window tracker to reconcile after the Dock minimize
    /// animation finishes.
    var onLateSyncNeeded: (() -> Void)?

    private var pinned: Set<WindowToken> = []
    private var storedRefs: [WindowToken: WindowReference] = [:]
    private var observers: [WindowToken: AXWindowObserver] = [:]
    private var activeToken: WindowToken?
    private var activeRef: WindowReference?

    deinit {
        for observer in observers.values {
            observer.invalidate()
        }
    }

    /// Called by ActiveWindowTracker whenever the tracked active window changes.
    func noteActiveWindow(_ ref: WindowReference?) {
        activeRef = ref
        activeToken = ref?.token

        if let ref {
            if pinned.contains(ref.token) {
                storedRefs[ref.token] = ref
                stopObserver(for: ref.token)
            } else {
                storedRefs.removeValue(forKey: ref.token)
            }
        }
        ensureObservers()
    }

    /// Called when a window is minimized or destroyed. If the window carried snow structures,
    /// they are dropped through `onRemove` instead of floating over an invisible window.
    func windowDidDisappear(_ token: WindowToken) {
        removePinnedToken(token)
    }

    /// Removes every pinned window of an application that was hidden or terminated, so snowmen
    /// never stay floating over a window that is no longer on screen.
    func removeAll(forPID pid: pid_t) {
        let tokens = pinned.filter { storedRefs[$0]?.pid == pid }
        for token in tokens {
            removePinnedToken(token)
        }
    }

    /// Syncs the set of window tokens that currently host snow structures.
    func setPinned(_ tokens: Set<WindowToken>) {
        let removed = pinned.subtracting(tokens)
        let added = tokens.subtracting(pinned)
        pinned = tokens

        for token in removed {
            stopObserver(for: token)
            storedRefs.removeValue(forKey: token)
        }

        for token in added {
            if token == activeToken, let activeRef {
                storedRefs[token] = activeRef
            } else if let ref = storedRefs[token] {
                startObserver(for: token, ref: ref)
            }
        }
        ensureObservers()
    }

    private func ensureObservers() {
        for token in Array(pinned) where token != activeToken {
            if observers[token] == nil, let ref = storedRefs[token] {
                startObserver(for: token, ref: ref)
            }
        }
        for token in Array(observers.keys) where token == activeToken || !pinned.contains(token) {
            stopObserver(for: token)
        }
    }

    private func startObserver(for token: WindowToken, ref: WindowReference) {
        guard observers[token] == nil else { return }
        AXGeometry.configureTimeout(ref.windowElement)

        guard let observer = AXWindowObserver(pid: ref.pid, handler: { [weak self] notification, _ in
            self?.handle(notification: notification, token: token)
        }) else { return }

        observer.add(element: ref.windowElement, notification: kAXMovedNotification)
        observer.add(element: ref.windowElement, notification: kAXWindowMovedNotification)
        observer.add(element: ref.windowElement, notification: kAXResizedNotification)
        observer.add(element: ref.windowElement, notification: kAXWindowResizedNotification)
        observer.add(element: ref.windowElement, notification: kAXWindowMiniaturizedNotification)
        observer.add(element: ref.windowElement, notification: kAXWindowDeminiaturizedNotification)
        observer.add(element: ref.windowElement, notification: kAXUIElementDestroyedNotification)
        observers[token] = observer

        publishFrame(for: token, ref: ref)
    }

    private func stopObserver(for token: WindowToken) {
        observers.removeValue(forKey: token)?.invalidate()
    }

    private func handle(notification: String, token: WindowToken) {
        guard pinned.contains(token), let ref = storedRefs[token] else { return }

        switch notification {
        case kAXMovedNotification, kAXWindowMovedNotification,
             kAXResizedNotification, kAXWindowResizedNotification,
             kAXWindowDeminiaturizedNotification:
            if AXGeometry.isMinimized(ref.windowElement) {
                removePinnedToken(token)
            } else {
                publishFrame(for: token, ref: ref)
            }
        case kAXWindowMiniaturizedNotification, kAXUIElementDestroyedNotification:
            removePinnedToken(token)
        default:
            break
        }
    }

    private func publishFrame(for token: WindowToken, ref: WindowReference) {
        // Never render a pinned structure over a minimized/hidden window.
        guard !AXGeometry.isMinimized(ref.windowElement),
              AXGeometry.isWindowOnScreen(token: token),
              let frame = AXGeometry.appKitFrame(of: ref.windowElement) else {
            removePinnedToken(token)
            return
        }
        onUpdate?(PinnedWindowSnapshot(token: token, frame: frame))
    }

    private func removePinnedToken(_ token: WindowToken) {
        stopObserver(for: token)
        storedRefs.removeValue(forKey: token)
        pinned.remove(token)
        onRemove?(token)
        onLateSyncNeeded?()
    }
}
