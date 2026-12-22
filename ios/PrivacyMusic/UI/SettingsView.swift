import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @State private var showEq = false
    @AppStorage(I18n.defaultsKey) private var language = I18n.defaultLanguage
    @AppStorage(LiveActivity.enabledKey) private var liveActivity = true
    @AppStorage(LiveActivity.hideDetailsKey) private var hideDetails = false

    @State private var taste = false
    @State private var restartTaste = false
    @State private var storage: Int?
    @AppStorage("phone.offline") private var offline = false
    var palette = PhonePalette()

    var body: some View {
        if UIDevice.current.userInterfaceIdiom == .phone { phoneSettings }
        else { tabletSettings }
    }

    private var phoneSettings: some View {
        Form {
            Section {
                NavigationLink { AccountView().phoneBack() } label: {
                    HStack(spacing: 14) {
                        ProfileAvatar(id: ProfileStore.shared.active, size: 56)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(ProfileStore.shared.currentName).font(.headline)
                            Text(T("Акаунт")).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 6)
                }
            }.phoneRows()
            Section(T("Оформлення")) {
                NavigationLink { PhoneSettings().phoneBack() } label: {
                    SettingsLabel(T("Кольори, фон і обкладинки"), "paintpalette.fill", .orange)
                }
                NavigationLink { CustomizeView().phoneBack() } label: {
                    SettingsLabel(T("Кастомізація"), "slider.horizontal.3", .purple)
                }
                NavigationLink { LanguageList(language: $language).phoneBack() } label: {
                    LabeledContent {
                        Text(language == "system" ? T("Як у системі")
                             : I18n.languages.first(where: { $0.code == language })?.name ?? language)
                    } label: { SettingsLabel(T("Мова"), "globe", .blue) }
                }
            }.phoneRows()
            Section(T("Музика")) {
                NavigationLink { PlaybackOptions().phoneBack() } label: {
                    SettingsLabel(T("Звук і переходи"), "waveform", .pink)
                }
                Button { showEq = true } label: {
                    HStack {
                        SettingsLabel(T("Еквалайзер"), "slider.vertical.3", .red)
                        Spacer()
                        Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                }
                    // Reads as a row like its neighbours, not as a red action.
                    .foregroundStyle(Color.primary)
                NavigationLink { OfflineMusicView().phoneBack() } label: {
                    LabeledContent {
                        Text(storage.map { sizeText(Int64($0)) } ?? "")
                    } label: { SettingsLabel(T("Офлайн-музика"), "arrow.down.circle.fill", .green) }
                }
            }.phoneRows()
            Section(T("Вміст")) { ContentFilterRow() }.phoneRows()
            Section {
                NavigationLink { DevicesView(backups: true).phoneSurface().phoneBack() } label: {
                    SettingsLabel(T("Синхронізація"), "arrow.triangle.2.circlepath", .teal)
                }
                NavigationLink { PrivacyOptions().phoneBack() } label: {
                    SettingsLabel(offline ? T("Приватний режим увімкнено") : T("Приватність і регіон"), "hand.raised.fill", .blue)
                }
            }.phoneRows()
            Section {
                Button(T("Почати персоналізацію заново")) { restartTaste = true }.foregroundStyle(.primary)
                    .confirmationDialog(T("Почати персоналізацію заново"), isPresented: $restartTaste, titleVisibility: .visible) {
                        Button(T("Почати персоналізацію заново")) { taste = true }
                    } message: { Text(T("Ваші прослуховування не зміняться")) }
            }.phoneRows()
            Section(T("Про застосунок")) {
                LabeledContent("Privacy Music", value: T("Версія {0}", appVersion))
                NavigationLink { PlaybackDiagnosticsView().phoneBack() } label: {
                    SettingsLabel(T("Діагностика"), "stethoscope", .gray)
                }
            }.phoneRows()
        }
        .phoneSurface()
        .navigationTitle(T("Налаштування"))
        .task {
            storage = await Task.detached(priority: .utility) { StorageUsage.measure().values.reduce(0, +) }.value
        }
        .sheet(isPresented: $showEq) { EqualizerSheet().phoneSheet() }
        .fullScreenCover(isPresented: $taste) { PhoneTastePicker().scrollIndicators(.hidden, axes: .vertical) }
    }

    private var tabletSettings: some View {
        Form {
            Section(T("Мова інтерфейсу")) {
                PhoneChoiceRow(title: T("Мова"), selection: $language,
                               options: [("system", T("Як у системі"))] + I18n.languages.map { ($0.code, $0.name) })
            }.phoneRows()
            if UIDevice.current.userInterfaceIdiom != .phone {
                Section {
                    Toggle(T("Показувати під час відтворення"), isOn: $liveActivity)
                    Toggle(T("Приховувати назву й обкладинку"), isOn: $hideDetails)
                        .disabled(!liveActivity)
                } header: {
                    Text(T("Dynamic Island і банер на екрані блокування"))
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(T("Коли приховано, банер показує лише «Privacy Music» без обкладинки. Звичайні кнопки керування на екрані блокування й у Пункті керування все одно показують пісню."))
                        if !LiveActivity.systemAllows {
                            Text(T("iOS зараз забороняє такі банери для цього застосунку. Увімкніть їх у Параметри → Privacy Music."))
                        }
                    }
                }.phoneRows()
                .onChange(of: liveActivity) { _, _ in player.publishState() }
                .onChange(of: hideDetails) { _, _ in player.publishState() }
            } else {
                Section(T("Dynamic Island і банер на екрані блокування")) {
                    Toggle(T("Приховувати назву й обкладинку"), isOn: $hideDetails)
                }.phoneRows()
                .onChange(of: hideDetails) { _, _ in player.publishState() }
            }
            Section(T("Відтворення")) {
                NavigationLink { DevicesView() } label: { Label(T("Пристрої поруч"), systemImage: "laptopcomputer.and.iphone") }
                Button { showEq = true } label: { Label(T("Еквалайзер"), systemImage: "slider.vertical.3") }
                Toggle(isOn: $music.statsOn) { Label(T("Збирати статистику"), systemImage: "chart.bar") }
            }.phoneRows()
            Section(T("Вміст")) { ContentFilterRow() }.phoneRows()
            Section(T("Резервні копії")) {
                NavigationLink {
                    BackupImportView()
                } label: {
                    Label(T("Відновити з файлу"), systemImage: "arrow.down.doc")
                }
            }.phoneRows()
            Section(T("Приватність")) {
                Text(T("Без аналітики, реклами й сервісів Google. Запити йдуть лише до YouTube як гість, без акаунта й cookies. Медіатека, лайки й статистика залишаються на цьому пристрої (або на вашому комп'ютері, якщо ввімкнено «Пристрої поруч»)."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }.phoneRows()
            Section(T("Про застосунок")) {
                LabeledContent("Privacy Music", value: T("Версія {0}", appVersion))
            }.phoneRows()
        }
        .navigationTitle(T("Налаштування")).phonePageTitle()
        .sheet(isPresented: $showEq) { EqualizerSheet().phoneSheet() }
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        return info?["CFBundleShortVersionString"] as? String ?? "?"
    }
}

struct PlaybackOptions: View {
    @AppStorage("phone.classicTabs") private var classicTabs = false
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @AppStorage("phone.heartTarget") private var heartTarget = ""
    @State private var namingPlaylist = false
    @AppStorage("phone.preheat") private var preheat = true
    @AppStorage("phone.quality") private var quality = "auto"
    @AppStorage("phone.queueEnd") private var queueEnd = "similar"
    @AppStorage("phone.trimTail") private var trimTail = true
    @AppStorage("phone.transition") private var duration = 0.0
    @AppStorage("phone.eco") private var eco = false
    @AppStorage("phone.official") private var official = false
    @AppStorage("phone.lyrics.estimate") private var estimated = false
    @AppStorage("phone.lyrics.progressive") private var progressive = false
    @AppStorage("phone.lrclib") private var lrclib = false

    var body: some View {
        Form {
            Section {
                HStack {
                    Toggle(T("Плеєр YouTube для онлайн-пісень"), isOn: $official)
                        .onChange(of: official) { _, _ in player.clearPreloading() }
                    InfoTip(title: T("Плеєр YouTube для онлайн-пісень"),
                            text: T("Відео відкривається у вбудованому плеєрі YouTube і може попросити ввійти."))
                }
            } footer: {
                // Stays visible: data leaves the phone.
                Text(T("YouTube бачить, що ви дивитесь."))
            }.phoneRows()
            Section(T("Відтворення")) {
                PhoneChoiceRow(title: T("Якість звуку"), selection: $quality,
                               options: [("auto", T("Авто")), ("high", T("Висока")), ("low", T("Економна"))])
                    .disabled(official)
                Toggle(T("Швидкий старт"), isOn: $preheat)
                    .onChange(of: preheat) { _, enabled in if !enabled { player.clearPreloading() } }
                    .disabled(official || eco)
                Toggle(isOn: $eco) {
                    HStack(spacing: 0) {
                        Text(T("Енергозбереження"))
                        InfoTip(title: T("Енергозбереження"), text: T("Коли iPhone починає нагріватися або економить заряд, застосунок автоматично вимикає підготовку пісень і спрощує ефекти."))
                    }
                }
            }.phoneRows()
            Section {
                PhoneChoiceRow(title: T("Коли черга закінчилась"), selection: $queueEnd,
                               options: [("similar", T("Схожі пісні")), ("restart", T("Почати спочатку")), ("stop", T("Зупинитись"))])
                .onChange(of: queueEnd) { _, value in
                    player.setQueueEnd(PlayerController.QueueEnd(rawValue: value) ?? .similar)
                }
            }.phoneRows()
            Section {
                // A playlist that no longer exists shows as "Liked songs", which is what the heart does then.
                PhoneChoiceRow(title: T("Сердечко зберігає в"), selection: Binding(
                    get: { music.heartPlaylist(heartTarget)?.id ?? "" }, set: { heartTarget = $0 }),
                               options: [("", T("Вподобані"))] + music.playlists.map { ($0.id, $0.name) })
                Button { namingPlaylist = true } label: {
                    Label(T("Новий плейлист"), systemImage: "plus")
                }
            }.phoneRows()
            Section {
                Toggle(T("Скорочувати тишу в кінці файлів"), isOn: $trimTail)
                LabeledContent("Перехід до", value: duration == 0 ? T("Вимкнено") : String(format: "%.1f с", duration))
                Slider(value: $duration, in: 0...5, step: 0.5).accessibilityLabel("Тривалість переходу")
            } header: {
                HStack {
                    Text(T("Розумні переходи"))
                    Spacer()
                    InfoTip(title: T("Розумні переходи"),
                            text: T("Кінець однієї пісні м'яко перетікає в наступну. Наступна пісня завантажується заздалегідь, тож перемикання миттєве"),
                            privacy: T("Наступна пісня завантажується заздалегідь з YouTube — так само, як і поточна."))
                }
            }.phoneRows()
            Section {
                Toggle(T("Синхронізовані тексти (LRCLIB)"), isOn: $lrclib)
                    .onChange(of: lrclib) { _, _ in Task { await LRCLib.shared.clear() } }
                Toggle("Поступове підсвічування", isOn: $progressive)
                Toggle("Оцінювати час без міток", isOn: $estimated)
            } header: {
                Text("Тексти пісень")
            } footer: {
                Text(T("Вимкнено: тексти лише з YouTube Music. Увімкнено: назва й виконавець надсилаються на lrclib.net"))
            }.phoneRows()
            if #available(iOS 18.0, *), UIDevice.current.userInterfaceIdiom == .phone {
                Section {
                    Toggle(T("Класична навігація"), isOn: $classicTabs)
                }.phoneRows()
            }
            Section {
                // The opt-in startup measurements (Player/PlaybackDiagnostics) had no way in.
                NavigationLink { PlaybackDiagnosticsView().phoneBack() } label: {
                    Label("Діагностика", systemImage: "stethoscope")
                }
                .accessibilityIdentifier("settings.diagnostics")
            }.phoneRows()
        }.phoneSurface().navigationTitle("Звук і переходи").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $namingPlaylist) {
            NameSheet(title: T("Новий плейлист"), confirm: T("Створити")) { name, _ in
                heartTarget = music.createPlaylist(name).id
            }.phoneSheet()
        }
    }
}

struct PrivacyOptions: View {
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @AppStorage("phone.offline") private var offline = false
    @AppStorage("phone.noSearch") private var noSearch = false
    @AppStorage("phone.region") private var region = "global"
    @AppStorage(LiveActivity.hideDetailsKey) private var hidden = false
    @State private var clear = false
    private let regions = ["UA","PL","GB","US","DE","FR","IT","ES","BR","JP","KR","CA","AU","IN","MX","NL","SE","TR","CZ","RO","AT"]

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $offline) {
                    HStack(spacing: 0) {
                        Text(T("Повна приватність"))
                        InfoTip(title: T("Повна приватність"),
                                text: T("Лише файли й кеш на iPhone. Без запитів до YouTube, нових записів історії та збереження черги. Дані треку приховані на екрані блокування. Зв’язок із комп’ютером вимкнеться."),
                                privacy: T("Жодних запитів до YouTube, поки режим увімкнено."))
                    }
                }
                .onChange(of: offline) { _, value in player.changePrivacy(value) }
            }.phoneRows()
            Section {
                Toggle(T("Приховувати назву й обкладинку"), isOn: $hidden)
                    .onChange(of: hidden) { _, _ in player.publishState() }
                Toggle("Не зберігати пошук", isOn: $noSearch)
                Toggle(T("Збирати статистику"), isOn: $music.statsOn)
                PhoneChoiceRow(title: "Регіон каталогу", selection: $region,
                               options: [("global", "Стандартний (США)"), ("device", "З iPhone")]
                                   + regions.map { ($0, Locale.current.localizedString(forRegionCode: $0) ?? $0) })
                .onChange(of: region) { _, _ in
                    player.clearPreloading()
                    Task { await YTMusic.shared.resetVisitor() }
                }
            } footer: { Text("Стандартний регіон не використовує регіон iPhone. У мережі YouTube бачить IP-адресу.") }.phoneRows()
            .disabled(offline)
            Section {
                Button(T("Очистити історію пошуку"), role: .destructive) { music.clearSearches() }
                Button(T("Очистити історію прослуховування"), role: .destructive) { clear = true }
            }.phoneRows()
        }.phoneSurface().navigationTitle(T("Приватність")).phonePageTitle()
        .confirmationDialog(T("Очистити історію прослуховування?"), isPresented: $clear, titleVisibility: .visible) {
            Button(T("Очистити"), role: .destructive) { music.clearHistory() }
        }
    }
}

/// The app language as a plain list with a checkmark, instead of a menu picker.
struct LanguageList: View {
    @Binding var language: String
    var palette = PhonePalette()

    var body: some View {
        List {
            Section {
                row("system", T("Як у системі"))
                ForEach(I18n.languages) { row($0.code, $0.name) }
            }.phoneRows()
        }
        .phoneSurface()
        .navigationTitle(T("Мова")).navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ code: String, _ name: String) -> some View {
        Button { language = code } label: {
            HStack {
                Text(name).foregroundStyle(.primary)
                Spacer()
                if language == code { Image(systemName: "checkmark").font(.body.bold()).foregroundStyle(palette.tint) }
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(language == code ? .isSelected : [])
    }
}

/// A size in the app's own language ("245 МБ", "63,4 ГБ"), never "Zero KB".
func sizeText(_ bytes: Int64) -> String {
    if bytes >= 1_000_000_000 {
        return T("{0} ГБ", (Double(bytes) / 1_000_000_000).formatted(.number.precision(.fractionLength(1))))
    }
    return T("{0} МБ", bytes <= 0 ? 0 : max(1, Int(bytes / 1_000_000)))
}

/// Pick exactly which upcoming songs go on the trip. Starts with the first N ticked.
struct TripPicker: View {
    let songs: [Track]
    @Binding var chosen: Set<String>
    var palette = PhonePalette()

    var body: some View {
        List {
            Section {
                ForEach(songs) { track in
                    let on = chosen.contains(track.id)
                    Button {
                        if on { chosen.remove(track.id) } else { chosen.insert(track.id) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                .font(.title3).foregroundStyle(on ? palette.tint : Color.secondary)
                                .contentTransition(.symbolEffect(.replace))
                            TrackRow(track: track, isCurrent: false)
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            } header: { Text(T("Вибрано: {0}", chosen.count)) }.phoneRows()
        }
        .phoneSurface()
        .navigationTitle(T("Вибрати")).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(chosen.count == songs.count ? T("Очистити") : T("Усе")) {
                    chosen = chosen.count == songs.count ? [] : Set(songs.map(\.id))
                }
            }
        }
    }
}
