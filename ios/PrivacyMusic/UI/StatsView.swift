import SwiftUI

// MARK: - Statistics (J8): one calm scroll in the theme

/// The figures of the statistics screens, counted only when one of them is opened and kept until something new is
/// heard (or the hour turns: the periods and the streak follow the clock).
@MainActor enum StatsMemo {
    private struct Key: Equatable {
        let library: ObjectIdentifier
        let plays: Int
        let hour: Int64
    }
    private static var key: Key?
    private static var kept: [Int: StatsView.Calc] = [:]

    static func calc(_ music: MusicLibrary, days: Int) async -> StatsView.Calc {
        let wanted = Key(library: ObjectIdentifier(music), plays: music.playsVersion, hour: MusicLibrary.now() / 3_600_000)
        if wanted != key { key = wanted; kept = [:] }
        if let found = kept[days] { return found }
        let plays = music.plays, songs = music.songs
        let result = await Task.detached(priority: .userInitiated) {
            Diag.timed("calc.stats") { StatsView.calc(plays: plays, songs: songs, days: days) }
        }.value
        if wanted == key { kept[days] = result }
        return result
    }
}

struct StatsView: View {
    @EnvironmentObject private var music: MusicLibrary
    @ObservedObject private var log = PlayLog.shared // redraws when a song is added to the log
    @EnvironmentObject private var library: LibraryStore
    private var player: PlayerController { PlayerController.shared! } // no state read here: not observed
    @State private var days = 28
    @State private var c = StatsView.Calc()
    /// The first count is on its way: "no data yet" must not show for a moment before it arrives.
    @State private var counted = false
    var palette = PhonePalette()

    private var periods: [(Int, String)] { [(7, T("7 днів")), (28, T("4 тижні")), (365, T("Рік")), (0, T("Весь час"))] }

    struct Calc {
        var minutes = 0
        var streams = 0
        var songs: [(Song, Int)] = []
        var artists: [(String, Int64)] = []
        var hours = [Int64](repeating: 0, count: 24)
        var streak = 0
        var weekdays = [Int64](repeating: 0, count: 7)
        var listeningAge: Int?
        var datedSongs = 0
    }

    private nonisolated static func releaseYear(_ song: Song, current: Int) -> Int? {
        if let year = song.year, year >= 1900 && year <= current { return year }
        // A bare four-digit title can be a song name. Only use explicit year annotations.
        for text in [song.album?.name ?? "", song.title] where text.contains("(") || text.contains("[") {
            if let digits = text.firstMatch(#"[\[(]((?:19|20)\d{2})[\])]"#),
               let year = Int(digits), year <= current { return year }
        }
        return nil
    }

    nonisolated static func calc(plays: [PlayRecord], songs: [String: Song], days: Int, now: Int64 = MusicLibrary.now()) -> Calc {
        let from = days > 0 ? now - Int64(days) * 86_400_000 : 0
        var c = Calc()
        var songCount: [String: Int] = [:]
        var artistMs: [String: Int64] = [:]
        var artistNames: [String: [String: Int64]] = [:]
        var credits = ArtistCredits(songs: songs)
        var daysWith = Set<Int>()
        let cal = Calendar.current
        var total: Int64 = 0
        for p in plays where p.at >= from && p.at <= now && p.ms > 0 {
            total += p.ms
            let song = songs[p.song]
            let dur = Int64(min(30, max(0, song.flatMap { LengthBook.shared.seconds(for: $0) } ?? 0))) * 1000
            if p.ms >= 30_000 || (dur > 0 && dur < 30_000 && p.ms >= dur * 9 / 10) { songCount[p.song, default: 0] += 1; c.streams += 1 }
            var done = Set<String>()
            for (key, name) in (song?.artists ?? []).flatMap({ credits.people($0) }) where done.insert(key).inserted {
                artistMs[key, default: 0] += p.ms
                artistNames[key, default: [:]][name, default: 0] += p.ms
            }
            let date = Date(timeIntervalSince1970: Double(p.at) / 1000)
            c.hours[cal.component(.hour, from: date)] += p.ms
            c.weekdays[cal.component(.weekday, from: date) - 1] += p.ms
            daysWith.insert(cal.ordinality(of: .day, in: .era, for: date) ?? 0)
        }
        c.minutes = Int(total / 60_000)
        c.songs = songCount.compactMap { id, n in songs[id].map { ($0, n) } }.sorted { $0.1 > $1.1 }
        let current = Calendar(identifier: .gregorian).component(.year, from: Date(timeIntervalSince1970: Double(now) / 1000))
        let years = c.songs.compactMap { releaseYear($0.0, current: current) }.sorted()
        c.datedSongs = years.count
        if years.count >= 3 {
            let middle = (years[(years.count - 1) / 2] + years[years.count / 2]) / 2
            c.listeningAge = current - middle + 16
        }
        // One entry per artist, not per spelling: the same one stood twice in the profile's row.
        c.artists = artistMs.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .map { (ArtistCredits.shownName(artistNames[$0.key] ?? [:]), $0.value) }
        if let today = cal.ordinality(of: .day, in: .era, for: Date(timeIntervalSince1970: Double(now) / 1000)) {
            var d = daysWith.contains(today) ? today : today - 1
            while daysWith.contains(d) { c.streak += 1; d -= 1 }
        }
        return c
    }

    /// Recomputed when the play log or the period changes, not on every redraw.
    private struct TaskKey: Equatable { let days: Int; let count: Int }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PD.gap + 4) {
                periodBar
                if music.statsUnavailable { boxed { StatsUnavailableRow() } }
                if !music.statsOn { boxed { Toggle(T("Збирати статистику"), isOn: $music.statsOn) } }
                if !counted {
                    EmptyView()
                } else if c.hours.allSatisfy({ $0 == 0 }) {
                    PhoneEmptyState(T("Поки немає даних"), symbol: "chart.bar", message: T("Послухайте музику — тут з'являться хвилини, топ пісень і виконавців."))
                } else {
                    hero
                    firstSong
                    topSongs
                    topArtists
                    listening
                    persona
                    if let age = c.listeningAge { boxed { MusicAgeGame(age: age, count: c.datedSongs).id(days) } }
                }
            }
            .padding(PD.margin)
        }
        .navigationTitle(T("Статистика")).phonePageTitle()
        .phoneSurface()
        .task(id: TaskKey(days: days, count: music.plays.count)) {
            let result = await StatsMemo.calc(music, days: days)
            guard !Task.isCancelled else { return }
            c = result
            counted = true
        }
    }

    private func boxed<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: PD.gap) { content() }
            .padding(PD.gap + 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PhoneCardFill(radius: PD.panelRadius))
    }

    private func block<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: PD.tight) {
            Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(.top, PD.section - PD.gap - 4)
    }

    private var periodBar: some View {
        HStack(spacing: 0) {
            ForEach(periods, id: \.0) { value, name in
                Button { withAnimation(PM.quick) { days = value } } label: {
                    Text(name).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(days == value ? palette.onTint : Color.primary)
                        .frame(maxWidth: .infinity, minHeight: PD.chipHeight)
                        .background(days == value ? palette.tint : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(days == value ? .isSelected : [])
            }
        }
        .phoneGlass(radius: PD.chipHeight / 2)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private var hero: some View {
        boxed {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: PD.gap) {
                    minutes
                    Spacer(minLength: PD.gap)
                    figures
                }
                VStack(alignment: .leading, spacing: PD.gap) { minutes; figures }
            }
        }
    }

    private var minutes: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(c.minutes)").font(.system(size: 52, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(palette.tint).lineLimit(1).fixedSize()
            Text(T("хвилин музики")).font(.subheadline).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var figures: some View {
        VStack(alignment: .leading, spacing: PD.tight) {
            figure("play.fill", c.streams, T("{0} прослуховувань", c.streams))
            figure("music.note", c.songs.count, T("Пісні") + " \(c.songs.count)")
            figure("music.mic", c.artists.count, T("Виконавці") + " \(c.artists.count)")
        }
    }

    private func figure(_ symbol: String, _ value: Int, _ spoken: String) -> some View {
        HStack(spacing: PD.tight) {
            Image(systemName: symbol).font(.footnote).foregroundStyle(.secondary).frame(width: 18)
            Text("\(value)").font(.callout.monospacedDigit())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private func playTop(from index: Int) {
        let tracks = c.songs.prefix(50).compactMap { historyTrack($0.0, library: library) }
        if index < tracks.count { player.play(tracks, startAt: index) }
    }

    private func art(_ song: Song, side: CGFloat, radius: CGFloat) -> some View {
        RemoteImage(url: YTParser.resize(song.thumbnail, 240))
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    @ViewBuilder private var firstSong: some View {
        if let top = c.songs.first {
            block(T("Ваша пісня №1")) {
                Button { playTop(from: 0) } label: {
                    HStack(spacing: PD.gap) {
                        art(top.0, side: 72, radius: 10)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(top.0.title).font(.headline).lineLimit(2)
                            Text(top.0.artistText).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                            Text(T("{0} разів", top.1)).font(.footnote.weight(.semibold)).foregroundStyle(palette.tint)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(PD.gap + 4)
                    .background(PhoneCardFill(radius: PD.panelRadius))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private var topSongs: some View {
        if c.songs.count >= 2 {
            block(T("Ваш топ пісень")) {
                Button { playTop(from: 0) } label: {
                    Text(T("Слухати ваш топ")).font(.subheadline.weight(.semibold)).foregroundStyle(palette.tint)
                        .frame(minHeight: PD.hit)
                }
                .buttonStyle(.plain)
                VStack(spacing: 0) {
                    let top = Array(c.songs.prefix(5).enumerated())
                    ForEach(top, id: \.offset) { i, item in
                        Button { playTop(from: i) } label: {
                            HStack(spacing: PD.gap) {
                                Text("\(i + 1)").font(.headline.monospacedDigit()).foregroundStyle(.secondary)
                                    .frame(width: 24)
                                art(item.0, side: PD.rowArt, radius: PD.rowArtRadius)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.0.title).font(.body).lineLimit(1)
                                    Text(item.0.artistText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: PD.tight)
                                Text("\(item.1)").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, PD.gap).frame(minHeight: PD.trackRow)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if i < top.count - 1 { Divider().overlay(palette.hairline).padding(.leading, 84) }
                    }
                }
                .background(PhoneCardFill(radius: PD.panelRadius))
            }
        }
    }

    @ViewBuilder private var topArtists: some View {
        if let first = c.artists.first {
            block(T("Ваші улюблені виконавці")) {
                VStack(spacing: PD.tight) {
                    ForEach(Array(c.artists.prefix(5).enumerated()), id: \.offset) { i, artist in
                        HStack(spacing: PD.gap) {
                            Text("\(i + 1)").font(.headline.monospacedDigit()).foregroundStyle(.secondary).frame(width: 24)
                            Text(artist.0).font(.body.weight(.semibold)).lineLimit(1)
                            Spacer(minLength: PD.tight)
                            Text(T("{0} хв", artist.1 / 60_000)).font(.footnote).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, PD.gap)
                        .frame(minHeight: PD.rowArt)
                        .background(alignment: .leading) {
                            GeometryReader { geo in
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(palette.tint.opacity(0.16))
                                    .frame(width: geo.size.width * CGFloat(artist.1) / CGFloat(max(1, first.1)))
                                    .padding(.vertical, 4)
                            }
                        }
                    }
                }
                .padding(PD.tight)
                .background(PhoneCardFill(radius: PD.panelRadius))
            }
        }
    }

    private var peakHour: Int { c.hours.indices.max { c.hours[$0] < c.hours[$1] } ?? 21 }
    private var peakDay: Int { c.weekdays.indices.max { c.weekdays[$0] < c.weekdays[$1] } ?? 0 }

    private var listening: some View {
        let peak = peakHour, day = peakDay
        let high = max(1, c.hours[peak]), highDay = max(1, c.weekdays[day])
        return block(T("Ви слухали")) {
            boxed {
                HStack {
                    Spacer()
                    Text(String(format: "%02d:00 – %02d:00", peak, (peak + 1) % 24)).font(.callout.monospacedDigit())
                }
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(c.hours.indices, id: \.self) { i in
                        Capsule().fill(palette.tint.opacity(i == peak ? 1 : 0.35))
                            .frame(maxWidth: .infinity)
                            .frame(height: 4 + 60 * CGFloat(c.hours[i]) / CGFloat(high))
                            .accessibilityLabel("\(i):00").accessibilityValue(T("{0} хв", c.hours[i] / 60_000))
                    }
                }
                .frame(height: 64, alignment: .bottom)
                HStack { Text("00"); Spacer(); Text("06"); Spacer(); Text("12"); Spacer(); Text("18"); Spacer(); Text("23") }
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                HStack(alignment: .bottom, spacing: PD.tight) {
                    ForEach([1, 2, 3, 4, 5, 6, 0], id: \.self) { i in
                        VStack(spacing: 4) {
                            Capsule().fill(palette.tint.opacity(i == day ? 1 : 0.35))
                                .frame(height: 4 + 36 * CGFloat(c.weekdays[i]) / CGFloat(highDay))
                            Text(AccountView.weekdayName(i)).font(.caption2).lineLimit(1).minimumScaleFactor(0.6)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(AccountView.weekdayName(i))
                        .accessibilityValue(T("{0} хв", c.weekdays[i] / 60_000))
                    }
                }
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                Label(T("Повтори") + "  \(max(0, c.streams - c.songs.count))", systemImage: "repeat")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var persona: some View {
        let peak = peakHour
        let kind: (String, String) = peak >= 5 && peak <= 11 ? (T("Ранкова пташка"), "sun.max.fill")
            : peak >= 12 && peak <= 17 ? (T("Денний слухач"), "bolt.fill")
            : peak >= 18 && peak <= 22 ? (T("Вечірній мрійник"), "sparkles") : (T("Нічна сова"), "moon.stars.fill")
        return block(T("Який ви слухач")) {
            boxed {
                HStack(spacing: PD.gap) {
                    Image(systemName: kind.1).font(.title3).foregroundStyle(palette.tint)
                        .frame(width: PD.hit, height: PD.hit)
                        .background(palette.tint.opacity(0.18), in: Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(kind.0).font(.headline)
                        Text(T("Найбільше музики · {0}", AccountView.weekdayName(peakDay))).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Text(streakSentence(c.streak)).font(.footnote.weight(.semibold))
            }
        }
    }
}

private struct MusicAgeGame: View {
    let age: Int
    let count: Int
    @State private var revealed = false
    @State private var guess = 25

    var body: some View {
        VStack(alignment: .leading, spacing: PD.gap) {
            Text(T("Музичний вік")).font(.headline).accessibilityAddTraits(.isHeader)
            Text(T("Скільки вам за музичним смаком?")).font(.subheadline).foregroundStyle(.secondary)
            Text(verbatim: "\(revealed ? age : guess)").font(.largeTitle.bold().monospacedDigit())
                .contentTransition(.numericText())
            if revealed {
                Text(age == guess ? T("Влучно!") : T("Ваш прогноз: {0}", guess)).font(.subheadline.bold()).transition(.phoneFade)
            }
            HStack(spacing: PD.gap) {
                Button { withAnimation(PM.quick) { guess = max(0, guess - 1) } } label: { Image(systemName: "minus") }
                    .buttonStyle(.pmIcon).disabled(revealed).accessibilityLabel(T("Менше"))
                Button { withAnimation(PM.quick) { guess = min(150, guess + 1) } } label: { Image(systemName: "plus") }
                    .buttonStyle(.pmIcon).disabled(revealed).accessibilityLabel(T("Більше"))
                Spacer()
                Button(revealed ? T("Ще раз") : T("Перевірити")) { withAnimation(PM.standard) { revealed.toggle() } }
                    .buttonStyle(.pmPrimary)
            }
            .buttonRepeatBehavior(.enabled)
            Text(T("Уявімо, що в рік виходу типової пісні вам було 16. Це гра. Пісень із роком: {0}.", count))
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}
