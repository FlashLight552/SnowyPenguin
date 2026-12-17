import AppKit
import ApplicationServices
import CoreGraphics
import CoreVideo
import Foundation
import QuartzCore
import SnowyPenguinCore

@available(macOS 14.0, *)
private final class DisplayLinkProxy: NSObject {
    private let onTick: () -> Void

    init(onTick: @escaping () -> Void) {
        self.onTick = onTick
    }

    @objc func tick(_ link: CADisplayLink) {
        onTick()
    }
}

/// Tracks all normal on-screen windows (layer 0, standard AX window, >= 80x60 pt) and computes
/// the uncovered segments of each top edge. Refreshes are event-driven only (activation, hide,
/// deactivate, termination, Space/display changes, mouse-up and one-shot post-minimize sync);
/// there is no repeating timer or polling loop.
///
/// During a window drag a temporary CADisplayLink (macOS 14+) / CVDisplayLink reads only the
/// dragged window's AX position and size on each display frame and feeds its frame straight to
/// the coordinator. The full Z-order/visible-segment scan runs once on mouse-up.
@MainActor
final class VisibleWindowTracker {
    var onChange: (@MainActor ([VisibleWindowSnapshot]) -> Void)?
    /// AppKit-global frames of every normal on-screen window, including ones that are fully
    /// covered or have their top edge under the menu bar. Used to keep snow structures attached
    /// to their window even while another window is in front.
    var onWindowFramesChange: (@MainActor ([WindowToken: CGRect]) -> Void)?
    /// Live dragged-window frame updates (no full CGWindowList scan during drag).
    var onDraggedWindowFrame: (@MainActor (WindowToken, CGRect) -> Void)?
    /// Called on mouse-up before the full Z-order/segment recalculation.
    var onDragEnded: (@MainActor () -> Void)?

    private var workspaceObservers: [NSObjectProtocol] = []
    private var defaultObservers: [NSObjectProtocol] = []
    private var eventGlobalMonitor: Any?
    private var eventLocalMonitor: Any?
    private var started = false
    private var lastSnapshots: [VisibleWindowSnapshot] = []
    private var lastWindowFrames: [WindowToken: CGRect] = [:]
    private var lateSyncGeneration = 0

    private var dragAXWindow: AXUIElement?
    private var dragToken: WindowToken?
    private var dragLastFrame: CGRect = .null
    private var cadisplayLink: AnyObject?
    private var displayLinkTarget: AnyObject?
    private var cvDisplayLink: CVDisplayLink?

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

    private static let ignoredBundleIDs: Set<String> = [
        "com.apple.spotlight",
        "com.apple.controlcenter",
        "com.apple.notificationcenterui",
        "com.apple.windowmanager",
        "com.apple.systemuiserver",
        "com.apple.siri",
        "com.apple.screencaptureui",
        "com.apple.dock"
    ]

    private struct AXWindowLookup {
        let available: Bool
        let frames: [CGRect]
    }

    func start() {
        guard !started else { return }
        started = true

        let workspace = NSWorkspace.shared.notificationCenter
        let immediateNames: [NSNotification.Name] = [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.activeSpaceDidChangeNotification,
            NSWorkspace.didWakeNotification
        ]
        for name in immediateNames {
            workspaceObservers.append(workspace.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            })
        }

        // One-shot reconciliation 0.35 s after hide/deactivate so the Dock animation finishes
        // before stale background caps are swept away.
        let delayedNames: [NSNotification.Name] = [
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didDeactivateApplicationNotification
        ]
        for name in delayedNames {
            workspaceObservers.append(workspace.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.schedulePostAnimationSync() }
            })
        }

        defaultObservers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        })

        installEventMonitors()
        refresh()
    }

    func stop() {
        guard started else { return }
        started = false
        lateSyncGeneration &+= 1
        stopDragDisplayLink()
        dragAXWindow = nil
        dragToken = nil
        dragLastFrame = .null
        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { workspace.removeObserver($0) }
        workspaceObservers.removeAll()
        defaultObservers.forEach { NotificationCenter.default.removeObserver($0) }
        defaultObservers.removeAll()
        removeEventMonitors()
    }

    /// One-shot recomputation from the window server list. No timer/polling loop is used.
    func refresh() {
        guard started else { return }
        forceRefresh()
    }

    /// Mark-and-sweep reconciliation used after system window animations finish.
    func syncVisibleWindows() {
        guard started else { return }
        forceRefresh()
    }

    /// Schedules a single (coalesced) delayed reconciliation 0.35 s from now. Not a repeating
    /// timer: it exists only to catch windows that finish animating into the Dock after
    /// minimize/hide/deactivate notifications.
    func schedulePostAnimationSync() {
        guard started else { return }
        lateSyncGeneration &+= 1
        let generation = lateSyncGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            Task { @MainActor in
                guard let self, self.started, self.lateSyncGeneration == generation else { return }
                self.syncVisibleWindows()
            }
        }
    }

    /// Full hard-filtered scan. Event-driven only.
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

        let primaryHeight = AXGeometry.primaryScreenHeight
        let myPID = ProcessInfo.processInfo.processIdentifier
        var preliminary: [(candidate: VisibleWindowCandidate, ownerPID: pid_t)] = []
        preliminary.reserveCapacity(infoList.count)

        for info in infoList {
            let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1
            guard layer == 0 else { continue }

            let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
            guard ownerPID != myPID else { continue }
            let ownerName = (info[kCGWindowOwnerName as String] as? String) ?? ""
            if Self.ignoredOwners.contains(ownerName) { continue }
            if let bundleID = NSRunningApplication(processIdentifier: ownerPID)?.bundleIdentifier?.lowercased(),
               Self.ignoredBundleIDs.contains(bundleID) {
                continue
            }

            guard let onScreen = (info[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue, onScreen else {
                continue
            }
            let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0
            guard alpha > 0.01 else { continue }

            guard let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let x = (bounds["X"] as? NSNumber)?.doubleValue,
                  let y = (bounds["Y"] as? NSNumber)?.doubleValue,
                  let width = (bounds["Width"] as? NSNumber)?.doubleValue,
                  let height = (bounds["Height"] as? NSNumber)?.doubleValue else { continue }
            guard x.isFinite, y.isFinite, width.isFinite, height.isFinite else { continue }
            guard width >= 80, height >= 60 else { continue }

            let windowNumber = (info[kCGWindowNumber as String] as? NSNumber)?.uint64Value ?? 0
            guard windowNumber != 0 else { continue }

            let cgRect = CGRect(x: x, y: y, width: width, height: height)
            let appKitFrame = ScreenGeometry.appKitRect(fromAX: cgRect, primaryScreenHeight: primaryHeight)
            let candidate = VisibleWindowCandidate(
                token: WindowToken(pid: ownerPID, value: windowNumber),
                frame: appKitFrame,
                alpha: CGFloat(alpha)
            )
            preliminary.append((candidate: candidate, ownerPID: ownerPID))
        }

        // AX subrole filter: only standard document/app windows. Tooltips, floating panels,
        // system dialogs and helper windows are dropped.
        let pids = Set(preliminary.map { $0.ownerPID })
        let axLookup = Self.standardAXWindowFrames(forPIDs: pids)
        var candidates: [VisibleWindowCandidate] = []
        candidates.reserveCapacity(preliminary.count)
        for entry in preliminary {
            if let lookup = axLookup[entry.ownerPID], lookup.available {
                let matches = lookup.frames.contains {
                    Self.framesNearlyEqual($0, entry.candidate.frame, tolerance: 32)
                }
                guard matches else { continue }
            }
            candidates.append(entry.candidate)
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

    // MARK: - AX helpers

    private static func framesNearlyEqual(_ lhs: CGRect, _ rhs: CGRect, tolerance: CGFloat) -> Bool {
        abs(lhs.minX - rhs.minX) <= tolerance &&
        abs(lhs.minY - rhs.minY) <= tolerance &&
        abs(lhs.width - rhs.width) <= tolerance &&
        abs(lhs.height - rhs.height) <= tolerance
    }

    private static func standardAXWindowFrames(forPIDs pids: Set<pid_t>) -> [pid_t: AXWindowLookup] {
        var result: [pid_t: AXWindowLookup] = [:]
        for pid in pids {
            let appElement = AXUIElementCreateApplication(pid)
            AXGeometry.configureTimeout(appElement, seconds: 0.1)
            guard let windowsValue = AXGeometry.copyAttribute(appElement, kAXWindowsAttribute) else {
                result[pid] = AXWindowLookup(available: false, frames: [])
                continue
            }
            guard CFGetTypeID(windowsValue) == CFArrayGetTypeID(),
                  let windows = windowsValue as? [AXUIElement] else {
                result[pid] = AXWindowLookup(available: false, frames: [])
                continue
            }
            var frames: [CGRect] = []
            for window in windows {
                guard AXGeometry.isStandardWindow(window) else { continue }
                AXGeometry.configureTimeout(window, seconds: 0.1)
                if let frame = AXGeometry.appKitFrame(of: window) {
                    frames.append(frame)
                }
            }
            result[pid] = AXWindowLookup(available: true, frames: frames)
        }
        return result
    }

    /// Resolves the standard AX window under the cursor on mouse-down (one AX lookup).
    private static func standardWindowElement(atAppKitPoint point: CGPoint) -> AXUIElement? {
        let primaryHeight = AXGeometry.primaryScreenHeight
        let axPoint = CGPoint(x: point.x, y: primaryHeight - point.y)
        let systemWide = AXUIElementCreateSystemWide()
        var elementRef: AXUIElement?
        guard AXUIElementCopyElementAtPosition(
            systemWide,
            Float(axPoint.x),
            Float(axPoint.y),
            &elementRef
        ) == .success, var current = elementRef else { return nil }

        for _ in 0..<12 {
            let role = (AXGeometry.copyAttribute(current, kAXRoleAttribute) as? String) ?? ""
            if role == "AXWindow" {
                guard AXGeometry.isStandardWindow(current) else { return nil }
                var pid: pid_t = 0
                guard AXUIElementGetPid(current, &pid) == .success, pid != getpid() else { return nil }
                return current
            }
            guard let parentValue = AXGeometry.copyAttribute(current, kAXParentAttribute) else { break }
            current = parentValue as! AXUIElement
        }
        return nil
    }

    /// Finds the CGWindowID of the dragged window once on mouse-down via a single CG scan.
    private static func cgToken(forPID pid: pid_t, matching frame: CGRect) -> WindowToken? {
        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return nil }
        let primaryHeight = AXGeometry.primaryScreenHeight
        var bestNumber: UInt64?
        var bestDistance = CGFloat.greatestFiniteMagnitude

        for info in infoList {
            guard let owner = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  owner == pid else { continue }
            let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1
            guard layer == 0 else { continue }
            guard let onScreen = (info[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue, onScreen else {
                continue
            }
            let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0
            guard alpha > 0.01 else { continue }
            guard let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let x = (bounds["X"] as? NSNumber)?.doubleValue,
                  let y = (bounds["Y"] as? NSNumber)?.doubleValue,
                  let width = (bounds["Width"] as? NSNumber)?.doubleValue,
                  let height = (bounds["Height"] as? NSNumber)?.doubleValue else { continue }
            guard width >= 80, height >= 60 else { continue }
            let number = (info[kCGWindowNumber as String] as? NSNumber)?.uint64Value ?? 0
            guard number != 0 else { continue }
            let cgRect = CGRect(x: x, y: y, width: width, height: height)
            let appKitRect = ScreenGeometry.appKitRect(fromAX: cgRect, primaryScreenHeight: primaryHeight)
            let distance = abs(appKitRect.minX - frame.minX) +
                abs(appKitRect.minY - frame.minY) +
                abs(appKitRect.width - frame.width) +
                abs(appKitRect.height - frame.height)
            if distance < bestDistance {
                bestDistance = distance
                bestNumber = number
            }
        }
        guard let bestNumber, bestDistance <= 32 else { return nil }
        return WindowToken(pid: Int32(pid), value: bestNumber)
    }

    // MARK: - Mouse events and display-link drag tracking

    private func installEventMonitors() {
        guard eventGlobalMonitor == nil, eventLocalMonitor == nil else { return }
        eventGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
            let isDown = event.type == .leftMouseDown
            let point = NSEvent.mouseLocation
            Task { @MainActor in
                if isDown {
                    self?.beginWindowDrag(atAppKitPoint: point)
                } else {
                    self?.endWindowDrag()
                }
            }
        }
        eventLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
            let isDown = event.type == .leftMouseDown
            let point = NSEvent.mouseLocation
            Task { @MainActor in
                if isDown {
                    self?.beginWindowDrag(atAppKitPoint: point)
                } else {
                    self?.endWindowDrag()
                }
            }
            return event
        }
    }

    private func removeEventMonitors() {
        if let eventGlobalMonitor {
            NSEvent.removeMonitor(eventGlobalMonitor)
            self.eventGlobalMonitor = nil
        }
        if let eventLocalMonitor {
            NSEvent.removeMonitor(eventLocalMonitor)
            self.eventLocalMonitor = nil
        }
    }

    private func beginWindowDrag(atAppKitPoint point: CGPoint) {
        guard started, dragToken == nil else { return }
        guard let axWindow = Self.standardWindowElement(atAppKitPoint: point) else { return }
        var pid: pid_t = 0
        guard AXUIElementGetPid(axWindow, &pid) == .success, pid != getpid(),
              let frame = AXGeometry.appKitFrame(of: axWindow),
              let token = Self.cgToken(forPID: pid, matching: frame) else { return }

        dragAXWindow = axWindow
        dragToken = token
        dragLastFrame = frame
        startDragDisplayLink()
    }

    private func endWindowDrag() {
        let wasDragging = dragToken != nil
        stopDragDisplayLink()
        dragAXWindow = nil
        dragToken = nil
        dragLastFrame = .null
        // Full Z-order and visible-segment recalculation on mouse-up.
        forceRefresh()
        if wasDragging {
            onDragEnded?()
        }
    }

    private func dragTick() {
        guard started, let axWindow = dragAXWindow, let token = dragToken else { return }
        // Reads only kAXPositionAttribute and kAXSizeAttribute for the one dragged window.
        guard let frame = AXGeometry.appKitFrame(of: axWindow) else { return }
        guard dragLastFrame.isNull || !Self.framesNearlyEqual(frame, dragLastFrame, tolerance: 0.05) else {
            return
        }
        dragLastFrame = frame
        onDraggedWindowFrame?(token, frame)
    }

    private func startDragDisplayLink() {
        stopDragDisplayLink()
        if #available(macOS 14.0, *) {
            startCADisplayLink()
        } else {
            startCVDisplayLink()
        }
    }

    @available(macOS 14.0, *)
    private func startCADisplayLink() {
        let proxy = DisplayLinkProxy { [weak self] in
            self?.dragTick()
        }
        let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))
        link.add(to: .main, forMode: .common)
        cadisplayLink = link
        displayLinkTarget = proxy
    }

    private func startCVDisplayLink() {
        var link: CVDisplayLink?
        guard CVDisplayLinkCreateWithActiveCGDisplays(&link) == kCVReturnSuccess,
              let link else { return }
        CVDisplayLinkSetOutputHandler(link) { [weak self] _, _, _, _, _ in
            Task { @MainActor in self?.dragTick() }
            return kCVReturnSuccess
        }
        CVDisplayLinkStart(link)
        cvDisplayLink = link
    }

    private func stopDragDisplayLink() {
        if #available(macOS 14.0, *) {
            (cadisplayLink as? CADisplayLink)?.invalidate()
        }
        cadisplayLink = nil
        displayLinkTarget = nil
        if let link = cvDisplayLink {
            CVDisplayLinkStop(link)
            cvDisplayLink = nil
        }
    }
}
