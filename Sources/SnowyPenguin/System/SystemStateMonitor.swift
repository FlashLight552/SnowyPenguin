import AppKit
import CoreGraphics
import Foundation

enum SystemEvent {
    case screenLocked(Bool)
    case displayAsleep(Bool)
    case sessionActive(Bool)
    case activeSpaceChanged
    case screensChanged
    case systemDidWake
}

/// Event-driven system state source: screen lock, display/system sleep, session and Space changes.
/// All callbacks are delivered on the main queue.
final class SystemStateMonitor {
    var onEvent: ((SystemEvent) -> Void)?

    private var workspaceObservers: [NSObjectProtocol] = []
    private var defaultObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var started = false

    func start() {
        guard !started else { return }
        started = true

        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(workspace.addObserver(
            forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.onEvent?(.displayAsleep(true)) })

        workspaceObservers.append(workspace.addObserver(
            forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.onEvent?(.displayAsleep(false))
            self.onEvent?(.screenLocked(Self.isScreenLocked()))
            self.onEvent?(.systemDidWake)
        })

        workspaceObservers.append(workspace.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.onEvent?(.displayAsleep(true)) })

        workspaceObservers.append(workspace.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.onEvent?(.displayAsleep(false))
            self.onEvent?(.screenLocked(Self.isScreenLocked()))
            self.onEvent?(.systemDidWake)
        })

        workspaceObservers.append(workspace.addObserver(
            forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.onEvent?(.sessionActive(false)) })

        workspaceObservers.append(workspace.addObserver(
            forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.onEvent?(.sessionActive(true))
            self?.onEvent?(.screenLocked(Self.isScreenLocked()))
        })

        workspaceObservers.append(workspace.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.onEvent?(.activeSpaceChanged) })

        defaultObservers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.onEvent?(.screensChanged) })

        let distributed = DistributedNotificationCenter.default()
        distributedObservers.append(distributed.addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main
        ) { [weak self] _ in self?.onEvent?(.screenLocked(true)) })

        distributedObservers.append(distributed.addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main
        ) { [weak self] _ in self?.onEvent?(.screenLocked(false)) })

        // Initial one-shot reconciliation; no polling afterwards.
        onEvent?(.screenLocked(Self.isScreenLocked()))
        onEvent?(.sessionActive(true))
    }

    func stop() {
        guard started else { return }
        started = false
        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { workspace.removeObserver($0) }
        workspaceObservers.removeAll()
        defaultObservers.forEach { NotificationCenter.default.removeObserver($0) }
        defaultObservers.removeAll()
        let distributed = DistributedNotificationCenter.default()
        distributedObservers.forEach { distributed.removeObserver($0) }
        distributedObservers.removeAll()
    }

    static func isScreenLocked() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        if let value = session["CGSSessionScreenIsLocked"] as? Bool {
            return value
        }
        if let number = session["CGSSessionScreenIsLocked"] as? NSNumber {
            return number.boolValue
        }
        return false
    }
}
