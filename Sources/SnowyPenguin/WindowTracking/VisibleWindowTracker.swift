import AppKit
import CoreGraphics
import Foundation
import QuartzCore
import SnowyPenguinCore

private final class DragRefreshGate {
    private var lastPassed: CFTimeInterval = 0
    // ~60 Hz while dragging for smooth window/cap motion.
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

/// Tracks all normal on-screen windows (layer 0, height > 60 pt) and computes the uncovered
/// segments of each top edge. Refreshes are event-driven: app activation/hide/termination, Space
/// and display changes, AX geometry notifications forwarded by the active/pinned trackers, and
/// a throttled ~30 Hz refresh while the mouse is dragged so window dragging updates live.
@MainActor
final class VisibleWindowTracker {
    var onChange: (([VisibleWindowSnapshot]) -> Void)?
    /// AppKit-global frames of every normal on-screen window, including ones that are fully
    /// covered or have their top edge under the menu bar. Used to keep snow structures attached
    /// to their window even while another window is in front.
    var onWindowFramesChange: (([WindowToken: CGRect]) -> Void)?

    private var workspaceObservers: [NSObjectProtocol] = []
    private var defaultObservers: [NSObjectProtocol] = []
    private var dragGlobalMonitor: Any?
    private var dragLocalMonitor: Any?
    private var started = false
    private var lastSnapshots: [VisibleWindowSnapshot] = []
    private var lastWindowFrames: [WindowToken: CGRect] = [:]
    private let dragGate = DragRefreshGate()
    private var reconcileTimer: Timer?

    private static let ignoredOwners: Set<String> = [
        "Dock",
        "Window Server",
        "SystemUIServer",
        "Control Center",
        "Spotlight",
        "Notification Center",
        "WindowManager",
        "Mission Control",
        "SnowyPenguin"
    ]

    func start() {
        guard !started else { return }
        started = true

        let workspace = NSWorkspace.shared.notificationCenter
        let workspaceNames: [NSNotification.Name] = [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.activeSpaceDidChangeNotification,
            NSWorkspace.didWakeNotification
        ]
        for name in workspaceNames {
            workspaceObservers.append(workspace.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            })
        }

        defaultObservers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        })

        installDragMonitors()
        // Low-frequency reconciliation catches transient/system windows that disappear without
        // a mouse-up, activation or termination notification (e.g. popup panels/dialogs). It only
        // queries the window list while at least one tracked window exists.
        let timer = Timer(timeInterval: 0.75, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.started else { return }
                guard !self.lastSnapshots.isEmpty || !self.lastWindowFrames.isEmpty else { return }
                self.forceRefresh()
            }
        }
        timer.tolerance = 0.15
        RunLoop.main.add(timer, forMode: .common)
        reconcileTimer = timer

        refresh()
    }

    func stop() {
        guard started else { return }
        started = false
        reconcileTimer?.invalidate()
        reconcileTimer = nil
        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { workspace.removeObserver($0) }
        workspaceObservers.removeAll()
        defaultObservers.forEach { NotificationCenter.default.removeObserver($0) }
        defaultObservers.removeAll()
        removeDragMonitors()
    }

    /// One-shot recomputation from the window server list. No timer/polling loop is used.
    func refresh() {
        guard started else { return }
        forceRefresh()
    }

    /// Forces a refresh even when called from an event that may not change the main-actor state.
    func forceRefresh() {
        let screens = ScreenProvider.currentScreens()
        guard !screens.isEmpty else {
            emitWindowFrames([:])
            emit([])
            return
        }
        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            emitWindowFrames([:])
            emit([])
            return
        }

        let primaryHeight = ScreenProvider.primaryScreenHeight
        let myPID = getpid()
        var candidates: [VisibleWindowCandidate] = []
        candidates.reserveCapacity(infoList.count)

        for info in infoList {
            let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1
            guard layer == 0 else { continue }

            let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
            guard ownerPID != myPID else { continue }
            let ownerName = (info[kCGWindowOwnerName as String] as? String) ?? ""
            if Self.ignoredOwners.contains(ownerName) { continue }

            if let onScreen = (info[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue, !onScreen {
                continue
            }
            let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            guard alpha > 0.05 else { continue }

            guard let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let x = (bounds["X"] as? NSNumber)?.doubleValue,
                  let y = (bounds["Y"] as? NSNumber)?.doubleValue,
                  let width = (bounds["Width"] as? NSNumber)?.doubleValue,
                  let height = (bounds["Height"] as? NSNumber)?.doubleValue else { continue }
            guard width.isFinite, height.isFinite, x.isFinite, y.isFinite else { continue }
            guard width > 40, height > Double(VisibleWindowGeometry.minimumWindowHeight) else { continue }

            // Ignore transparent service windows without a real window number.
            let windowNumber = (info[kCGWindowNumber as String] as? NSNumber)?.uint64Value ?? 0
            guard windowNumber != 0 else { continue }

            let cgRect = CGRect(x: x, y: y, width: width, height: height)
            let appKitFrame = ScreenGeometry.appKitRect(fromAX: cgRect, primaryScreenHeight: primaryHeight)
            candidates.append(VisibleWindowCandidate(
                token: WindowToken(pid: ownerPID, value: windowNumber),
                frame: appKitFrame,
                alpha: CGFloat(alpha)
            ))
        }

        var frames: [WindowToken: CGRect] = [:]
        for candidate in candidates {
            let intersectsScreen = screens.contains { !candidate.frame.intersection($0.frame).isNull }
            if intersectsScreen {
                frames[candidate.token] = candidate.frame
            }
        }
        emitWindowFrames(frames)

        let snapshots = VisibleWindowGeometry.resolve(candidates: candidates, screens: screens)
        emit(snapshots)
    }

    private func emitWindowFrames(_ frames: [WindowToken: CGRect]) {
        guard frames != lastWindowFrames else { return }
        lastWindowFrames = frames
        onWindowFramesChange?(frames)
    }

    private func emit(_ snapshots: [VisibleWindowSnapshot]) {
        guard snapshots != lastSnapshots else { return }
        lastSnapshots = snapshots
        onChange?(snapshots)
    }

    // MARK: - Drag monitoring (~30 Hz)

    private func installDragMonitors() {
        guard dragGlobalMonitor == nil, dragLocalMonitor == nil else { return }
        let gate = dragGate
        dragGlobalMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            let isUp = event.type == .leftMouseUp
            if isUp {
                gate.reset()
                Task { @MainActor in self?.forceRefresh() }
            } else {
                guard gate.shouldPass() else { return }
                Task { @MainActor in self?.forceRefresh() }
            }
        }
        dragLocalMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDragged, .leftMouseUp]
        ) { [weak self] event in
            let isUp = event.type == .leftMouseUp
            if isUp {
                gate.reset()
                Task { @MainActor in self?.forceRefresh() }
            } else {
                guard gate.shouldPass() else { return event }
                Task { @MainActor in self?.forceRefresh() }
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
}
