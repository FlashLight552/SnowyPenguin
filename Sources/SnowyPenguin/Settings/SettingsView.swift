import SwiftUI
import SnowyPenguinCore

@MainActor
struct SettingsView: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()

            if !store.accessibilityTrusted {
                accessibilityCard
            }

            snowControls
            focusBehaviorPicker
            penguinControls
            energyControls

            Divider()

            Button(role: .destructive) {
                store.clearAllSnowmen()
            } label: {
                HStack {
                    Image(systemName: "trash")
                    Text("Прибрати всіх сніговиків")
                    Spacer()
                    if store.totalStructures > 0 {
                        Text("\(store.totalStructures)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .disabled(store.totalStructures == 0)

            Divider()
            statusFooter
        }
        .padding(16)
        .frame(width: 360)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "snowflake")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.cyan)
            VStack(alignment: .leading, spacing: 2) {
                Text("SnowyPenguin")
                    .font(.headline)
                Text("Сніг, замети, сніговики та пінгвін")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Circle()
                .fill(store.isPaused ? Color.orange : Color.green)
                .frame(width: 8, height: 8)
                .help(store.pauseSummary)
        }
    }

    private var accessibilityCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Потрібен дозвіл Accessibility", systemImage: "lock.shield")
                .font(.subheadline.weight(.semibold))
            Text("Він потрібен, щоб відстежувати лише активне вікно через AXObserver. Без дозволу сніг і пінгвін залишаються на паузі.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Відкрити Accessibility…") {
                    store.requestAccessibility()
                }
                .buttonStyle(.borderedProminent)
                Button("Перевірити") {
                    store.refreshStatus()
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    private var snowControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            sliderRow(
                title: "Інтенсивність снігу",
                value: $store.settings.snowIntensity,
                range: SnowSettings.snowIntensityRange,
                display: "\(Int((store.settings.snowIntensity * 100).rounded()))%"
            )
            sliderRow(
                title: "Швидкість заметів",
                value: $store.settings.capSpeed,
                range: SnowSettings.capSpeedRange,
                display: String(format: "×%.1f", store.settings.capSpeed)
            )
        }
    }

    private var focusBehaviorPicker: some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker("Поведінка снігу при фокусі вікна", selection: $store.settings.focusBehavior) {
                ForEach(FocusSnowBehavior.allCases, id: \.self) { behavior in
                    Text(focusLabel(behavior)).tag(behavior)
                }
            }
            .pickerStyle(.menu)
            Text(focusHint(store.settings.focusBehavior))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var penguinControls: some View {
        sliderRow(
            title: "Розмір пінгвіна",
            value: $store.settings.penguinSize,
            range: SnowSettings.penguinSizeRange,
            display: "\(Int(store.settings.penguinSize.rounded())) pt"
        )
    }

    private var energyControls: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: $store.settings.batterySaverEnabled) {
                Text("Режим економії заряду")
            }
            Text("На акумуляторі, у Low Power Mode або за малої оцінки часу роботи: рідший сніг, 12 FPS у спокої, повільніший пінгвін. 60 FPS лишається лише під час взаємодій.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var statusFooter: some View {
        VStack(alignment: .leading, spacing: 5) {
            statusLine(icon: store.accessibilityTrusted ? "checkmark.shield" : "exclamationmark.shield",
                       text: store.accessibilityTrusted ? "Accessibility: дозвіл надано" : "Accessibility: немає дозволу",
                       color: store.accessibilityTrusted ? .green : .orange)
            statusLine(icon: store.isPaused ? "pause.circle" : "play.circle",
                       text: store.pauseSummary,
                       color: store.isPaused ? .orange : .green)
            statusLine(icon: "battery.50percent", text: store.energySummary, color: .secondary)
            statusLine(icon: "leaf", text: store.energyModeLabel, color: store.energyMode == .normal ? .secondary : .green)

            HStack {
                Spacer()
                Button("Вийти") {
                    store.quit()
                }
                .keyboardShortcut("q", modifiers: .command)
            }
            .padding(.top, 2)
        }
    }

    private func sliderRow(title: String, value: Binding<Double>, range: ClosedRange<Double>, display: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(display)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range)
        }
    }

    private func statusLine(icon: String, text: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .frame(width: 16)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }

    private func focusLabel(_ behavior: FocusSnowBehavior) -> String {
        switch behavior {
        case .accumulate: return "Замет росте (сніг за вікном)"
        case .melt: return "Замет тане"
        case .bare: return "Без замету"
        }
    }

    private func focusHint(_ behavior: FocusSnowBehavior) -> String {
        switch behavior {
        case .accumulate:
            return "Сніг падає за активним вікном, а на його верхній грані росте замет, який можна скочувати."
        case .melt:
            return "Дірка під активним вікном лишається, але замет на ньому тане й не накопичується."
        case .bare:
            return "Активне вікно завжди без замету. Пінгвін патрулює його грань і Dock."
        }
    }
}
