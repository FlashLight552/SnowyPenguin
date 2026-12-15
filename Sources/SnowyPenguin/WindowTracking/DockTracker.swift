import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import SnowyPenguinCore

/// Resolves the persistent Dock window without polling.
///
/// Auto-hidden Dock is treated as having no persistent snow surface: no cap is drawn on a hidden Dock
/// and no snowman is anchored to it. Persistent Dock geometry is read once on system events
/// (display/space/wake changes) and refreshed through the Dock's own Accessibility notifications.
final class DockTracker {
    var onChange: (([UInt32: DockGeometry]) -> Void)?

    private var workspaceObservers: [NSObjectProtocol] = []
    private var defaultObservers: [NSObjectProtocol] = []
    private var axObserver: AXWindowObserver?
    private var observedDockPID: pid_t?
    private var lastResult: [UInt32: DockGeometry] = [:]
    private var started = false

    func start() {
        guard !started else { return }
        started = true

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(workspaceCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in self?.refresh() })

        workspaceObservers.append(workspaceCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in self?.refresh() })

        defaultObservers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in self?.refresh() })

        refresh()
    }

    func stop() {
        guard started else { return }
        started = false
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { workspaceCenter.removeObserver($0) }
        workspaceObservers.removeAll()
        defaultObservers.forEach { NotificationCenter.default.removeObserver($0) }
        defaultObservers.removeAll()
        axObserver?.invalidate()
        axObserver = nil
        observedDockPID = nil
    }

    func refresh() {
        guard started else { return }
        let screens = ScreenProvider.currentScreens()
        guard !screens.isEmpty else { emit([:]); return }

        // An auto-hidden Dock does not reserve screen space, and the Dock preference is checked as well.
        // In both cases there is no stable ledge to put snow, a cap or a snowman on.
        let reservedScreens = screens.filter { ScreenGeometry.hasReservedDockSpace($0) }
        let autoHide = (UserDefaults(suiteName: "com.apple.dock")?.object(forKey: "autohide") as? Bool) ?? false
        guard !autoHide, !reservedScreens.isEmpty else {
            invalidateAXObserver()
            emit([:])
            return
        }

        guard let dockPID = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier else {
            var fallback: [UInt32: DockGeometry] = [:]
            for screen in reservedScreens {
                if let geometry = ScreenGeometry.fallbackDockGeometry(for: screen) {
                    fallback[screen.id] = geometry
                }
            }
            invalidateAXObserver()
            emit(fallback)
            return
        }

        ensureAXObserver(for: dockPID)

        var result: [UInt32: DockGeometry] = [:]
        if let actualRect = readDockWindowRect(pid: dockPID, screens: screens) {
            let host = ScreenGeometry.screen(containing: actualRect, screens: reservedScreens)
                ?? ScreenGeometry.screen(containing: actualRect, screens: screens)
            if let host {
                let edge: DockGeometry.Edge
                if actualRect.width >= actualRect.height {
                    edge = .bottom
                } else {
                    edge = actualRect.midX < host.frame.midX ? .left : .right
                }
                result[host.id] = DockGeometry(edge: edge, dockRect: actualRect)
            }
        }

        // Fill any reserved screen (or a configuration where the Dock window is not readable)
        // with the visibleFrame-derived geometry.
        for screen in reservedScreens where result[screen.id] == nil {
            if let geometry = ScreenGeometry.fallbackDockGeometry(for: screen) {
                result[screen.id] = geometry
            }
        }
        emit(result)
    }

    private func emit(_ geometry: [UInt32: DockGeometry]) {
        guard geometry != lastResult else { return }
        lastResult = geometry
        onChange?(geometry)
    }

    private func readDockWindowRect(pid: pid_t, screens: [ScreenDescriptor]) -> CGRect? {
        guard let infoList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        let dockLayer = Int(CGWindowLevelForKey(.dockWindow))
        var bestRect: CGRect?
        var bestArea: CGFloat = 0
        var fallbackRect: CGRect?
        var fallbackArea: CGFloat = 0

        for info in infoList {
            guard
                let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                ownerPID == pid
            else { continue }

            let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            guard alpha > 0.01, let bounds = info[kCGWindowBounds as String] as? [String: Any] else { continue }
            guard
                let x = (bounds["X"] as? NSNumber)?.doubleValue,
                let y = (bounds["Y"] as? NSNumber)?.doubleValue,
                let width = (bounds["Width"] as? NSNumber)?.doubleValue,
                let height = (bounds["Height"] as? NSNumber)?.doubleValue
            else { continue }
            let cgRect = CGRect(x: x, y: y, width: width, height: height)
            guard cgRect.width > 40, cgRect.height > 20, cgRect.width.isFinite, cgRect.height.isFinite else { continue }

            let area = cgRect.width * cgRect.height
            if layer == dockLayer {
                if area > bestArea {
                    bestArea = area
                    bestRect = cgRect
                }
            } else if area > fallbackArea {
                fallbackArea = area
                fallbackRect = cgRect
            }
        }

        guard let cgRect = bestRect ?? fallbackRect else { return nil }
        return ScreenGeometry.appKitRect(fromAX: cgRect, primaryScreenHeight: ScreenProvider.primaryScreenHeight)
    }

    private func ensureAXObserver(for pid: pid_t) {
        if observedDockPID == pid, axObserver != nil { return }
        invalidateAXObserver()
        observedDockPID = pid
        let appElement = AXUIElementCreateApplication(pid)
        AXGeometry.configureTimeout(appElement, seconds: 0.2)

        guard let observer = AXWindowObserver(pid: pid, handler: { [weak self] _, _ in
            self?.refresh()
        }) else { return }
        observer.add(element: appElement, notification: kAXWindowMovedNotification)
        observer.add(element: appElement, notification: kAXWindowResizedNotification)
        observer.add(element: appElement, notification: kAXFocusedWindowChangedNotification)
        axObserver = observer
    }

    private func invalidateAXObserver() {
        axObserver?.invalidate()
        axObserver = nil
        observedDockPID = nil
    }
}
