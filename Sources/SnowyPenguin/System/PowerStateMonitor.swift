import Foundation
import IOKit.ps
import SnowyPenguinCore

struct PowerSnapshot: Equatable {
    let powerSource: PowerSourceState
    let lowPowerModeEnabled: Bool
    let thermal: ThermalLevel
    let minutesRemaining: Double?

    func energyInput(batterySaverEnabled: Bool) -> EnergyInput {
        EnergyInput(
            batterySaverEnabled: batterySaverEnabled,
            powerSource: powerSource,
            lowPowerModeEnabled: lowPowerModeEnabled,
            thermal: thermal,
            minutesRemaining: minutesRemaining
        )
    }

    var summary: String {
        var parts: [String] = []
        switch powerSource {
        case .battery:
            if let minutes = minutesRemaining {
                parts.append("Акумулятор, ≈\(Int(minutes.rounded())) хв")
            } else {
                parts.append("Акумулятор")
            }
        case .ac:
            parts.append("Живлення від мережі")
        case .unknown:
            parts.append("Живлення невідоме")
        }
        if lowPowerModeEnabled { parts.append("Low Power Mode") }
        switch thermal {
        case .nominal: break
        case .fair: parts.append("Тепло: нормально")
        case .serious: parts.append("Тепло: серйозно")
        case .critical: parts.append("Тепло: критично")
        }
        return parts.joined(separator: " · ")
    }
}

private final class PowerCallbackBox {
    let handler: () -> Void

    init(handler: @escaping () -> Void) {
        self.handler = handler
    }
}

private func powerSourceChangedCallback(_ context: UnsafeMutableRawPointer?) {
    guard let context else { return }
    let box = Unmanaged<PowerCallbackBox>.fromOpaque(context).takeUnretainedValue()
    box.handler()
}

/// Observes power source, Low Power Mode and thermal state without polling.
final class PowerStateMonitor {
    var onChange: ((PowerSnapshot) -> Void)?

    private var runLoopSource: CFRunLoopSource?
    private var callbackBox: PowerCallbackBox?
    private var observers: [NSObjectProtocol] = []
    private var lastSnapshot: PowerSnapshot?
    private var started = false

    func start() {
        guard !started else { return }
        started = true

        let box = PowerCallbackBox { [weak self] in self?.refresh() }
        callbackBox = box

        if let unmanaged = IOPSNotificationCreateRunLoopSource(
            powerSourceChangedCallback,
            Unmanaged.passUnretained(box).toOpaque()
        ) {
            let source = unmanaged.takeRetainedValue()
            runLoopSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }

        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.refresh() })

        observers.append(center.addObserver(
            forName: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in self?.refresh() })

        refresh()
    }

    func stop() {
        guard started else { return }
        started = false
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
            CFRunLoopSourceInvalidate(runLoopSource)
        }
        runLoopSource = nil
        callbackBox = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
    }

    func refresh() {
        let snapshot = Self.readSnapshot()
        guard snapshot != lastSnapshot else { return }
        lastSnapshot = snapshot
        onChange?(snapshot)
    }

    static func readSnapshot() -> PowerSnapshot {
        let processInfo = ProcessInfo.processInfo

        var powerSource: PowerSourceState = .unknown
        var minutes: Double?

        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let unmanagedType = IOPSGetProvidingPowerSourceType(info) {
            let type = unmanagedType.takeUnretainedValue() as String
            if type == "Battery Power" {
                powerSource = .battery
            } else if type == "AC Power" {
                powerSource = .ac
            }
        }

        if powerSource == .battery {
            let estimate = IOPSGetTimeRemainingEstimate()
            if estimate.isFinite, estimate > 0 {
                minutes = estimate
            }
        }

        let thermal: ThermalLevel
        switch processInfo.thermalState {
        case .nominal: thermal = .nominal
        case .fair: thermal = .fair
        case .serious: thermal = .serious
        case .critical: thermal = .critical
        @unknown default: thermal = .nominal
        }

        return PowerSnapshot(
            powerSource: powerSource,
            lowPowerModeEnabled: processInfo.isLowPowerModeEnabled,
            thermal: thermal,
            minutesRemaining: minutes
        )
    }
}
