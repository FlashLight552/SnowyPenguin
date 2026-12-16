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
        let actualRects = readDockWindowRects(pid: dockPID, screens: screens)
        for (screenID, actualRect) in actualRects {
            guard let host = screens.first(where: { $0.id == screenID }) else { continue }
            let edge: DockGeometry.Edge
            if actualRect.width >= actualRect.height {
                edge = .bottom
            } else {
                edge = actualRect.midX < host.frame.midX ? .left : .right
            }
            // The ledge is the Dock's top edge. For a bottom Dock this equals
            // `screen.visibleFrame.minY`, placing penguin/cap above the Dock top.
            result[host.id] = DockGeometry(edge: edge, dockRect: actualRect)
        }

        // Fill every reserved screen (each connected display with a persistent Dock, including
        // when the Dock window is not readable) with visibleFrame-derived geometry.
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

    /// Reads the Dock window rectangle for every connected display (multi-monitor Docks are
    /// separate windows). Returns AppKit-global rects keyed by screen id.
    private func readDockWindowRects(pid: pid_t, screens: [ScreenDescriptor]) -> [UInt32: CGRect] {
        guard let infoList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return [:]
        }
        let dockLayer = Int(CGWindowLevelForKey(.dockWindow))
        let primaryHeight = ScreenProvider.primaryScreenHeight
        var bestByScreen: [UInt32: (rect: CGRect, area: CGFloat, isDockLayer: Bool)] = [:]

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

            let appKitRect = ScreenGeometry.appKitRect(fromAX: cgRect, primaryScreenHeight: primaryHeight)
            guard let host = ScreenGeometry.screen(containing: appKitRect, screens: screens) else { continue }
            guard Self.isPlausibleDockRect(appKitRect, on: host) else { continue }
            let isDockLayer = layer == dockLayer
            let area = cgRect.width * cgRect.height
            if let existing = bestByScreen[host.id] {
                // Prefer a real Dock-layer window; otherwise keep the largest candidate on this screen.
                if existing.isDockLayer && !isDockLayer { continue }
                if existing.isDockLayer == isDockLayer && area <= existing.area { continue }
            }
            bestByScreen[host.id] = (appKitRect, area, isDockLayer)
        }

        var result: [UInt32: CGRect] = [:]
        for (id, entry) in bestByScreen {
            result[id] = entry.rect
        }
        return result
    }

    /// Rejects Dock-process helper windows that cover most of a display (e.g. backdrop/full-screen
    /// windows) so Dock geometry always describes the actual bar along the reserved screen edge.
    private static func isPlausibleDockRect(_ rect: CGRect, on screen: ScreenDescriptor) -> Bool {
        let frame = screen.frame
        guard frame.width > 0, frame.height > 0, rect.width > 40, rect.height > 20 else { return false }
        let screenArea = frame.width * frame.height
        guard rect.width * rect.height <= screenArea * 0.4 else { return false }
        guard rect.intersection(frame).width > 40, rect.intersection(frame).height > 20 else { return false }

        guard let fallback = ScreenGeometry.fallbackDockGeometry(for: screen) else {
            // No reserved Dock space on this display: only accept a thin bar touching an edge.
            let tolerance: CGFloat = 6
            let bottomBar = abs(rect.minY - frame.minY) <= tolerance && rect.height <= frame.height * 0.3
            let leftBar = abs(rect.minX - frame.minX) <= tolerance && rect.width <= frame.width * 0.3
            let rightBar = abs(rect.maxX - frame.maxX) <= tolerance && rect.width <= frame.width * 0.3
            return bottomBar || leftBar || rightBar
        }

        switch fallback.edge {
        case .bottom:
            let aligned = abs(rect.maxY - fallback.ledgeY) <= 60
            return aligned && rect.width >= frame.width * 0.12 && rect.height <= frame.height * 0.45
        case .left:
            let aligned = abs(rect.maxX - fallback.dockRect.maxX) <= 60
            return aligned && rect.height >= frame.height * 0.12 && rect.width <= frame.width * 0.45
        case .right:
            let aligned = abs(rect.minX - fallback.dockRect.minX) <= 60
            return aligned && rect.height >= frame.height * 0.12 && rect.width <= frame.width * 0.45
        }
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
        observer.add(element: appElement, notification: kAXMovedNotification)
        observer.add(element: appElement, notification: kAXWindowMovedNotification)
        observer.add(element: appElement, notification: kAXResizedNotification)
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
