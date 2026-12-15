import AppKit
import Combine
import Foundation
import SnowyPenguinCore

/// Observable settings + read-only status for the SwiftUI popover. Persists to UserDefaults.
@MainActor
final class SettingsStore: ObservableObject {
    @Published var settings: SnowSettings {
        didSet {
            let clamped = settings.clamped()
            if clamped != settings {
                settings = clamped
                return
            }
            persist()
            onChange?(settings)
        }
    }

    @Published private(set) var accessibilityTrusted = false
    @Published private(set) var isPaused = true
    @Published private(set) var pauseSummary = "Пауза"
    @Published private(set) var energySummary = "Живлення від мережі"
    @Published private(set) var energyMode: EnergyMode = .normal
    @Published private(set) var totalStructures = 0
    @Published private(set) var snowmanCount = 0
    @Published private(set) var isUpdateBusy = false
    @Published private(set) var updateFailed = false
    @Published private(set) var updateStatusText = "Оновлення: очікує перевірки"
    @Published private(set) var tokenStatusText: String?

    var onChange: ((SnowSettings) -> Void)?
    var onClearSnowmen: (() -> Void)?
    var onRequestAccessibility: (() -> Void)?
    var onRefreshStatus: (() -> Void)?
    var onCheckForUpdates: (() -> Void)?
    var onSaveGitHubToken: ((String) -> Void)?

    private let defaults: UserDefaults
    private static let storageKey = "SnowyPenguin.settings.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(SnowSettings.self, from: data) {
            self.settings = decoded.clamped()
        } else {
            self.settings = SnowSettings()
        }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    // MARK: - UI actions

    func clearAllSnowmen() {
        onClearSnowmen?()
    }

    func requestAccessibility() {
        onRequestAccessibility?()
    }

    func refreshStatus() {
        onRefreshStatus?()
    }

    func checkForUpdates() {
        onCheckForUpdates?()
    }

    func saveGitHubToken(_ token: String) {
        onSaveGitHubToken?(token)
    }

    func quit() {
        NSApp.terminate(nil)
    }

    var appVersionLabel: String {
        if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String, !version.isEmpty {
            return "v\(version)"
        }
        return "dev"
    }

    // MARK: - Status updates from AppDelegate

    func setAccessibilityTrusted(_ trusted: Bool) {
        if accessibilityTrusted != trusted {
            accessibilityTrusted = trusted
        }
    }

    func setPause(summary: String, paused: Bool) {
        if pauseSummary != summary { pauseSummary = summary }
        if isPaused != paused { isPaused = paused }
    }

    func setEnergy(summary: String, mode: EnergyMode) {
        if energySummary != summary { energySummary = summary }
        if energyMode != mode { energyMode = mode }
    }

    func setStructureCounts(total: Int, snowmen: Int) {
        if totalStructures != total { totalStructures = total }
        if snowmanCount != snowmen { snowmanCount = snowmen }
    }

    func setUpdateStatus(text: String, busy: Bool, failed: Bool) {
        if updateStatusText != text { updateStatusText = text }
        if isUpdateBusy != busy { isUpdateBusy = busy }
        if updateFailed != failed { updateFailed = failed }
    }

    func setTokenStatus(_ text: String?) {
        if tokenStatusText != text { tokenStatusText = text }
    }

    var energyModeLabel: String {
        switch energyMode {
        case .normal: return "Звичайний режим"
        case .eco: return "Економія заряду"
        case .pausedThermal: return "Пауза через перегрів"
        }
    }
}
