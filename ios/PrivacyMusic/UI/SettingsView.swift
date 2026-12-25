import SwiftUI

struct SettingsView: View {
    private var player: PlayerController { PlayerController.shared! } // no state read here: not observed
    @EnvironmentObject private var music: MusicLibrary
    @State private var showEq = false
    @AppStorage(I18n.defaultsKey) private var language = I18n.defaultLanguage
    @AppStorage(LiveActivity.enabledKey) private var liveActivity = true
    @AppStorage(LiveActivity.hideDetailsKey) private var hideDetails = false

    @State private var query = ""
    @State private var storage: Int?
    @AppStorage("phone.offline") private var offline = false
    var palette = PhonePalette()

    var body: some View {
        if UIDevice.current.userInterfaceIdiom == .phone { phoneSettings }
        else { tabletSettings }
    }

    private var phoneSettings: some View {
        PhonePage(title: T("Налаштування")) {
            searchField
            if query.trimmingCharacters(in: .whitespaces).isEmpty { sections } else { results }
        }
        .task {
            storage = await Task.detached(priority: .utility) { StorageUsage.measure().values.reduce(0, +) }.value
        }
    }

    private var searchField: some View {
        HStack(spacing: PD.tight) {
            Image(systemName: "magnifyingglass").foregroundStyle(palette.secondaryText).accessibilityHidden(true)
            TextField(T("Пошук у налаштуваннях"), text: $query)
                .autocorrectionDisabled().submitLabel(.search)
                .accessibilityIdentifier("settings.search")
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(palette.secondaryText)
                        .frame(width: PD.hit, height: PD.hit)
                }
                .buttonStyle(.plain).accessibilityLabel(T("Очистити"))
            }
        }
        .padding(.leading, 16).padding(.trailing, query.isEmpty ? 16 : 0)
        .frame(minHeight: PD.hit)
        .phoneGlass(radius: PD.panelRadius, minTint: 0.4)
    }

    @ViewBuilder private var sections: some View {
        PhoneCard {
            NavigationLink { AccountView().phoneBack() } label: {
                HStack(spacing: 14) {
                    ProfileAvatar(id: ProfileStore.shared.active, size: 56)
                    VStack(alignment: .leading, spacing: 3) { // optical: name and its note
                        Text(ProfileStore.shared.currentName).font(.headline)
                        Text(T("Акаунт")).font(.subheadline).foregroundStyle(palette.secondaryText)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary).opacity(0.6).accessibilityHidden(true)
                }
                .padding(16)
                .contentShape(Rectangle())
            }
            .buttonStyle(PhoneRowStyle())
        }
        PhoneCard(title: T("Слухання")) {
            link(.sound)
            PhoneDivider(icon: true)
            link(.playback)
            PhoneDivider(icon: true)
            link(.lyrics)
        }
        PhoneCard(title: T("Вигляд")) {
            link(.appearance)
            PhoneDivider(icon: true)
            link(.home)
            PhoneDivider(icon: true)
            link(.language)
        }
        PhoneCard(title: T("Музика і дані")) {
            link(.offline)
            PhoneDivider(icon: true)
            link(.recommendations)
            PhoneDivider(icon: true)
            link(.computer)
        }
        PhoneCard { link(.privacy) }
        PhoneCard { link(.about) }
    }

    @ViewBuilder private var results: some View {
        let found = SettingsIndex.search(query)
        if found.isEmpty {
            Text(T("Нічого не знайдено")).foregroundStyle(palette.secondaryText).frame(maxWidth: .infinity, minHeight: 88)
        } else {
            PhoneCard {
                ForEach(found.indices, id: \.self) { i in
                    if i > 0 { PhoneDivider(icon: true) }
                    link(found[i])
                }
            }
        }
    }

    private func link(_ page: SettingsPage) -> some View {
        let value: String?
        switch page {
        case .language:
            value = language == "system" ? T("Як у системі")
                : I18n.languages.first(where: { $0.code == language })?.name ?? language
        case .offline: value = storage.map { sizeText(Int64($0)) }
        case .about: value = appVersion
        default: value = nil
        }
        let subtitle = page == .privacy && offline ? T("Приватний режим увімкнено") : page.subtitle
        return PhoneLinkRow(title: page.title, glyph: page.glyph, subtitle: subtitle, value: value) {
            destination(page)
        }
        .accessibilityIdentifier("settings.\(String(describing: page))")
    }

    @ViewBuilder private func destination(_ page: SettingsPage) -> some View {
        switch page {
        case .sound: SoundOptions()
        case .playback: PlaybackOptions()
        case .lyrics: LyricsOptions()
        case .appearance: CustomizeView()
        case .home: HomeOptions()
        case .language: LanguageList(language: $language)
        case .offline: OfflineMusicView()
        case .recommendations: RecommendationOptions()
        case .computer: DevicesView(backups: true)
        case .privacy: PrivacyOptions()
        case .about: AboutOptions()
        }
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
                NavigationLink { PrivacyServicesView() } label: {
                    Label(T("Що бачать інші сервіси"), systemImage: "hand.raised")
                }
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

/// The screens of Settings, in the order and groups of the main list.
enum SettingsPage: CaseIterable {
    case sound, playback, lyrics, appearance, home, language, offline, recommendations, computer, privacy, about

    var title: String {
        switch self {
        case .sound: return T("Звук і якість")
        case .playback: return T("Відтворення")
        case .lyrics: return T("Тексти пісень")
        case .appearance: return T("Оформлення")
        case .home: return T("Головна")
        case .language: return T("Мова")
        case .offline: return T("Офлайн і дані")
        case .recommendations: return T("Рекомендації")
        case .computer: return T("Комп'ютер і копії")
        case .privacy: return T("Приватність")
        case .about: return T("Про застосунок")
        }
    }

    /// What is inside, so a setting is found without opening every screen.
    var subtitle: String? {
        switch self {
        case .sound: return T("Якість і еквалайзер")
        case .playback: return T("Переходи, черга, таймер сну")
        case .lyrics: return T("Джерела й підсвічування")
        case .appearance: return T("Теми, плеєр, іконка")
        case .home: return T("Розділи й стартова вкладка")
        case .offline: return T("Завантаження й кеш")
        case .recommendations: return T("Не цікавить, фільтри, регіон")
        case .computer: return T("Синхронізація й резервні копії")
        case .privacy: return T("Історія, статистика, екран блокування")
        case .language, .about: return nil
        }
    }

    var glyph: PhoneGlyph {
        switch self {
        case .sound: return .sound
        case .playback: return .play
        case .lyrics: return .lyrics
        case .appearance: return .palette
        case .home: return .home
        case .language: return .globe
        case .offline: return .offline
        case .recommendations: return .spark
        case .computer: return .devices
        case .privacy: return .shield
        case .about: return .about
        }
    }

    /// Names of the settings on the screen, for the search.
    var items: [String] {
        switch self {
        case .sound: return [T("Якість у Wi‑Fi"), T("Якість у мобільній мережі"), T("Якість завантажень"), T("Еквалайзер")]
        case .playback: return [T("Плавний перехід"), T("Мікс переходів"), T("Стиль переходів"), T("Без пауз в альбомах"), T("Скорочувати тишу в кінці файлів"), T("Коли черга закінчилась"),
                                T("Сердечко зберігає в"), T("Таймер сну"), T("Енергозбереження"),
                                T("Менше повторів у перемішуванні"), T("Продовжувати з того місця"), T("Плавно стишувати в кінці"),
                                T("Плеєр YouTube для онлайн-пісень")]
        case .lyrics: return [T("Синхронізовані тексти (LRCLIB)"), T("Відкривати текст автоматично"), T("Поступове підсвічування"), T("Оцінювати час без міток"),
                              T("Переклад тексту")]
        case .appearance: return [T("Теми й кольори"), T("Фон плеєра"), T("Форма обкладинки"), T("Розмір тексту пісні"),
                                  T("Іконка застосунку"), T("Класична навігація"), T("Тактильний відгук"), T("Сніг")]
        case .home: return [T("Змінити Головну"), T("Плитки"), T("Розділи"), T("Стартова вкладка")]
        case .language: return [T("Мова інтерфейсу")]
        case .offline: return [T("Офлайн-музика"), T("Кеш"), T("Завантажувати наперед"), T("Завантажувати вподобані"),
                               T("Завантажувати через мобільну мережу"), T("Економити мобільні дані"),
                               T("Звільнити місце")]
        case .recommendations: return [T("Без російської музики"), T("Регіон каталогу"), T("Не цікавить"),
                                       T("Почати персоналізацію заново")]
        case .computer: return [T("Комп'ютер"), T("Резервні копії")]
        case .privacy: return [T("Що бачать інші сервіси"), T("Приватний сеанс"), T("Повна приватність"), T("Приховувати назву й обкладинку"), T("Не зберігати пошук"),
                               T("Збирати статистику"), T("Очистити історію прослуховування")]
        case .about: return [T("Ліцензії відкритого коду"), T("Діагностика")]
        }
    }
}

enum SettingsIndex {
    static func search(_ query: String) -> [SettingsPage] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return [] }
        return SettingsPage.allCases.filter { page in
            ([page.title, page.subtitle ?? ""] + page.items).contains { $0.localizedStandardContains(needle) }
        }
    }
}

struct SoundOptions: View {
    @AppStorage(StreamQuality.wifiKey) private var wifi = ""
    @AppStorage(StreamQuality.cellKey) private var cell = ""
    @AppStorage(StreamQuality.downloadKey) private var download = ""
    @AppStorage("phone.official") private var official = false
    private var player: PlayerController { PlayerController.shared! } // no state read here: not observed
    @State private var showEq = false

    /// An unset choice shows what it follows.
    private func choice(_ key: String, _ stored: Binding<String>) -> Binding<String> {
        Binding(get: { stored.wrappedValue.isEmpty ? StreamQuality.value(key) : stored.wrappedValue },
                set: { stored.wrappedValue = $0; player.clearPreloading() })
    }

    private var options: [PhoneOption<String>] {
        [PhoneOption("auto", T("Авто")), PhoneOption("high", T("Висока")), PhoneOption("low", T("Економна"))]
    }

    var body: some View {
        PhonePage(title: T("Звук і якість")) {
            PhoneCard {
                PhoneChoiceLine(title: T("Якість у Wi‑Fi"), selection: choice(StreamQuality.wifiKey, $wifi), options: options)
                    .disabled(official)
                PhoneDivider()
                PhoneChoiceLine(title: T("Якість у мобільній мережі"), selection: choice(StreamQuality.cellKey, $cell),
                                options: options)
                    .disabled(official)
                PhoneDivider()
                PhoneChoiceLine(title: T("Якість завантажень"), selection: choice(StreamQuality.downloadKey, $download),
                                options: options)
                PhoneDivider()
                Button { showEq = true } label: { PhoneRow(T("Еквалайзер"), chevron: true) }
                    .buttonStyle(PhoneRowStyle())
            }
        }
        .sheet(isPresented: $showEq) { EqualizerSheet().phoneSheet() }
    }
}

struct PlaybackOptions: View {
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @AppStorage("phone.heartTarget") private var heartTarget = ""
    @State private var namingPlaylist = false
    @AppStorage("phone.instant") private var instant = true
    @AppStorage("phone.queueEnd") private var queueEnd = "similar"
    @AppStorage("phone.trimTail") private var trimTail = true
    @AppStorage("phone.gapless") private var gapless = true
    @AppStorage("phone.transition") private var duration = 0.0
    @AppStorage(MixSettings.onKey) private var mix = false
    @State private var mixSheet = false
    @AppStorage("phone.eco") private var eco = false
    @AppStorage("phone.official") private var official = false
    @AppStorage(ShuffleSpread.key) private var spread = true
    @AppStorage(Resume.key) private var resume = true
    @AppStorage(SleepFade.key) private var sleepFade = true
    var palette = PhonePalette()

    /// A switch with its «і».
    private func explained(_ title: String, _ text: String, _ isOn: Binding<Bool>) -> some View {
        PhoneRow(title) {
            InfoTip(title: title, text: text)
            Toggle(title, isOn: isOn).labelsHidden().tint(palette.switchTint)
        }
    }

    var body: some View {
        PhonePage(title: T("Відтворення")) {
            PhoneCard(title: T("Переходи")) {
                PhoneRow(T("Плавний перехід"), value: duration == 0 ? T("Вимкнено") : T("{0} с", duration.formatted()))
                Slider(value: $duration, in: 0...12, step: 0.5)
                    .tint(palette.tint)
                    .padding(.horizontal, 16).padding(.bottom, PD.gap)
                    .accessibilityLabel(T("Плавний перехід"))
                PhoneDivider()
                // The same sheet as in the player's «•••»: one place for everything about the mix.
                Button { mixSheet = true } label: {
                    PhoneRow(T("Мікс переходів"), value: mix ? nil : T("Вимкнено"), chevron: true)
                }
                .buttonStyle(PhoneRowStyle())
                PhoneDivider()
                PhoneToggleRow(title: T("Без пауз в альбомах"), isOn: $gapless,
                               tip: InfoTip(title: T("Без пауз в альбомах"),
                                            text: T("Пісні одного альбому йдуть без плавного переходу")))
                PhoneDivider()
                PhoneToggleRow(title: T("Скорочувати тишу в кінці файлів"), isOn: $trimTail)
            }
            PhoneCard(title: T("Черга")) {
                PhoneChoiceLine(title: T("Коли черга закінчилась"), selection: $queueEnd,
                                options: [PhoneOption("similar", T("Схожі пісні")), PhoneOption("restart", T("Почати спочатку")),
                                          PhoneOption("stop", T("Зупинитись"))])
                PhoneDivider()
                explained(T("Менше повторів у перемішуванні"),
                          T("Виконавець не повторюється в чотирьох піснях поспіль, а щойно прослухане грає пізніше."), $spread)
                PhoneDivider()
                explained(T("Продовжувати з того місця"),
                          T("Після перезапуску черга й місце в пісні чекають на паузі."), $resume)
                PhoneDivider()
                // A playlist that no longer exists shows as "Liked songs", which is what the heart does then.
                PhoneChoiceLine(title: T("Сердечко зберігає в"), selection: Binding(
                    get: { music.heartPlaylist(heartTarget)?.id ?? "" }, set: { heartTarget = $0 }),
                                options: [PhoneOption("", T("Вподобані"))] + music.playlists.map { PhoneOption($0.id, $0.name) })
                PhoneDivider()
                Button { namingPlaylist = true } label: { PhoneRow(T("Новий плейлист"), chevron: true) }
                    .buttonStyle(PhoneRowStyle())
                PhoneDivider()
                PhoneChoiceLine(title: T("Таймер сну"), selection: Binding(
                    get: { player.sleepAfterSong ? -1 : player.sleepMinutes },
                    set: { if $0 < 0 { player.stopAfterSong() } else { player.setSleepTimer($0) } }),
                                options: [PhoneOption(0, T("Вимкнено"))] + [15, 30, 45, 60, 90].map { PhoneOption($0, T("{0} хв", $0)) }
                                    + [PhoneOption(-1, T("До кінця пісні"))],
                                text: player.sleepAfterSong ? T("До кінця пісні")
                                    : (player.sleepMinutes > 0 ? T("{0} хв", player.sleepMinutes) : nil))
                PhoneDivider()
                explained(T("Плавно стишувати в кінці"),
                          T("Перед паузою за таймером гучність поступово спадає."), $sleepFade)
            }
            PhoneCard(title: T("Заряд і трафік")) {
                PhoneToggleRow(title: T("Миттєвий старт"), isOn: $instant,
                               tip: InfoTip(title: T("Миттєвий старт"),
                                            text: T("Пісня грає з перших секунд, а решта докачується під час гри. Якщо чутно клацання, вимкніть.")))
                    .disabled(official)
                PhoneDivider()
                PhoneToggleRow(title: T("Енергозбереження"), isOn: $eco,
                               tip: InfoTip(title: T("Енергозбереження"), text: T("Без підготовки пісень і важких ефектів")))
            }
            PhoneCard {
                // Stays visible: data leaves the phone.
                PhoneToggleRow(title: T("Плеєр YouTube для онлайн-пісень"), subtitle: T("YouTube бачить, що ви дивитесь."),
                               isOn: $official,
                               tip: InfoTip(title: T("Плеєр YouTube"),
                                            text: T("Пісня грає у вікні самого YouTube, а не в плеєрі застосунку."),
                                            privacy: T("Те саме, що вбудований плеєр на будь-якому сайті. Він може звертатися й до інших серверів Google.")))
            }
        }
        .onChange(of: official) { _, _ in player.clearPreloading() }
        .sheet(isPresented: $mixSheet) { MixSheet().phoneSheet() }
        .onChange(of: resume) { _, enabled in if enabled { player.saveState() } else { player.forgetSavedState() } }
        .onChange(of: instant) { _, enabled in if !enabled { Task { await HeadCache.shared.clear() } } }
        .onChange(of: queueEnd) { _, value in
            player.setQueueEnd(PlayerController.QueueEnd(rawValue: value) ?? .similar)
        }
        .sheet(isPresented: $namingPlaylist) {
            NameSheet(title: T("Новий плейлист"), confirm: T("Створити")) { name, _ in
                heartTarget = music.createPlaylist(name).id
            }.phoneSheet()
        }
    }
}

struct LyricsOptions: View {
    @AppStorage("phone.lyrics.estimate") private var estimated = false
    @AppStorage("phone.lyrics.progressive") private var progressive = false
    @AppStorage("phone.lrclib") private var lrclib = false
    @AppStorage("phone.lyrics.auto") private var automatic = false
    @AppStorage(LyricsTranslation.key) private var translate = false
    @AppStorage("phone.wordLyrics") private var wordLyrics = false
    @AppStorage("phone.wordAlign") private var wordAlign = false
    var palette = PhonePalette()

    var body: some View {
        PhonePage(title: T("Тексти пісень")) {
            PhoneCard {
                PhoneToggleRow(title: T("Синхронізовані тексти (LRCLIB)"),
                               subtitle: T("Назва й виконавець ідуть на lrclib.net"),
                               isOn: $lrclib,
                               tip: InfoTip(title: T("Синхронізовані тексти (LRCLIB)"),
                                            text: T("Відкрита спільна база текстів із часовими мітками.") + "\n\n"
                                                + T("Вимкнено: тексти лише з YouTube Music. Увімкнено: назва й виконавець надсилаються на lrclib.net"),
                                            privacy: T("Назва, виконавець, тривалість пісні та IP-адреса.")))
                PhoneDivider()
                PhoneToggleRow(title: T("Текст слово в слово (Better Lyrics, NetEase)"),
                               isOn: $wordLyrics,
                               tip: InfoTip(title: T("Текст слово в слово (Better Lyrics, NetEase)"),
                                            text: T("Час кожного слова, як в Apple Music. Увімкнено: назва, виконавець, альбом і тривалість пісні надсилаються на api.betterlyrics.org і music.163.com"),
                                            privacy: T("Назва, виконавець, альбом, тривалість пісні та IP-адреса.")))
            }
            PhoneCard {
                PhoneToggleRow(title: T("Відкривати текст автоматично"),
                               isOn: $automatic,
                               tip: InfoTip(title: T("Відкривати текст автоматично"),
                                            text: T("Плеєр відкривається з текстом, якщо він є")))
            }
            PhoneCard {
                PhoneToggleRow(title: T("Поступове підсвічування"), isOn: $progressive)
                PhoneDivider()
                PhoneToggleRow(title: T("Оцінювати час без міток"), isOn: $estimated)
            }
            PhoneCard {
                PhoneToggleRow(title: T("Слова за співом (на iPhone)"),
                               isOn: $wordAlign,
                               tip: InfoTip(title: T("Слова за співом (на iPhone)"),
                                            text: T("iPhone сам знаходить, коли звучить кожне слово. Без інтернету, лише для пісень, які повністю збережені на телефоні, один раз на пісню і лише коли телефон не теплий.")))
            }
            if #available(iOS 18.0, *) {
                PhoneCard {
                    PhoneRow(T("Переклад тексту")) {
                        InfoTip(title: T("Переклад тексту"),
                                text: T("Переклад робить iPhone. Перший раз iOS може завантажити мовний пакет від Apple."))
                        Toggle(T("Переклад тексту"), isOn: $translate).labelsHidden().tint(palette.switchTint)
                    }
                }
            }
        }
        .onChange(of: lrclib) { _, _ in Task { await LRCLib.shared.clear() } }
        .onChange(of: wordLyrics) { _, _ in Task { await WordLyricsSource.shared.clear() } }
    }
}

struct HomeOptions: View {
    @AppStorage(Customize.startTabKey) private var startTab = "home"

    var body: some View {
        PhonePage(title: T("Головна")) {
            PhoneCard {
                Button { HomeEditRequest.shared.ask() } label: { PhoneRow(T("Змінити Головну"), chevron: true) }
                    .buttonStyle(PhoneRowStyle())
                PhoneDivider()
                PhoneChoiceLine(title: T("Стартова вкладка"), selection: $startTab,
                                options: [PhoneOption("home", T("Головна")), PhoneOption("library", T("Медіатека")),
                                          PhoneOption("search", T("Пошук"))])
            }
        }
    }
}

struct RecommendationOptions: View {
    private var player: PlayerController { PlayerController.shared! } // no state read here: not observed
    @ObservedObject private var filter = RussianFilter.shared
    @ObservedObject private var taste = PhoneTaste.shared
    @AppStorage("phone.offline") private var offline = false
    @AppStorage("phone.region") private var region = "global"
    @State private var picking = false
    @State private var restart = false
    private let regions = ["UA","PL","GB","US","DE","FR","IT","ES","BR","JP","KR","CA","AU","IN","MX","NL","SE","TR","CZ","RO","AT"]

    var body: some View {
        PhonePage(title: T("Рекомендації")) {
            PhoneCard {
                PhoneLinkRow(title: T("Без російської музики"), value: filter.enabled ? T("Увімкнено") : T("Вимкнено")) {
                    ContentFilterView()
                }
                PhoneDivider()
                PhoneLinkRow(title: T("Не цікавить"), value: String(taste.hidden.count + taste.hiddenCards.count)) {
                    NotInterestedView()
                }
            }
            PhoneCard {
                PhoneRow(T("Рекомендації")) {
                    InfoTip(title: T("Рекомендації"),
                            text: T("Добірки будуються з того, що ви слухали й уподобали."),
                            privacy: T("Історія для рекомендацій — щонайбільше 90 днів на цьому iPhone.")).inRow
                }
                PhoneDivider()
                PhoneChoiceLine(title: T("Регіон каталогу"),
                                selection: $region,
                                options: [PhoneOption("global", T("Стандартний (США)")), PhoneOption("device", T("З iPhone"))]
                                    + regions.map { PhoneOption($0, Locale.current.localizedString(forRegionCode: $0) ?? $0) },
                                tip: InfoTip(title: T("Регіон каталогу"),
                                             text: T("Стандартний регіон не використовує регіон iPhone. У мережі YouTube бачить IP-адресу.")))
                    .disabled(offline)
            }
            PhoneCard {
                Button { restart = true } label: {
                    PhoneRow(T("Почати персоналізацію заново"), subtitle: T("Ваші прослуховування не зміняться"))
                }
                .buttonStyle(PhoneRowStyle())
                .confirmationDialog(T("Почати персоналізацію заново"), isPresented: $restart, titleVisibility: .visible) {
                    Button(T("Почати персоналізацію заново")) { picking = true }
                }
            }
        }
        .onChange(of: region) { _, _ in
            player.clearPreloading()
            Task { await YTMusic.shared.resetVisitor() }
        }
        .fullScreenCover(isPresented: $picking) { PhoneTastePicker().scrollIndicators(.hidden, axes: .vertical) }
    }
}

/// Everything marked «Не цікавить», with a way back.
struct NotInterestedView: View {
    @ObservedObject private var taste = PhoneTaste.shared
    var palette = PhonePalette()

    var body: some View {
        PhonePage(title: T("Не цікавить")) {
            if taste.hidden.isEmpty && taste.hiddenCards.isEmpty {
                Text(T("Тут поки порожньо")).foregroundStyle(palette.secondaryText).frame(maxWidth: .infinity, minHeight: 88)
            } else {
                PhoneCard {
                    ForEach(taste.hidden) { song in
                        row(song.title) { taste.toggleHidden(song) }
                    }
                    ForEach(taste.hiddenCards) { card in
                        row(card.title) { taste.restoreItem(card.id) }
                    }
                }
            }
        }
    }

    private func row(_ title: String, restore: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            PhoneRow(title) {
                Button(T("Повернути")) { withAnimation(PM.standard) { restore() } }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(palette.tint)
                    .frame(minHeight: PD.hit)
            }
            PhoneDivider()
        }
    }
}

struct PrivacyOptions: View {
    private var player: PlayerController { PlayerController.shared! } // no state read here: not observed
    @EnvironmentObject private var music: MusicLibrary
    @AppStorage("phone.offline") private var offline = false
    @AppStorage("phone.noSearch") private var noSearch = false
    @AppStorage(LiveActivity.hideDetailsKey) private var hidden = false
    @AppStorage(PrivateSession.key) private var privateUntil = 0.0
    @State private var clear = false

    var body: some View {
        PhonePage(title: T("Приватність")) {
            PhoneCard {
                PhoneLinkRow(title: T("Що бачать інші сервіси")) { PrivacyServicesView() }
                    .accessibilityIdentifier("settings.services")
            }
            PhoneCard {
                PhoneToggleRow(title: T("Повна приватність"), isOn: $offline,
                               tip: InfoTip(title: T("Повна приватність"),
                                            text: T("Лише файли й кеш на iPhone. Без запитів до YouTube, нових записів історії та збереження черги. Дані треку приховані на екрані блокування. Зв’язок із комп’ютером вимкнеться.")))
                PhoneDivider()
                PhoneChoiceLine(title: T("Приватний сеанс"),
                                selection: Binding(
                                    get: { !PrivateSession.active(privateUntil) ? 0 : privateUntil < 0 ? -1 : 3600 },
                                    set: { privateUntil = PrivateSession.until(choice: $0) }),
                                options: [PhoneOption(0, T("Вимкнено")), PhoneOption(3600, T("1 година")),
                                          PhoneOption(-1, T("До вимкнення"))],
                                tip: InfoTip(title: T("Приватний сеанс"),
                                             text: T("Прослухане не потрапляє в історію, статистику й рекомендації")))
            }
            PhoneCard {
                PhoneToggleRow(title: T("Приховувати назву й обкладинку"), isOn: $hidden,
                               tip: InfoTip(title: T("Приховувати назву й обкладинку"),
                                            text: T("Замість пісні на екрані блокування й у банері видно лише «Privacy Music».")))
                PhoneDivider()
                PhoneToggleRow(title: T("Не зберігати пошук"), isOn: $noSearch)
                PhoneDivider()
                PhoneToggleRow(title: T("Збирати статистику"), isOn: $music.statsOn,
                               tip: InfoTip(title: T("Статистика"),
                                            text: T("Статистика зберігається на iPhone, зашифрована.")))
            }
            .disabled(offline)
            PhoneCard {
                Button(role: .destructive) { music.clearSearches() } label: { danger(T("Очистити історію пошуку")) }
                    .buttonStyle(PhoneRowStyle())
                PhoneDivider()
                Button(role: .destructive) { clear = true } label: { danger(T("Очистити історію прослуховування")) }
                    .buttonStyle(PhoneRowStyle())
                    .confirmationDialog(T("Очистити історію прослуховування?"), isPresented: $clear, titleVisibility: .visible) {
                        Button(T("Очистити"), role: .destructive) { music.clearHistory() }
                    }
            }
        }
        .expiresPrivateSession()
        .onChange(of: offline) { _, value in player.changePrivacy(value) }
        .onChange(of: hidden) { _, _ in player.publishState() }
    }

    private func danger(_ title: String) -> some View {
        Text(title).foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .padding(.horizontal, 16)
            .contentShape(Rectangle())
    }
}

struct LicensesView: View {
    var palette = PhonePalette()

    var body: some View {
        PhonePage(title: T("Ліцензії відкритого коду"), lazy: true) {
            ForEach(OpenSourceLicense.all) { item in
                PhoneCard(title: item.id + " · " + item.license) {
                    Text(verbatim: item.notice)
                        .font(.footnote).foregroundStyle(palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                }
            }
        }
    }
}

struct AboutOptions: View {
    var body: some View {
        PhonePage(title: T("Про застосунок")) {
            PhoneCard {
                PhoneRow("Privacy Music", value: T("Версія {0}", Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"))
                PhoneDivider()
                PhoneLinkRow(title: T("Ліцензії відкритого коду")) { LicensesView() }
                PhoneDivider()
                PhoneLinkRow(title: T("Діагностика")) { PlaybackDiagnosticsView() }
                    .accessibilityIdentifier("settings.diagnostics")
            }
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
