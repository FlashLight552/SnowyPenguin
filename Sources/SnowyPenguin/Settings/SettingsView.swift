import SwiftUI
import SnowyPenguinCore

@MainActor
struct SettingsView: View {
    @ObservedObject var store: SettingsStore
    @State private var tokenDraft = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Group {
                    header
                    Divider()
                    if !store.accessibilityTrusted {
                        accessibilityCard
                    }
                }

                snowControls
                snowmanControls
                patternPicker
                focusBehaviorPicker
                penguinControls
                energyControls
                updatesSection

                Divider()

                Group {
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
            }
            .padding(16)
        }
        .frame(width: 380, height: 760)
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
            sliderRow(
                title: "Розмір сніжинок",
                value: $store.settings.snowSize,
                range: SnowSettings.snowSizeRange,
                display: "\(Int((store.settings.snowSize * 100).rounded()))%"
            )
        }
    }

    private var snowmanControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            sliderRow(
                title: "Ліміт сніговиків",
                value: $store.settings.snowmanLimit,
                range: SnowSettings.snowmanLimitRange,
                display: "\(store.settings.snowmanLimitCount)"
            )
            sliderRow(
                title: "Час життя сніговиків",
                value: $store.settings.snowmanLifetime,
                range: SnowSettings.snowmanLifetimeRange,
                display: store.settings.snowmanLifetimeSeconds <= 0
                    ? "без обмежень"
                    : "\(Int(store.settings.snowmanLifetime.rounded())) с"
            )
        }
    }

    private var patternPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Патерни сніжинок")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(store.settings.snowflakePatterns.count) з \(SnowflakePattern.allCases.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Button("Усі") {
                    store.settings.snowflakePatterns = SnowflakePattern.all
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
                .disabled(store.settings.snowflakePatterns.count == SnowflakePattern.allCases.count)
                .help("Увімкнути всі патерни сніжинок")
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 6) {
                ForEach(SnowflakePattern.allCases, id: \.self) { pattern in
                    patternChip(pattern)
                }
            }
            Text("Можна вибрати один патерн, будь-яку комбінацію або всі одразу; хоча б один лишається увімкненим.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func patternChip(_ pattern: SnowflakePattern) -> some View {
        let selected = store.settings.snowflakePatterns.contains(pattern)
        return Button {
            togglePattern(pattern)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: patternSymbol(pattern))
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 14)
                Text(patternTitle(pattern))
                    .font(.caption.weight(selected ? .semibold : .regular))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 12))
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05),
                in: RoundedRectangle(cornerRadius: 7)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .stroke(selected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.10), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .help(patternHint(pattern))
    }

    private func togglePattern(_ pattern: SnowflakePattern) {
        var selection = store.settings.snowflakePatterns
        if selection.contains(pattern) {
            // Keep at least one pattern enabled.
            guard selection.count > 1 else { return }
            selection.remove(pattern)
        } else {
            selection.insert(pattern)
        }
        store.settings.snowflakePatterns = selection
    }

    private func patternSymbol(_ pattern: SnowflakePattern) -> String {
        switch pattern {
        case .round: return "circle.fill"
        case .star: return "star.fill"
        case .crystal: return "snowflake"
        case .hex: return "hexagon"
        case .sparkle: return "sparkles"
        }
    }

    private func patternTitle(_ pattern: SnowflakePattern) -> String {
        switch pattern {
        case .round: return "Круглі"
        case .star: return "Зірочки"
        case .crystal: return "Кристали"
        case .hex: return "Стільники"
        case .sparkle: return "Іскри"
        }
    }

    private func patternHint(_ pattern: SnowflakePattern) -> String {
        switch pattern {
        case .round: return "М’які круглі сніжинки-кульки"
        case .star: return "Шестипроменеві зірочки з м’яким сяйвом"
        case .crystal: return "Деталізовані кристали-дендрити"
        case .hex: return "Порожнисті шестикутні пластинки"
        case .sparkle: return "Чотирипроменеві іскри"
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

    private var updatesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Оновлення")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(store.appVersionLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Toggle(isOn: $store.settings.autoUpdateEnabled) {
                Text("Автоматично оновлювати")
            }
            Text("Перевіряє GitHub Releases під час запуску, після сну та кілька разів на день. Нову версію завантажує, звіряє SHA-256 і встановлює з перезапуском.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 8) {
                Button(store.isUpdateBusy ? "Перевірка…" : "Перевірити оновлення") {
                    store.checkForUpdates()
                }
                .disabled(store.isUpdateBusy)
                Text(store.updateStatusText)
                    .font(.caption)
                    .foregroundStyle(store.updateFailed ? Color.orange : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                SecureField("Токен GitHub (для приватного репо)", text: $tokenDraft)
                    .textFieldStyle(.roundedBorder)
                Button("Зберегти") {
                    store.saveGitHubToken(tokenDraft)
                    tokenDraft = ""
                }
            }
            Text("Необов’язково: потрібен лише для приватного репозиторію, зберігається в Keychain. Порожнє поле + «Зберегти» очищає токен. Також працюють `gh auth login` або змінна SNOWYPENGUIN_GITHUB_TOKEN.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let tokenStatus = store.tokenStatusText {
                Text(tokenStatus)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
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
