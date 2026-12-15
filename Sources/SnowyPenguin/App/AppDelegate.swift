import AppKit
import ApplicationServices
import Foundation
import SnowyPenguinCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = SettingsStore()
    private var menuBarController: MenuBarController?
    private var coordinator: OverlayCoordinator?
    private var windowTracker: ActiveWindowTracker?
    private var dockTracker: DockTracker?
    private var systemMonitor: SystemStateMonitor?
    private var powerMonitor: PowerStateMonitor?
    private var updateController: UpdateController?
    private var activationObserver: NSObjectProtocol?

    private var pause = PauseCoordinator(reasons: [.accessibilityUnavailable])
    private var powerSnapshot = PowerSnapshot(powerSource: .ac, lowPowerModeEnabled: false, thermal: .nominal, minutesRemaining: nil)
    private var energyProfile: EnergyProfile = .normal
    private var accessibilityGranted = false
    private var lastActiveSnapshot: ActiveWindowSnapshot?
    private var started = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !started else { return }
        started = true

        NSApp.setActivationPolicy(.accessory)

        // 1. Coordinator (starts hard-paused until the first pause reconciliation).
        let coordinator = OverlayCoordinator(settings: store.settings)
        coordinator.onPinnedTokensChanged = { [weak self] tokens in
            self?.windowTracker?.setPinnedTokens(tokens)
        }
        coordinator.onStructureCountsChanged = { [weak self] total, snowmen in
            self?.store.setStructureCounts(total: total, snowmen: snowmen)
        }
        self.coordinator = coordinator
        coordinator.start()

        // 2. Settings callbacks.
        store.onChange = { [weak self] settings in
            guard let self else { return }
            self.coordinator?.applySettings(settings)
            self.recomputeEnergy()
            self.updateController?.autoUpdateEnabled = settings.autoUpdateEnabled
        }
        store.onClearSnowmen = { [weak self] in
            self?.coordinator?.clearAllSnowStructures()
        }
        store.onRequestAccessibility = { [weak self] in
            self?.requestAccessibility()
        }
        store.onRefreshStatus = { [weak self] in
            self?.refreshStatus()
        }
        store.onCheckForUpdates = { [weak self] in
            self?.updateController?.checkForUpdates(userInitiated: true)
        }
        store.onSaveGitHubToken = { [weak self] token in
            guard let self else { return }
            let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
            if GitHubTokenStore.saveToken(trimmed) {
                self.store.setTokenStatus(trimmed.isEmpty ? "Токен GitHub очищено" : "Токен GitHub збережено в Keychain")
            } else {
                self.store.setTokenStatus("Не вдалося зберегти токен у Keychain")
            }
        }

        // 3. System state (lock, display sleep, session, spaces, displays).
        let systemMonitor = SystemStateMonitor()
        systemMonitor.onEvent = { [weak self] event in
            Task { @MainActor in
                self?.handleSystemEvent(event)
            }
        }
        self.systemMonitor = systemMonitor
        systemMonitor.start()

        // 4. Power source / thermal state. Starts with normal profile; the first monitor event updates it.
        store.setEnergy(summary: powerSnapshot.summary, mode: .normal)
        let powerMonitor = PowerStateMonitor()
        powerMonitor.onChange = { [weak self] snapshot in
            Task { @MainActor in
                self?.handlePower(snapshot)
            }
        }
        self.powerMonitor = powerMonitor
        powerMonitor.start()

        // 5. Dock geometry (persistent Dock only; auto-hidden Dock is handled inside DockTracker).
        let dockTracker = DockTracker()
        dockTracker.onChange = { [weak self] geometries in
            Task { @MainActor in
                self?.coordinator?.handleDockGeometries(geometries)
            }
        }
        self.dockTracker = dockTracker
        dockTracker.start()

        // 6. Accessibility state. AX window tracking starts only when the permission is granted.
        applyAccessibility(AXIsProcessTrusted())

        // Re-check permission when the user returns from System Settings / another app becomes active.
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.recheckAccessibilityIfNeeded()
            }
        }

        // 7. Menu bar UI.
        menuBarController = MenuBarController(store: store)

        // 8. Self-updater (GitHub Releases). The initial check is delayed and one-shot.
        let updater = UpdateController(autoUpdateEnabled: store.settings.autoUpdateEnabled)
        updater.onStatusChange = { [weak self] status in
            self?.store.setUpdateStatus(text: status.message, busy: status.isBusy, failed: status.isFailure)
        }
        self.updateController = updater
        updater.start()

        // 9. Final initial state reconciliation.
        reconcilePause(forceCoordinator: true)
        store.setPause(summary: pause.summary, paused: pause.isPaused)
        store.setStructureCounts(total: 0, snowmen: 0)
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
            self.activationObserver = nil
        }
        windowTracker?.stop()
        windowTracker = nil
        dockTracker?.stop()
        dockTracker = nil
        systemMonitor?.stop()
        systemMonitor = nil
        powerMonitor?.stop()
        powerMonitor = nil
        updateController?.stop()
        updateController = nil
        coordinator?.shutdown()
        coordinator = nil
        menuBarController?.closePopover()
        menuBarController = nil
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // MARK: - Accessibility

    private func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        let granted = AXIsProcessTrustedWithOptions(options)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        applyAccessibility(granted)
    }

    private func recheckAccessibilityIfNeeded() {
        guard !accessibilityGranted else { return }
        let trusted = AXIsProcessTrusted()
        if trusted {
            applyAccessibility(true)
        }
    }

    private func refreshStatus() {
        let trusted = AXIsProcessTrusted()
        applyAccessibility(trusted)
        if trusted {
            windowTracker?.refreshFromFrontmost()
            dockTracker?.refresh()
        }
        powerMonitor?.refresh()
        updateController?.autoCheckIfNeeded()
        reconcilePause(forceCoordinator: false)
        store.setPause(summary: pause.summary, paused: pause.isPaused)
        if let snapshot = lastActiveSnapshot {
            evaluateFullscreen(for: snapshot)
        } else {
            updatePause(.fullscreen, active: false)
        }
    }

    private func applyAccessibility(_ trusted: Bool) {
        let wasTrusted = accessibilityGranted
        accessibilityGranted = trusted
        store.setAccessibilityTrusted(trusted)
        updatePause(.accessibilityUnavailable, active: !trusted)

        if trusted {
            if windowTracker == nil {
                startWindowTracker()
            } else if !wasTrusted {
                windowTracker?.refreshFromFrontmost()
            }
            dockTracker?.refresh()
        } else {
            windowTracker?.stop()
            windowTracker = nil
            lastActiveSnapshot = nil
            coordinator?.clearAllSnowStructures()
            coordinator?.handleActiveWindow(nil)
            updatePause(.fullscreen, active: false)
        }
    }

    private func startWindowTracker() {
        let tracker = ActiveWindowTracker()
        tracker.onChange = { [weak self] snapshot in
            Task { @MainActor in
                self?.handleActiveWindow(snapshot)
            }
        }
        tracker.pinnedRegistry.onUpdate = { [weak self] snapshot in
            Task { @MainActor in
                self?.coordinator?.handlePinnedWindowUpdate(snapshot)
            }
        }
        tracker.pinnedRegistry.onRemove = { [weak self] token in
            Task { @MainActor in
                self?.coordinator?.handlePinnedWindowRemoved(token)
            }
        }
        windowTracker = tracker
        tracker.start()
    }

    // MARK: - Active window / fullscreen

    private func handleActiveWindow(_ snapshot: ActiveWindowSnapshot?) {
        lastActiveSnapshot = snapshot
        coordinator?.handleActiveWindow(snapshot)
        evaluateFullscreen(for: snapshot)
    }

    private func evaluateFullscreen(for snapshot: ActiveWindowSnapshot?) {
        guard let snapshot else {
            updatePause(.fullscreen, active: false)
            return
        }
        let isFullscreen = ScreenGeometry.isFullscreen(
            windowFrame: snapshot.frame,
            screens: ScreenProvider.currentScreens()
        )
        updatePause(.fullscreen, active: isFullscreen)
    }

    // MARK: - System / power events

    private func handleSystemEvent(_ event: SystemEvent) {
        switch event {
        case .screenLocked(let locked):
            updatePause(.screenLocked, active: locked)

        case .displayAsleep(let asleep):
            updatePause(.displayAsleep, active: asleep)

        case .sessionActive(let active):
            updatePause(.sessionInactive, active: !active)

        case .activeSpaceChanged:
            // One-shot reconciliation, not polling: a fullscreen Space changes the focused window frame.
            dockTracker?.refresh()
            if accessibilityGranted {
                windowTracker?.refreshFromFrontmost()
            }

        case .screensChanged:
            coordinator?.refreshScreens()
            dockTracker?.refresh()
            if accessibilityGranted {
                windowTracker?.refreshFromFrontmost()
            }
            if let snapshot = lastActiveSnapshot {
                evaluateFullscreen(for: snapshot)
            } else {
                updatePause(.fullscreen, active: false)
            }
            reconcilePause(forceCoordinator: false)

        case .systemDidWake:
            powerMonitor?.refresh()
            dockTracker?.refresh()
            updateController?.autoCheckIfNeeded()
            if accessibilityGranted {
                windowTracker?.refreshFromFrontmost()
            }
        }
    }

    private func handlePower(_ snapshot: PowerSnapshot) {
        powerSnapshot = snapshot
        recomputeEnergy()
    }

    private func recomputeEnergy() {
        let input = powerSnapshot.energyInput(batterySaverEnabled: store.settings.batterySaverEnabled)
        let profile = EnergyPolicy.evaluate(input)
        energyProfile = profile
        coordinator?.applyEnergyProfile(profile)
        updatePause(.thermalCritical, active: profile.mode == .pausedThermal)
        store.setEnergy(summary: powerSnapshot.summary, mode: profile.mode)
    }

    // MARK: - Pause coordination

    private func updatePause(_ reason: PauseReason, active: Bool) {
        pause.set(reason, active: active)
        reconcilePause(forceCoordinator: false)
    }

    private func reconcilePause(forceCoordinator: Bool) {
        let paused = pause.isPaused
        coordinator?.setHardPaused(paused)
        if forceCoordinator {
            // setHardPaused is idempotent; when the coordinator starts hard-paused this is a no-op,
            // but status text still needs the final summary.
        }
        store.setPause(summary: pause.summary, paused: paused)
    }
}
