import AppKit
import CryptoKit
import Foundation
import SnowyPenguinCore

enum UpdateStatus: Equatable {
    case idle
    case checking
    case upToDate(version: String)
    case downloading(version: String)
    case installing(version: String)
    case failed(String)

    var isBusy: Bool {
        switch self {
        case .checking, .downloading, .installing:
            return true
        default:
            return false
        }
    }

    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }

    var message: String {
        switch self {
        case .idle:
            return "Оновлення: очікує перевірки"
        case .checking:
            return "Перевірка оновлень…"
        case .upToDate(let version):
            return "Версія \(version) — оновлень немає"
        case .downloading(let version):
            return "Завантаження оновлення \(version)…"
        case .installing(let version):
            return "Встановлення \(version) і перезапуск…"
        case .failed(let message):
            return "Помилка оновлення: \(message)"
        }
    }
}

/// Checks GitHub Releases for the private `FlashLight552/SnowyPenguin` repository, downloads the
/// next `SnowyPenguin-macOS.zip`, verifies its SHA-256, swaps the app bundle and relaunches.
///
/// The periodic timer is only for release checks (every 3 hours with a 15-minute tolerance);
/// it is unrelated to the zero-polling window tracking and does no work while auto-update is off.
@MainActor
final class UpdateController {
    var onStatusChange: ((UpdateStatus) -> Void)?

    var autoUpdateEnabled: Bool {
        didSet {
            guard oldValue != autoUpdateEnabled else { return }
            if autoUpdateEnabled {
                autoCheckIfNeeded()
            } else if !status.isBusy {
                setStatus(.idle)
            }
        }
    }

    private let currentVersionString: String
    private let currentVersion: SemanticVersion
    private let client = GitHubReleaseClient(owner: "FlashLight552", repo: "SnowyPenguin")

    private let minimumAutoCheckInterval: TimeInterval = 15 * 60
    private let periodicCheckInterval: TimeInterval = 3 * 60 * 60
    private var lastCheckAttempt: Date?
    private var timer: Timer?
    private var checkTask: Task<Void, Never>?
    private var hasStarted = false

    private(set) var status: UpdateStatus = .idle {
        didSet {
            if status != oldValue {
                onStatusChange?(status)
            }
        }
    }

    init(autoUpdateEnabled: Bool) {
        self.autoUpdateEnabled = autoUpdateEnabled
        let versionString = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
        self.currentVersionString = versionString
        self.currentVersion = SemanticVersion(versionString) ?? SemanticVersion(major: 0, minor: 0, patch: 0)
    }

    var appVersionLabel: String {
        "v\(currentVersionString)"
    }

    // MARK: - Lifecycle

    func start() {
        guard !hasStarted else { return }
        hasStarted = true

        let timer = Timer(timeInterval: periodicCheckInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.autoCheckIfNeeded()
            }
        }
        timer.tolerance = 15 * 60
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        // One-shot launch check after the app settles. No busy loop, no immediate network work.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            self?.autoCheckIfNeeded()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        checkTask?.cancel()
        checkTask = nil
        hasStarted = false
    }

    /// Event-driven automatic check (launch, wake, popover open, periodic timer).
    /// Throttled so repeated triggers do not hammer the GitHub API.
    func autoCheckIfNeeded() {
        guard autoUpdateEnabled else { return }
        if let lastCheckAttempt, Date().timeIntervalSince(lastCheckAttempt) < minimumAutoCheckInterval {
            return
        }
        checkForUpdates(userInitiated: false)
    }

    /// Manual checks ignore `autoUpdateEnabled`: the user explicitly asked to update now.
    func checkForUpdates(userInitiated: Bool) {
        guard !status.isBusy else { return }
        if !userInitiated && !autoUpdateEnabled { return }

        lastCheckAttempt = Date()
        setStatus(.checking)

        checkTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                // Keychain / `gh auth token` lookup can block briefly; do it off the main actor.
                let token = await Task.detached(priority: .utility) {
                    GitHubTokenStore.resolveToken()
                }.value

                let release = try await self.client.latestRelease(token: token)
                guard release.version > self.currentVersion else {
                    self.setStatus(.upToDate(version: self.currentVersionString))
                    return
                }
                try await self.downloadAndInstall(release: release, token: token)
            } catch is CancellationError {
                self.setStatus(.idle)
            } catch {
                self.setStatus(.failed(error.localizedDescription))
            }
        }
    }

    // MARK: - Download / verify / install

    private func downloadAndInstall(release: UpdateRelease, token: String?) async throws {
        let versionText = release.version.description

        setStatus(.downloading(version: versionText))
        let zipData = try await client.download(url: release.zipURL, token: token)
        guard let checksumURL = release.checksumURL else {
            throw UpdateError.checksumMissing
        }
        let checksumData = try await client.download(url: checksumURL, token: token)
        let actualDigest = SHA256.hash(data: zipData).map { String(format: "%02x", $0) }.joined()
        guard
            let checksumText = String(data: checksumData, encoding: .utf8),
            let expectedDigest = GitHubReleaseClient.parseChecksum(checksumText)
        else {
            throw UpdateError.checksumInvalid(expected: "невідомий формат", actual: actualDigest)
        }
        guard actualDigest == expectedDigest else {
            throw UpdateError.checksumInvalid(expected: expectedDigest, actual: actualDigest)
        }

        let fileManager = FileManager.default
        let staging = fileManager.temporaryDirectory
            .appendingPathComponent("SnowyPenguinUpdate-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)

        do {
            let zipURL = staging.appendingPathComponent("update.zip")
            try zipData.write(to: zipURL, options: .atomic)

            let extractDirectory = staging.appendingPathComponent("extracted", isDirectory: true)
            try fileManager.createDirectory(at: extractDirectory, withIntermediateDirectories: true)
            try runProcess("/usr/bin/ditto", arguments: ["-x", "-k", zipURL.path, extractDirectory.path])

            let extractedApp = extractDirectory.appendingPathComponent("SnowyPenguin.app", isDirectory: true)
            let executable = extractedApp.appendingPathComponent("Contents/MacOS/SnowyPenguin")
            guard fileManager.isExecutableFile(atPath: executable.path) else {
                throw UpdateError.notAnAppBundle
            }

            // Never install an archive that claims to be a different app or version than the release.
            guard let newBundle = Bundle(url: extractedApp) else {
                throw UpdateError.notAnAppBundle
            }
            if let currentID = Bundle.main.bundleIdentifier, let newID = newBundle.bundleIdentifier, currentID != newID {
                throw UpdateError.invalidBundle("ідентифікатор бандла \(newID) не збігається з \(currentID).")
            }
            let newVersionString = newBundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
            guard SemanticVersion(newVersionString) == release.version else {
                throw UpdateError.invalidBundle("версія всередині пакунка (\(newVersionString)) не збігається з релізом \(versionText).")
            }

            let currentApp = Bundle.main.bundleURL
            guard currentApp.pathExtension.lowercased() == "app" else {
                throw UpdateError.installationFailed("Застосунок запущено не з .app-бандла; оновлення неможливе.")
            }
            if currentApp.path.contains("/AppTranslocation/") {
                throw UpdateError.installationFailed("Застосунок запущено з тимчасової локації (App Translocation). Перемістіть його до Applications і повторіть.")
            }
            let parentDirectory = currentApp.deletingLastPathComponent()
            guard fileManager.isWritableFile(atPath: parentDirectory.path) else {
                throw UpdateError.installationFailed("Немає прав на запис у теку \(parentDirectory.path).")
            }

            setStatus(.installing(version: versionText))

            let helperURL = staging.appendingPathComponent("update_helper.sh")
            let backupURL = parentDirectory.appendingPathComponent(".SnowyPenguin.old-\(UUID().uuidString)")
            let logURL = staging.appendingPathComponent("update.log")
            try Self.helperScript.write(to: helperURL, atomically: true, encoding: .utf8)
            try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helperURL.path)

            // `nohup` detaches the helper from our process; it waits for this PID to exit,
            // swaps the bundles, reopens the updated app and cleans up the backup.
            let helper = Process()
            helper.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
            helper.arguments = [
                "/bin/sh",
                helperURL.path,
                String(ProcessInfo.processInfo.processIdentifier),
                currentApp.path,
                extractedApp.path,
                backupURL.path,
                logURL.path
            ]
            helper.standardInput = FileHandle.nullDevice
            helper.standardOutput = FileHandle.nullDevice
            helper.standardError = FileHandle.nullDevice
            do {
                try helper.run()
            } catch {
                throw UpdateError.installationFailed("Не вдалося запустити помічник оновлення: \(error.localizedDescription)")
            }

            // Let the helper enter its wait loop, then quit; the helper relaunches the new bundle.
            try? await Task.sleep(nanoseconds: 350_000_000)
            NSApp.terminate(nil)
        } catch {
            try? fileManager.removeItem(at: staging)
            throw error
        }
    }

    private func runProcess(_ executable: String, arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw UpdateError.installationFailed("Не вдалося запустити \(executable): \(error.localizedDescription)")
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw UpdateError.installationFailed("\(executable) завершився з кодом \(process.terminationStatus).")
        }
    }

    private func setStatus(_ newStatus: UpdateStatus) {
        status = newStatus
    }

    private static let helperScript = """
    #!/bin/sh
    PARENT_PID="$1"
    APP="$2"
    NEW_APP="$3"
    BACKUP="$4"
    LOG="$5"
    exec >>"$LOG" 2>&1
    echo "SnowyPenguin updater helper started: $(date)"

    i=0
    while kill -0 "$PARENT_PID" 2>/dev/null && [ "$i" -lt 300 ]; do
      sleep 0.1
      i=$((i + 1))
    done
    sleep 0.4

    if [ ! -d "$NEW_APP" ]; then
      echo "New app bundle is missing: $NEW_APP"
      /usr/bin/open "$APP"
      exit 1
    fi

    rm -rf "$BACKUP"
    if /bin/mv "$APP" "$BACKUP"; then
      if /bin/mv "$NEW_APP" "$APP"; then
        /usr/bin/xattr -dr com.apple.quarantine "$APP" >/dev/null 2>&1 || true
        /usr/bin/open "$APP"
        /bin/rm -rf "$BACKUP"
        echo "Update installed successfully"
        exit 0
      else
        echo "Failed to move new app into place; restoring backup"
        /bin/mv "$BACKUP" "$APP"
        /usr/bin/open "$APP"
        exit 2
      fi
    else
      echo "Failed to move old app aside"
      /usr/bin/open "$APP"
      exit 3
    fi
    """
}
