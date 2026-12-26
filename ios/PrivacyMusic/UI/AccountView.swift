import SwiftUI
import PhotosUI
import ImageIO

/// The account page (J2/J2+): banner, photo, nick and bio, figures, favourites, habits and achievements.
struct AccountView: View {
    var palette = PhonePalette()
    @ObservedObject private var store = ProfileStore.shared
    @ObservedObject private var bondStore = ArtistBondStore.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var moment: ArtistBond?
    @EnvironmentObject private var music: MusicLibrary
    @ObservedObject private var log = PlayLog.shared // redraws when a song is added to the log
    private var player: PlayerController { PlayerController.shared! } // no state read here: not observed
    @Environment(\.dynamicTypeSize) private var type
    /// The banner has scrolled under the bar: the bar gets its backing and the nick.
    @State private var collapsed = false
    /// iOS 26 fades rows under the bar itself; older systems need the bar's own backing.
    private var softBar: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }
    @State private var profiles = false
    /// Achievements already celebrated on this profile.
    @State private var fresh: Set<String> = []
    @State private var card = ProfileCard()
    @State private var banner: UIImage?
    @State private var revision = UUID()
    @State private var month: StatsView.Calc?
    @State private var all: StatsView.Calc?
    /// Plays per weekday (0 = Sunday) and hour.
    @State private var heat: [[Int]] = []
    @State private var since: Int64?
    @State private var editing = false
    @State private var sharing = false

    private var directory: URL { PhoneProfile.directory(for: store.active) }
    private var nick: String { card.nick ?? store.currentName }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                head
                identity.padding(.top, PD.gap)
                actions.padding(.top, PD.gap)
                content.padding(.top, PD.section)
            }
            .padding(.bottom, PD.section)
        }
        .ignoresSafeArea(.container, edges: .top)
        .phoneHeroEdges()
        .toolbarBackground(collapsed && !softBar ? .visible : .hidden, for: .navigationBar)
        .phoneSurface()
        .navigationTitle(collapsed ? nick : "")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(store.active)|\(revision.uuidString)") { reload() }
        .task(id: "\(store.active)|\(music.plays.count)") {
            await count()
            await bondStore.refresh(music)
        }
        // A new ring is looked for only when the profile is opened, never over the player or a sheet.
        .task(id: store.active) { await celebrateRing() }
        .fullScreenCover(item: $moment) { bond in
            BondMomentView(artist: Bonds.artist(named: bond.name, music: music), bond: bond)
        }
        .onAppear { LengthHealer.shared.heal(Array(music.songs.keys)) }
        .sheet(isPresented: $editing) {
            ProfileEditor(card: card) { revision = UUID() }.phoneSheet()
        }
        .sheet(isPresented: $profiles) {
            NavigationStack { ProfilesView() }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .phoneSheet()
        }
        .sheet(isPresented: $sharing) {
            ProfileShareSheet(card: card, banner: banner, month: month).phoneSheet()
        }
    }

    private func reload() {
        card = ProfileCard.load(from: directory)
        banner = UIImage(contentsOfFile: ProfileCard.banner(in: directory).path)
    }

    /// Three passes over the whole play log: off the main thread, from a copy.
    private func count() async {
        let month = await StatsMemo.calc(music, days: 30)
        let all = await StatsMemo.calc(music, days: 0)
        let plays = music.plays, liked = Array(music.likedAt.values)
        let result = await Task.detached(priority: .userInitiated) {
            Diag.timed("calc.account") { () -> Counted in
                var table = Array(repeating: Array(repeating: 0, count: 24), count: 7)
                let calendar = Calendar.current
                for play in plays {
                    let date = Date(timeIntervalSince1970: Double(play.at) / 1000)
                    table[calendar.component(.weekday, from: date) - 1][calendar.component(.hour, from: date)] += 1
                }
                return Counted(heat: table,
                               since: (plays.map(\.at) + liked).filter { $0 > 0 }.min())
            }
        }.value
        guard !Task.isCancelled else { return }
        self.month = month
        self.all = all
        heat = result.heat
        since = result.since
    }

    private struct Counted {
        let heat: [[Int]]
        let since: Int64?
    }

    private func celebrateRing() async {
        await bondStore.refresh(music)
        guard !Task.isCancelled, scenePhase == .active, !editing, !profiles, !sharing else { return }
        moment = bondStore.moment(profile: store.active)
    }

    // MARK: header

    private var head: some View {
        ZStack(alignment: .bottomLeading) {
            bannerView
                .frame(maxWidth: .infinity)
                .frame(height: 220)
                .clipped()
                .overlay(alignment: .bottom) {
                    LinearGradient(colors: [.clear, palette.base], startPoint: .top, endPoint: .bottom).frame(height: 96)
                }
                .padding(.bottom, 48)
            Button { profiles = true } label: {
                ProfileAvatar(id: store.active, size: 96, revision: revision)
                    .overlay { Circle().strokeBorder(palette.base, lineWidth: 3) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(T("Профілі"))
            .padding(.horizontal, PD.margin)
        }
        .onGeometryChange(for: Bool.self) { $0.frame(in: .global).maxY < 140 } action: { under in
            withAnimation(PM.quick) { collapsed = under }
        }
    }

    /// One row under the name: edit, and a round share button.
    private var actions: some View {
        HStack(spacing: PD.gap) {
            Button { editing = true } label: {
                Label(T("Редагувати профіль"), systemImage: "pencil")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 18)
                    .frame(minHeight: PD.hit)
                    .phoneGlass(radius: PD.hit / 2, interactive: true)
            }
            Button { sharing = true } label: {
                Image(systemName: "square.and.arrow.up").font(.body.weight(.semibold))
                    .frame(width: PD.hit, height: PD.hit)
                    .phoneGlass(radius: PD.hit / 2, interactive: true)
            }
            .accessibilityLabel(T("Поділитися"))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, PD.margin)
    }

    @ViewBuilder private var bannerView: some View {
        if let banner {
            Image(uiImage: banner).resizable().scaledToFill()
        } else if let songs = month?.songs, songs.count >= 4 {
            let covers = songs.prefix(4).map { $0.0.thumbnail }
            VStack(spacing: 0) {
                HStack(spacing: 0) { cover(covers[0]); cover(covers[1]) }
                HStack(spacing: 0) { cover(covers[2]); cover(covers[3]) }
            }
            .blur(radius: 30)
        } else {
            LinearGradient(colors: [palette.tint.opacity(0.55), palette.base], startPoint: .top, endPoint: .bottom)
        }
    }

    private func cover(_ url: String?) -> some View {
        Color.clear.overlay { RemoteImage(url: YTParser.resize(url, 240), sharp: true) }.clipped()
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 4) { // optical: name, bio and facts
            Text(verbatim: nick).font(.title.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(palette.nickColor(card.color))
            if let bio = card.bio {
                Text(verbatim: bio).font(.body).lineLimit(3)
            }
            if !metaLine.isEmpty {
                Text(metaLine).font(.subheadline).foregroundStyle(palette.secondaryText)
            }
        }
        .padding(.horizontal, PD.margin)
    }

    private var metaLine: String {
        var parts: [String] = []
        if let since {
            let date = Date(timeIntervalSince1970: Double(since) / 1000)
            // With the day, so that Ukrainian and Polish get the right case of the month; the year only when past.
            var style = Date.FormatStyle.dateTime.day().month(.wide)
            if !Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year) { style = style.year() }
            parts.append(T("Слухаєте з {0}", date.formatted(style.locale(Locale(identifier: I18n.current)))))
        }
        let hours = (all?.minutes ?? 0) / 60
        if hours > 0 { parts.append(T("{0} год музики", hours)) }
        return parts.joined(separator: " · ")
    }

    // MARK: content

    private var content: some View {
        VStack(alignment: .leading, spacing: PD.section) {
            if music.statsUnavailable {
                StatsUnavailableRow()
                    .padding(PD.gap + 4).frame(maxWidth: .infinity, alignment: .leading)
                    .background(PhoneCardFill(radius: PD.panelRadius))
            } else {
                tiles
                topArtists
                topSongs
                habits
                achievements
            }
        }
        .padding(.horizontal, PD.margin)
    }

    /// One card, four equal columns under the period they all count; two by two with larger text. Every name is
    /// one word on one line, in the form its number asks for (IMG_0980).
    private var tiles: some View {
        let empty = (month?.streams ?? 0) == 0
        let minutes = month?.minutes ?? 0, streak = month?.streak ?? 0, artists = month?.artists.count ?? 0
        let items: [(String, String)] = [
            (empty ? "—" : "\(minutes)", minutesLabel(minutes)),
            (empty ? "—" : "\(month?.streams ?? 0)", T("прослухано")),
            (empty ? "—" : "\(streak)", streakLabel(streak).lowercased()),
            (empty ? "—" : "\(artists)", artistsLabel(artists))
        ]
        let perRow = type > .large ? 2 : 4
        return VStack(spacing: PD.gap) {
            Text(T("За 30 днів")).font(.footnote.weight(.semibold)).foregroundStyle(palette.secondaryText)
            ForEach(Array(stride(from: 0, to: items.count, by: perRow)), id: \.self) { start in
                HStack(alignment: .top, spacing: 0) {
                    ForEach(start..<min(start + perRow, items.count), id: \.self) { i in
                        if i > start { palette.hairline.frame(width: 0.5) }
                        figure(items[i].0, items[i].1)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, PD.gap + 2)
        .phoneGlass(radius: PD.panelRadius, minTint: 0.4)
    }

    private func figure(_ value: String, _ title: String) -> some View {
        VStack(spacing: 4) { // optical: number and its name
            Text(value).font(.title3.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
            Text(title).font(.caption).foregroundStyle(palette.secondaryText).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, PD.tight)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(PT.section).accessibilityAddTraits(.isHeader)
    }

    private var topArtists: some View {
        VStack(alignment: .leading, spacing: PD.tight) {
            HStack {
                sectionTitle(T("Топ виконавців"))
                Spacer()
                NavigationLink { StatsView().phoneBack() } label: {
                    Text(T("Уся статистика")).font(.subheadline.weight(.semibold)).foregroundStyle(palette.tint)
                        .frame(minHeight: PD.hit)
                }
            }
            if let artists = month?.artists, !artists.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(artists.prefix(10), id: \.0) { artist in artistCircle(artist.0) }
                    }
                }
                .contentMargins(.leading, PD.margin, for: .scrollContent)
                .scrollClipDisabled()
                .padding(.horizontal, -PD.margin)
                monthlyRow
            } else {
                Text(T("Поки немає даних")).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
    }

    /// Rings exist only while statistics are collected.
    private var ringsShown: Bool { music.statsOn && !music.statsUnavailable }

    /// The key of this calendar month's first artist, if they have the five hours.
    private var monthFirst: String? {
        let now = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: Date())
        guard let top = bondStore.months.first, top.year == now.year, top.month == now.month else { return nil }
        return top.key
    }

    private func artistCircle(_ name: String) -> some View {
        let found = Bonds.artist(named: name, music: music)
        let bond = ringsShown ? bondStore.bond(name, channel: found.browseID) : nil
        let first = bond != nil && bond?.key == monthFirst
        let below = bond.flatMap { $0.ring.title ?? Bonds.heard($0.ms) }
        let large = type >= .xLarge
        return NavigationLink {
            BrowsePageView(browseId: found.browseID ?? "", expectedArtist: found).phoneSurface().phoneBack()
        } label: {
            VStack(spacing: 2) { // optical: name and ring
                BondPortrait(artist: found, bond: bond)
                    .overlay(alignment: .bottom) {
                        if first {
                            Text(T("№1")).font(.caption2.weight(.bold)).padding(.horizontal, PD.tight)
                                .frame(height: 20).phoneGlass(radius: 10).offset(y: 6)
                                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        }
                    }
                    .padding(.bottom, 8) // optical: the name clears the «№1»
                // Two lines are held at large text; a single word shrinks instead of breaking in the middle.
                ZStack(alignment: .top) {
                    // The same height for every artist in the strip, whatever the name takes.
                    VStack(spacing: 2) { // optical: name and ring
                        Text(verbatim: " ").font(.subheadline.weight(.semibold))
                            .lineLimit(large ? 2 : 1, reservesSpace: true)
                        Text(verbatim: " ").font(.caption)
                    }
                    .hidden()
                    VStack(spacing: 2) { // optical: name and ring
                        Text(verbatim: found.shownName).font(.subheadline.weight(.semibold))
                            .lineLimit(large && found.shownName.contains(" ") ? 2 : 1)
                            .multilineTextAlignment(.center).allowsTightening(true).minimumScaleFactor(0.75)
                        Text(below ?? " ").font(.caption).foregroundStyle(palette.secondaryText).lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .frame(width: 96)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([name, first ? T("№1") : nil, below].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder private var monthlyRow: some View {
        let months = ringsShown ? bondStore.months : []
        if !months.isEmpty {
            NavigationLink { MonthlyTopView().phoneBack() } label: {
                HStack(spacing: PD.gap) {
                    HStack(spacing: -8) { // optical: overlapping photos
                        ForEach(Array(months.prefix(4).enumerated()), id: \.offset) { _, month in
                            TastePortrait(artist: Bonds.artist(named: month.name, music: music))
                                .frame(width: 28, height: 28)
                                .overlay { Circle().strokeBorder(palette.base, lineWidth: 2) }
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(T("Ваш №1 щомісяця")).font(.subheadline.weight(.semibold))
                        Text(months.prefix(2).enumerated().map { index, month in
                            Bonds.monthName(month, capital: index == 0) + " — " + Bonds.artist(named: month.name, music: music).shownName
                        }.joined(separator: ", "))
                            .font(.caption).foregroundStyle(palette.secondaryText).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary).opacity(0.6).accessibilityHidden(true)
                }
                .padding(.horizontal, 14).padding(.vertical, 6)
                .frame(minHeight: 52)
                .phoneGlass(radius: PD.panelRadius, minTint: 0.4)
                .contentShape(Rectangle())
            }
            .padding(.top, 14 - PD.tight) // 14 pt under the strip
        }
    }

    @ViewBuilder private var topSongs: some View {
        if let songs = month?.songs, !songs.isEmpty {
            VStack(alignment: .leading, spacing: PD.tight) {
                HStack {
                    sectionTitle(T("Топ пісень"))
                    Spacer()
                    Button { player.playAll(songs.prefix(20).map { $0.0 }) } label: {
                        Text(T("Відтворити все")).font(.subheadline.weight(.semibold)).foregroundStyle(palette.tint)
                            .frame(minHeight: PD.hit)
                    }
                }
                VStack(spacing: 0) {
                    ForEach(Array(songs.prefix(5).enumerated()), id: \.offset) { i, item in
                        Button { player.playSongs(songs.prefix(20).map { $0.0 }, startAt: i) } label: {
                            SongRow(song: item.0, showsLike: false).padding(.horizontal, PD.gap).frame(minHeight: PD.trackRow)
                        }
                    }
                }
                .padding(.vertical, PD.tight)
                .background(PhoneCardFill(radius: PD.panelRadius))
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private var habits: some View {
        let peak = heat.flatMap { $0 }.max() ?? 0
        if peak > 0 {
            VStack(alignment: .leading, spacing: PD.tight) {
                sectionTitle(T("Коли ви слухаєте"))
                VStack(spacing: 2) {
                    ForEach([1, 2, 3, 4, 5, 6, 0], id: \.self) { day in
                        HStack(spacing: 2) {
                            Text(Self.weekdayName(day)).font(.caption2).foregroundStyle(.secondary)
                                .frame(width: 28, alignment: .leading)
                                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                            ForEach(0..<24, id: \.self) { hour in
                                let share = Double(heat[day][hour]) / Double(peak)
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(heat[day][hour] == 0 ? Color.primary.opacity(0.08) : palette.tint.opacity(0.25 + 0.75 * share))
                                    .frame(maxWidth: .infinity).frame(height: 10)
                            }
                        }
                    }
                    HStack { Text("00"); Spacer(); Text("06"); Spacer(); Text("12"); Spacer(); Text("18"); Spacer(); Text("23") }
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        .padding(.leading, 30)
                }
                .padding(PD.gap)
                .background(PhoneCardFill(radius: PD.panelRadius))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(T("Коли ви слухаєте"))
            }
        }
    }

    static func weekdayName(_ day: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: I18n.current)
        let names = calendar.shortStandaloneWeekdaySymbols
        return names.indices.contains(day) ? names[day] : ""
    }

    private struct Achievement: Identifiable {
        let id: String
        let symbol: String
        let title: String
        let value: Int
        let goal: Int
        var earned: Bool { value >= goal }
    }

    private var badges: [Achievement] {
        let streams = all?.streams ?? 0, hours = (all?.minutes ?? 0) / 60
        let streak = month?.streak ?? 0, artists = all?.artists.count ?? 0
        return [
            Achievement(id: "p100", symbol: "play.fill", title: T("{0} прослуховувань", 100), value: streams, goal: 100),
            Achievement(id: "p1000", symbol: "star.fill", title: T("{0} прослуховувань", 1000), value: streams, goal: 1000),
            Achievement(id: "h10", symbol: "clock.fill", title: T("{0} год музики", 10), value: hours, goal: 10),
            Achievement(id: "h100", symbol: "hourglass", title: T("{0} год музики", 100), value: hours, goal: 100),
            Achievement(id: "d7", symbol: "flame.fill", title: streakSentence(7), value: streak, goal: 7),
            Achievement(id: "d30", symbol: "flame.fill", title: streakSentence(30), value: streak, goal: 30),
            Achievement(id: "a50", symbol: "music.mic", title: T("{0} виконавців", 50), value: artists, goal: 50),
        ]
    }

    /// A closed ring once earned, else the share of the way there, with the symbol inside.
    private func badgeRow(_ badge: Achievement) -> some View {
        HStack(spacing: PD.gap) {
            ZStack {
                Circle().stroke(Color.primary.opacity(badge.earned ? 0.95 : 0.16), lineWidth: 2.4)
                if !badge.earned {
                    Circle().trim(from: 0, to: min(1, Double(badge.value) / Double(badge.goal)))
                        .stroke(palette.tint, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Image(systemName: badge.symbol).font(.system(size: 17, weight: .semibold))
                    .symbolEffect(.bounce, value: fresh.contains(badge.id))
                    .opacity(badge.earned ? 1 : 0.75)
            }
            .frame(width: 40, height: 40)
            .accessibilityHidden(true)
            Text(badge.title).font(.body.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(badge.earned ? T("Отримано") : "\(badge.value) / \(badge.goal)")
                .font(.subheadline.monospacedDigit()).foregroundStyle(palette.secondaryText).fixedSize()
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .frame(minHeight: 64)
        .accessibilityElement(children: .combine)
    }

    private var achievements: some View {
        let list = badges
        return VStack(alignment: .leading, spacing: PD.tight) {
            HStack {
                sectionTitle(T("Досягнення"))
                Spacer()
                Text(T("{0} з {1}", list.filter(\.earned).count, list.count))
                    .font(.subheadline).foregroundStyle(palette.secondaryText)
            }
            VStack(spacing: 0) {
                ForEach(Array(list.enumerated()), id: \.element.id) { index, badge in
                    badgeRow(badge)
                        .overlay(alignment: .bottom) {
                            if index < list.count - 1 { palette.hairline.frame(height: 0.5).padding(.leading, 68) }
                        }
                }
            }
            .phoneGlass(radius: PD.panelRadius, minTint: 0.4)
        }
        .task(id: list.filter(\.earned).map(\.id)) { celebrate(list.filter(\.earned).map(\.id)) }
        .sensoryFeedback(.success, trigger: fresh) { _, new in Haptics.on && !new.isEmpty }
    }

    /// An achievement earned since the last visit bounces once.
    private func celebrate(_ earned: [String]) {
        guard all != nil else { return }
        let key = "phone.achievements." + store.active
        let seen = UserDefaults.standard.stringArray(forKey: key)
        UserDefaults.standard.set(earned, forKey: key)
        if let seen { fresh = Set(earned).subtracting(seen) }
    }
}

extension PhonePalette {
    /// Eight nick colours; one that would not read on this backdrop falls back to the text colour.
    static let nickChoices = ["tint", "amber", "terracotta", "ruby", "plum", "sapphire", "lagoon", "emerald"]

    func nickSwatch(_ id: String?) -> Color {
        guard let id, id != "tint", let accent = PhoneAccent.find(id) else { return tint }
        return Color(rgb: dark ? accent.dark : accent.light)
    }

    func nickReads(_ id: String) -> Bool { PhoneContrast.ratio(nickSwatch(id), base) >= 4.5 }

    func nickColor(_ id: String?) -> Color { nickReads(id ?? "tint") ? nickSwatch(id) : .primary }
}

/// Editing the profile: a live preview on top, then photo, banner, nick, bio and nick colour.
struct ProfileEditor: View {
    var palette = PhonePalette()
    @ObservedObject private var store = ProfileStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var card: ProfileCard
    @State private var nick: String
    @State private var bio: String
    @State private var avatarPick: PhotosPickerItem?
    @State private var bannerPick: PhotosPickerItem?
    @State private var existingPictures = Set<URL>()
    @State private var banner: UIImage?
    @State private var revision = UUID()
    @State private var error: String?
    @State private var cropping: Crop?
    private let done: () -> Void

    private struct Crop: Identifiable {
        let id = UUID()
        let image: UIImage
        let avatar: Bool
    }

    init(card: ProfileCard, done: @escaping () -> Void) {
        _card = State(initialValue: card)
        _nick = State(initialValue: card.nick ?? "")
        _bio = State(initialValue: card.bio ?? "")
        self.done = done
    }

    private var directory: URL { PhoneProfile.directory(for: store.active) }
    private var avatarURL: URL { directory.appendingPathComponent("avatar.jpg") }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: PD.gap) {
                    preview
                    pictureCard(T("Банер"), selection: $bannerPick, file: ProfileCard.banner(in: directory), avatar: false)
                    pictureCard(T("Фото"), selection: $avatarPick, file: avatarURL, avatar: true)
                    field(T("Нік"), text: $nick, limit: ProfileCard.nickLimit, lines: 1...1)
                    field(T("Біо"), text: $bio, limit: ProfileCard.bioLimit, lines: 2...3)
                    colours
                    if let error { Text(error).font(.footnote) }
                }
                .padding(PD.margin)
            }
            .background { PhoneBackdrop() }
            .navigationTitle(T("Редагувати профіль")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { SheetCloseButton { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) { Button(T("Готово"), action: save).fontWeight(.semibold) }
            }
        }
        .presentationDetents([.large])
        .task(id: directory) {
            let files = [ProfileCard.banner(in: directory), avatarURL]
            existingPictures = Set(files.filter { FileManager.default.fileExists(atPath: $0.path) })
            banner = UIImage(contentsOfFile: ProfileCard.banner(in: directory).path)
        }
        .task(id: avatarPick) { await load(avatarPick, avatar: true) }
        .task(id: bannerPick) { await load(bannerPick, avatar: false) }
        .fullScreenCover(item: $cropping) { crop in
            // The banner's shape on the profile: the screen's width by the banner's 216 pt.
            ImageCropSheet(image: crop.image, aspect: crop.avatar ? 1 : UIScreen.main.bounds.width / 216,
                           circle: crop.avatar, pixels: crop.avatar ? 600 : 1600) { picture in
                save(picture, to: crop.avatar ? avatarURL : ProfileCard.banner(in: directory))
            } overlay: {
                if !crop.avatar {
                    HStack(alignment: .bottom) {
                        ProfileAvatar(id: store.active, size: 96, revision: revision)
                        Spacer()
                    }
                    .padding(.horizontal, PD.margin)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .offset(y: 48)
                }
            }
        }
    }

    private var preview: some View {
        VStack(spacing: PD.tight) {
            ZStack(alignment: .bottom) {
                Group {
                    if let banner { Image(uiImage: banner).resizable().scaledToFill() }
                    else { LinearGradient(colors: [palette.tint.opacity(0.55), palette.base], startPoint: .top, endPoint: .bottom) }
                }
                .frame(maxWidth: .infinity).frame(height: 100)
                .clipShape(RoundedRectangle(cornerRadius: PD.cardRadius, style: .continuous))
                .padding(.bottom, 36)
                ProfileAvatar(id: store.active, size: 72, revision: revision)
                    .overlay { Circle().strokeBorder(palette.base, lineWidth: 3) }
            }
            Text(verbatim: nick.isEmpty ? store.currentName : nick).font(PT.section).lineLimit(1)
                .foregroundStyle(palette.nickColor(card.color))
            Text(verbatim: bio).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
        }
    }

    /// The name on one line, the actions as round icons (F8.7).
    private func pictureCard(_ title: String, selection: Binding<PhotosPickerItem?>, file: URL,
                             avatar: Bool) -> some View {
        HStack(spacing: PD.tight) {
            Text(title).lineLimit(1)
            Spacer(minLength: PD.tight)
            PhotosPicker(selection: selection, matching: .images) { Image(systemName: "photo") }
                .buttonStyle(.pmIcon).accessibilityLabel(T("Вибрати"))
            if existingPictures.contains(file) {
                Button {
                    if let image = UIImage(contentsOfFile: file.path) { cropping = Crop(image: image, avatar: avatar) }
                } label: { Image(systemName: "crop") }
                    .buttonStyle(.pmIcon).accessibilityLabel(T("Змінити кадр"))
                Button { remove(file) } label: { Image(systemName: "trash") }
                    .buttonStyle(.pmIcon).accessibilityLabel(T("Прибрати"))
            }
        }
        .padding(.horizontal, PD.gap + 4).frame(minHeight: PD.trackRow)
        .background(PhoneCardFill(radius: PD.panelRadius))
        .id(revision)
    }

    private func field(_ title: String, text: Binding<String>, limit: Int, lines: ClosedRange<Int>) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: PD.tight) {
            TextField(title, text: text, axis: lines.upperBound > 1 ? .vertical : .horizontal)
                .lineLimit(lines)
                .onChange(of: text.wrappedValue) { _, value in
                    if value.count > limit { text.wrappedValue = String(value.prefix(limit)) }
                }
            Text(verbatim: "\(text.wrappedValue.count)/\(limit)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(PD.gap + 4).frame(minHeight: PD.trackRow)
        .background(PhoneCardFill(radius: PD.panelRadius))
    }

    private var colours: some View {
        VStack(alignment: .leading, spacing: PD.gap) {
            Text(T("Колір ніку"))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: PD.gap), count: 4), spacing: PD.gap) {
                ForEach(PhonePalette.nickChoices, id: \.self) { id in
                    let selected = (card.color ?? "tint") == id
                    let reads = palette.nickReads(id)
                    Button { card.color = id } label: {
                        Circle().fill(palette.nickSwatch(id)).frame(width: 36, height: 36)
                            .padding(3)
                            .overlay {
                                if selected {
                                    Circle().strokeBorder(Color.primary, lineWidth: 2)
                                    Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(palette.base)
                                }
                            }
                            .opacity(reads ? 1 : 0.35)
                    }
                    .buttonStyle(.plain)
                    .disabled(!reads)
                    .accessibilityLabel(id == "tint" ? T("Як у темі") : PhoneAccent.find(id)?.name ?? id)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .padding(PD.gap + 4).frame(maxWidth: .infinity, alignment: .leading)
        .background(PhoneCardFill(radius: PD.panelRadius))
    }

    private func save() {
        card.nick = nick
        card.bio = bio
        do {
            try card.save(to: directory)
            done()
            dismiss()
        } catch { self.error = error.userMessage }
    }

    private func remove(_ file: URL) {
        do {
            try FileManager.default.removeItem(at: file)
            existingPictures.remove(file)
            banner = UIImage(contentsOfFile: ProfileCard.banner(in: directory).path)
            revision = UUID()
            NotificationCenter.default.post(name: ProfileAvatar.changed, object: nil)
            done()
        } catch { self.error = error.userMessage }
    }

    /// Reads the picked photo, upright and small enough to move around, and opens the editor on it.
    private func load(_ pick: PhotosPickerItem?, avatar: Bool) async {
        guard let pick else { return }
        let profile = store.active
        do {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2400]
            guard let bytes = try await pick.loadTransferable(type: Data.self),
                  let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                  let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            else { throw CocoaError(.fileReadCorruptFile) }
            guard !Task.isCancelled, profile == store.active else { return }
            cropping = Crop(image: UIImage(cgImage: thumb), avatar: avatar)
        } catch { if !Task.isCancelled { self.error = error.userMessage } }
        // So the same photo can be picked again.
        if avatar { avatarPick = nil } else { bannerPick = nil }
    }

    private func save(_ picture: UIImage, to url: URL) {
        do {
            guard let data = picture.jpegData(compressionQuality: 0.85) else { throw CocoaError(.fileWriteUnknown) }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Storage.write(data, to: url)
            existingPictures.insert(url)
            banner = UIImage(contentsOfFile: ProfileCard.banner(in: directory).path)
            revision = UUID()
            NotificationCenter.default.post(name: ProfileAvatar.changed, object: nil)
            done()
        } catch { self.error = error.userMessage }
    }
}

/// The exact picture that will be shared, with switches for what goes on it.
struct ProfileShareSheet: View {
    var palette = PhonePalette()
    let card: ProfileCard
    let banner: UIImage?
    let month: StatsView.Calc?
    @ObservedObject private var store = ProfileStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var parts = ProfileShareCard.Parts()
    @State private var artistPicture: UIImage?
    @State private var songPicture: UIImage?
    @State private var image: Image?

    @State private var avatar: (profile: String, image: UIImage?)?

    private var picture: ProfileShareCard {
        return ProfileShareCard(name: card.nick ?? store.currentName, bio: card.bio,
                                nickColor: palette.nickColor(card.color), tint: palette.tint, base: palette.base,
                                card: palette.card, dark: palette.dark, banner: banner,
                                avatar: avatar?.profile == store.active ? avatar?.image : nil,
                                month: month, artistPicture: artistPicture, songPicture: songPicture, parts: parts)
    }

    private var hasStats: Bool { (month?.streams ?? 0) > 0 }
    private var partsKey: String { "\(store.active):\(avatar?.profile == store.active):\(parts.bio)\(parts.figures)\(parts.artist)\(parts.song)\(artistPicture != nil)\(songPicture != nil)" }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: PD.gap) {
                    picture.clipShape(RoundedRectangle(cornerRadius: PD.cardRadius, style: .continuous))
                    VStack(spacing: 0) {
                        if card.bio != nil { toggle(T("Біо"), $parts.bio) }
                        if hasStats {
                            toggle(T("Статистика"), $parts.figures)
                            toggle(T("Топ виконавців"), $parts.artist)
                            toggle(T("Топ пісень"), $parts.song)
                        }
                    }
                    .background(PhoneCardFill(radius: PD.panelRadius))
                    if let image {
                        ShareLink(item: image, preview: SharePreview(card.nick ?? store.currentName, image: image)) {
                            Label(T("Поділитися"), systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                        }
                        .phoneAction(prominent: true)
                    }
                }
                .padding(PD.margin)
            }
            .background { PhoneBackdrop() }
            .navigationTitle(T("Поділитися профілем")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { SheetCloseButton { dismiss() } } }
        }
        .presentationDetents([.large])
        .task {
            if let song = month?.songs.first?.0 {
                songPicture = await loadImage(song.thumbnail)
                let name = month?.artists.first?.0
                let chosen = PhoneTaste.shared.artists.first { $0.name == name }?.thumbnail
                if let chosen { artistPicture = await loadImage(chosen) }
                else { artistPicture = songPicture }
            }
        }
        .task(id: store.active) {
            let profile = store.active
            guard avatar?.profile != profile else { return }
            image = nil
            let file = PhoneProfile.directory(for: profile).appendingPathComponent("avatar.jpg")
            let local = await CoverMemory.localPicture(file)
            guard !Task.isCancelled, store.active == profile else { return }
            avatar = (profile, local)
        }
        .task(id: partsKey) {
            guard avatar?.profile == store.active else { return }
            let renderer = ImageRenderer(content: picture)
            renderer.scale = 3
            image = renderer.uiImage.map { Image(uiImage: $0) }
        }
    }

    private func loadImage(_ address: String?) async -> UIImage? {
        guard let url = YTParser.resize(address, 240), let file = await ImageCache.shared.load(url) else { return nil }
        return UIImage(contentsOfFile: file.path)
    }

    private func toggle(_ title: String, _ value: Binding<Bool>) -> some View {
        Toggle(title, isOn: value).tint(palette.switchTint).padding(.horizontal, PD.gap + 4).frame(minHeight: PD.trackRow)
    }
}
