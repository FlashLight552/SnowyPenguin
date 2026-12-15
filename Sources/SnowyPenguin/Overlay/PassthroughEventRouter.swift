import AppKit
import Foundation
import QuartzCore

/// Lightweight gate evaluated inside the NSEvent monitor callback before any Task is scheduled.
/// This keeps mouse movement over empty space nearly free (at most ~30 evaluations per second).
private final class MouseMoveGate {
    private let interval: CFTimeInterval
    private var lastPassed: CFTimeInterval = 0

    init(interval: CFTimeInterval) {
        self.interval = interval
    }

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

/// Implements selective click-through without polling:
/// - the interactive overlay ignores mouse events by default;
/// - global/local NSEvent monitors observe pointer movement (event-driven, disabled while paused);
/// - mouseMoved is throttled to ~30 Hz and goes through a cheap cached bounding-box check
///   before the detailed scene hit-test;
/// - only while the cursor is over a snow cap, snowman or the penguin does the matching
///   overlay window stop ignoring mouse events.
@MainActor
final class PassthroughEventRouter {
    /// Maps an AppKit global point to (screenID, screen-local point).
    var locateScreen: ((CGPoint) -> (screenID: UInt32, localPoint: CGPoint)?)?
    /// Cheap per-screen bounding box of every interactive object, in screen-local coordinates.
    var interactiveBounds: ((UInt32) -> CGRect?)?
    /// Expensive hit-test, called only when the cursor is inside the cached bounding box.
    var detailedHit: ((UInt32, CGPoint) -> Bool)?
    /// Enables/disables `ignoresMouseEvents` for one interactive overlay.
    var setInteractive: ((UInt32, Bool) -> Void)?
    /// Cursor position for penguin hover. Nil point means the cursor is not over an interactive region.
    var onCursor: ((UInt32?, CGPoint?) -> Void)?

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var enabled = false
    private var interactiveScreenID: UInt32?
    private var pointerDown = false

    /// Light throttle: at most ~30 hit-tests per second for mouse movement over empty space.
    /// The gate is checked inside the monitor callback itself, before scheduling any main-actor work.
    private let moveGate = MouseMoveGate(interval: 1.0 / 30.0)

    /// Removes event monitors. Called by the coordinator when the app terminates.
    func shutdown() {
        enabled = false
        removeMonitors()
        interactiveScreenID = nil
        pointerDown = false
    }

    func setEnabled(_ enabled: Bool) {
        guard self.enabled != enabled else { return }
        self.enabled = enabled
        if enabled {
            moveGate.reset()
            installMonitors()
            pointerDown = false
            evaluateCurrentCursor()
        } else {
            removeMonitors()
            pointerDown = false
            clearInteractive()
            // The coordinator clears interactive state for every screen when it receives (nil, nil).
            onCursor?(nil, nil)
        }
    }

    /// One-shot evaluation after resume / app launch. Not a timer.
    func evaluateCurrentCursor() {
        guard enabled, !pointerDown else { return }
        evaluateCursor(at: NSEvent.mouseLocation)
    }

    // MARK: - Monitors

    private func installMonitors() {
        guard globalMonitor == nil, localMonitor == nil else { return }

        // While every overlay ignores mouse events, events go to other apps and arrive here.
        // The cheap throttle runs BEFORE the Task hop, so empty-desktop movement does not
        // flood the main actor with work.
        let gate = moveGate
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            guard gate.shouldPass() else { return }
            Task { @MainActor in
                self?.handleMouseMoved()
            }
        }

        // Once an overlay captures events, NSEvent delivers them to our app instead.
        // The local monitor keeps hover updated and toggles click-through back on when leaving.
        localMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged]
        ) { [weak self] event in
            if event.type == .mouseMoved {
                guard gate.shouldPass() else { return event }
            }
            Task { @MainActor in
                self?.handleLocalEvent(event)
            }
            return event
        }
    }

    private func removeMonitors() {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
    }

    private func handleLocalEvent(_ event: NSEvent) {
        guard enabled else { return }
        switch event.type {
        case .leftMouseDown:
            pointerDown = true
            evaluateCursor(at: NSEvent.mouseLocation)
        case .leftMouseUp:
            pointerDown = false
            evaluateCursor(at: NSEvent.mouseLocation)
        case .leftMouseDragged:
            // Keep the current overlay interactive for the whole drag; update the cursor for hover.
            pointerDown = true
            if let located = locateScreen?(NSEvent.mouseLocation) {
                onCursor?(located.screenID, located.localPoint)
            }
        case .mouseMoved:
            guard !pointerDown else { return }
            handleMouseMoved()
        default:
            break
        }
    }

    private func handleMouseMoved() {
        guard enabled, !pointerDown else { return }
        evaluateCursor(at: NSEvent.mouseLocation)
    }

    // MARK: - Hit-testing

    private func evaluateCursor(at globalPoint: CGPoint) {
        guard enabled else { return }
        guard let located = locateScreen?(globalPoint) else {
            clearInteractive()
            return
        }

        // Fast pre-check: no scene hit-test at all when the cursor is outside the cached bounds.
        let insideBounds = interactiveBounds?(located.screenID)?.contains(located.localPoint) ?? false
        let hit = insideBounds ? (detailedHit?(located.screenID, located.localPoint) ?? false) : false

        if hit {
            if interactiveScreenID != located.screenID {
                if let previous = interactiveScreenID {
                    setInteractive?(previous, false)
                }
                interactiveScreenID = located.screenID
                setInteractive?(located.screenID, true)
            }
            onCursor?(located.screenID, located.localPoint)
        } else {
            clearInteractive()
        }
    }

    private func clearInteractive() {
        guard let previous = interactiveScreenID else { return }
        interactiveScreenID = nil
        setInteractive?(previous, false)
        onCursor?(nil, nil)
    }
}
