import AppKit
import ApplicationServices
import Foundation
import SnowyPenguinCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = SettingsStore()
    private var menuBarController: MenuBarController?
    private var penguinMenuController: PenguinContextMenuController?
    private var coordinator: OverlayCoordinator?
    private var windowTracker: ActiveWindowTracker?
    private var visibleWindowTracker: VisibleWindowTracker?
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
    private var lastSnowIntensity: Double = SnowSettings.defaultSnowIntensity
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

        // 2b. Menu bar UI + shared right-click context menu. Created before window/system
        // trackers start so the status item exists even if a tracker needs a moment or fails.
        let menuController = PenguinContextMenuController()
        menuController.currentScale = { [weak self] in self?.store.settings.penguinSize ?? SnowSettings.defaultPenguinSize }
        menuController.isSnowfallEnabled = { [weak self] in (self?.store.settings.snowIntensity ?? 0) > 0.001 }
        menuController.isMeltingEnabled = { [weak self] in self?.store.settings.focusBehavior == .melt }
        menuController.onCommand = { [weak self] command in
            self?.handlePenguinCommand(command)
        }
        penguinMenuController = menuController
        coordinator.contextMenuProvider = { [weak menuController] in menuController?.makeMenu() }
        menuBarController = MenuBarController(store: store, contextMenuController: menuController)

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

        // 7. Self-updater (GitHub Releases). The initial check is delayed and one-shot.
        let updater = UpdateController(autoUpdateEnabled: store.settings.autoUpdateEnabled)
        updater.onStatusChange = { [weak self] status in
            self?.store.setUpdateStatus(text: status.message, busy: status.isBusy, failed: status.isFailure)
        }
        self.updateController = updater
        updater.start()

        // 8. Final initial state reconciliation.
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
        visibleWindowTracker?.stop()
        visibleWindowTracker = nil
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
            visibleWindowTracker?.refresh()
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
            startVisibleWindowTrackerIfNeeded()
            if windowTracker == nil {
                startWindowTracker()
            } else if !wasTrusted {
                windowTracker?.refreshFromFrontmost()
            }
            visibleWindowTracker?.refresh()
            dockTracker?.refresh()
        } else {
            windowTracker?.stop()
            windowTracker = nil
            visibleWindowTracker?.stop()
            visibleWindowTracker = nil
            lastActiveSnapshot = nil
            coordinator?.clearAllSnowStructures()
            coordinator?.handleActiveWindow(nil)
            coordinator?.handleVisibleBackgroundWindows([])
            updatePause(.fullscreen, active: false)
        }
    }

    private func startVisibleWindowTrackerIfNeeded() {
        guard visibleWindowTracker == nil else { return }
        let tracker = VisibleWindowTracker()
        tracker.onChange = { [weak self] snapshots in
            self?.coordinator?.handleVisibleBackgroundWindows(snapshots)
        }
        tracker.onWindowFramesChange = { [weak self] frames in
            guard let self else { return }
            self.coordinator?.handleOnScreenWindowFrames(frames)
            // A focused/transient window can vanish without an AX notification (system
            // dialogs/popups). If the active window token is no longer on screen, re-resolve
            // focus so its snow cap is dropped immediately.
            if let active = self.lastActiveSnapshot,
               active.token.value < (UInt64(1) << 62),
               !frames.keys.contains(active.token) {
                self.windowTracker?.refreshFromFrontmost()
            }
        }
        tracker.onDraggedWindowFrame = { [weak self] token, frame in
            self?.handleDraggedWindowFrame(token: token, frame: frame)
        }
        tracker.onDragEnded = { [weak self] in
            self?.coordinator?.handleDragEnded()
        }
        visibleWindowTracker = tracker
        tracker.start()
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
                self?.visibleWindowTracker?.refresh()
            }
        }
        tracker.pinnedRegistry.onRemove = { [weak self] token in
            Task { @MainActor in
                self?.coordinator?.handlePinnedWindowRemoved(token)
                self?.visibleWindowTracker?.schedulePostAnimationSync()
            }
        }
        tracker.pinnedRegistry.onLateSyncNeeded = { [weak self] in
            Task { @MainActor in
                self?.visibleWindowTracker?.schedulePostAnimationSync()
            }
        }
        tracker.onWindowDisappeared = { [weak self] in
            Task { @MainActor in
                self?.visibleWindowTracker?.schedulePostAnimationSync()
            }
        }
        windowTracker = tracker
        tracker.start()
    }

    private func handleDraggedWindowFrame(token: WindowToken, frame: CGRect) {
        if let active = lastActiveSnapshot, active.token == token {
            lastActiveSnapshot = ActiveWindowSnapshot(token: active.token, frame: frame, bundleIdentifier: active.bundleIdentifier)
        }
        coordinator?.handleDraggedWindowFrame(token: token, frame: frame)
    }

    // MARK: - Active window / fullscreen

    private func handleActiveWindow(_ snapshot: ActiveWindowSnapshot?) {
        // Finder desktop (no normal Finder document window) must never act as an active window:
        // otherwise its full-screen frame would hole out the snow emitter and hide all snowfall.
        var normalized = snapshot
        if let snapshot, snapshot.bundleIdentifier == "com.apple.finder",
           !ActiveWindowTracker.finderHasNormalWindows() {
            normalized = nil
        }
        lastActiveSnapshot = normalized
        coordinator?.handleActiveWindow(normalized)
        evaluateFullscreen(for: normalized)
        visibleWindowTracker?.refresh()
    }

    private func evaluateFullscreen(for snapshot: ActiveWindowSnapshot?) {
        guard let snapshot else {
            updatePause(.fullscreen, active: false)
            return
        }
        // Finder desktop (no normal Finder window) must never arm the fullscreen pause.
        let isFullscreen = ScreenGeometry.isFullscreen(
            windowFrame: snapshot.frame,
            screens: ScreenProvider.currentScreens()
        )
        if snapshot.bundleIdentifier == "com.apple.finder", isFullscreen {
            updatePause(.fullscreen, active: false)
            return
        }
        updatePause(.fullscreen, active: isFullscreen)
    }

    // MARK: - Context menu commands

    private func handlePenguinCommand(_ command: PenguinMenuCommand) {
        switch command {
        case .toggleSnowfall:
            var updated = store.settings
            if updated.snowIntensity > 0.001 {
                lastSnowIntensity = updated.snowIntensity
                updated.snowIntensity = 0
            } else {
                updated.snowIntensity = max(0.55, lastSnowIntensity)
            }
            store.settings = updated
        case .toggleMelting:
            var updated = store.settings
            updated.focusBehavior = updated.focusBehavior == .melt ? .accumulate : .melt
            store.settings = updated
        case .scaleSmall:
            var updated = store.settings
            updated.penguinSize = 40
            store.settings = updated
        case .scaleMedium:
            var updated = store.settings
            updated.penguinSize = 56
            store.settings = updated
        case .scaleLarge:
            var updated = store.settings
            updated.penguinSize = 76
            store.settings = updated
        default:
            coordinator?.triggerPenguinCommand(command)
        }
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
