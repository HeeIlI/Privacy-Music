import SwiftUI

struct PlaybackDiagnosticsView: View {
    @ObservedObject private var metrics = PlaybackDiagnostics.shared
    @AppStorage("phone.offline") private var offline = false
    @State private var cleared = 0

    private func milliseconds(_ value: Double) -> String {
        String(format: "%.0f мс", max(0, value) * 1000)
    }

    /// The highest the mix has taken in this build, red past its limit.
    private var mixMemory: some View {
        let analysis = MixMemory.saved(.analysis), bridge = MixMemory.saved(.bridge)
        let value = analysis == nil && bridge == nil ? "—"
            : T("аналіз +{0} МБ · міст +{1} МБ", analysis ?? 0, bridge ?? 0)
        return LabeledContent(T("Пам'ять міксу"), value: value)
            .foregroundStyle(max(analysis ?? 0, bridge ?? 0) > MixMemory.limit ? Color.red : Color.primary)
    }

    var body: some View {
        Form {
            #if PM_DIAGNOSTICS
            DiagSummarySection().id(cleared)
            DiagSections { cleared += 1 }
            Section {
                LabeledContent(T("Збірка"), value: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")
                mixMemory
                if MusicLibrary.shared.statsUnavailable {
                    LabeledContent(T("Статистика"), value: MusicLibrary.shared.statsFailure ?? "Keychain \(StatsVault.lastKeyStatus)")
                }
            }.phoneRows()
            #else
            Section {
                Toggle("Вимірювати час запуску", isOn: $metrics.enabled).disabled(offline)
                LabeledContent(T("Збірка"), value: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")
                mixMemory
                if MusicLibrary.shared.statsUnavailable {
                    LabeledContent(T("Статистика"), value: MusicLibrary.shared.statsFailure ?? "Keychain \(StatsVault.lastKeyStatus)")
                }
            } footer: {
                Text("Увімкніть і запустіть кілька пісень. Останні 64 успішні старти зберігаються лише в пам’яті, без назв і посилань. Вимкнення стирає виміри.")
            }.phoneRows()
            if let sample = metrics.samples.last {
                Section("Останній запуск · " + sample.source.rawValue) {
                    if let stages = sample.stages {
                        LabeledContent("Ініціалізація та мережа", value: milliseconds(stages.setup))
                        LabeledContent("Запит до каталогу", value: milliseconds(stages.catalog))
                        LabeledContent("Обробка адреси", value: milliseconds(stages.processing))
                        LabeledContent("Очікування доступу", value: milliseconds(stages.wait))
                        LabeledContent(T("Клієнт YouTube"), value: stages.client)
                        LabeledContent(T("Вікно реклами"), value: milliseconds(stages.window))
                    }
                    LabeledContent("Підготовка AVPlayer", value: milliseconds(sample.ready - sample.attach))
                }.phoneRows()
                // The stages of the last start from the network stay visible after later starts from the device.
                if sample.source != .online, let online = metrics.samples.last(where: { $0.source == .online && $0.stages != nil }),
                   let stages = online.stages {
                    Section("Останній онлайн-запуск") {
                        LabeledContent("Ініціалізація та мережа", value: milliseconds(stages.setup))
                        LabeledContent("Запит до каталогу", value: milliseconds(stages.catalog))
                        LabeledContent("Обробка адреси", value: milliseconds(stages.processing))
                        LabeledContent("Очікування доступу", value: milliseconds(stages.wait))
                        LabeledContent("Рух таймера", value: milliseconds(online.progress))
                    }.phoneRows()
                }
                Section {
                    LabeledContent("Готовність", value: milliseconds(sample.ready))
                    LabeledContent("Стан відтворення", value: milliseconds(sample.playing))
                    LabeledContent("Рух таймера", value: milliseconds(sample.progress))
                } header: { Text("Від початку запиту") } footer: { Text("Таймер оновлюється періодично. Момент появи звуку в динаміку не вимірюється.") }.phoneRows()
                ForEach(StartupSample.Source.allCases, id: \.self) { source in
                    let values = metrics.samples.filter { $0.source == source }.map(\.progress)
                    if let median = StartupSample.percentile(values, 0.5),
                       let high = StartupSample.percentile(values, 0.95) {
                        Section(source.rawValue + " · " + String(values.count)) {
                            LabeledContent("Медіана до руху таймера", value: milliseconds(median))
                            LabeledContent("P95", value: milliseconds(high))
                        }.phoneRows()
                    }
                }
                Section { Button("Очистити виміри", role: .destructive) { metrics.reset() } }.phoneRows()
            }
            #endif
        }
        .phoneSurface().navigationTitle(T("Діагностика")).navigationBarTitleDisplayMode(.inline)
    }
}
