import SwiftUI

/// The local library never enters the artist-catalogue fetch. Refreshing rotates the mix sources.
struct PhoneTasteHome: View {
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerController
    @ObservedObject private var taste = PhoneTaste.shared
    @Environment(\.dynamicTypeSize) private var type
    @AppStorage("phone.offline") private var offline = false
    @AppStorage("phone.region") private var region = "global"
    @Environment(\.scenePhase) private var phase
    @Environment(\.phoneHot) private var hot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var feed = HomeFeed.shared
    @State private var selecting = false
    @State private var loading = false
    private struct Request: Equatable {
        let profile: String
        let offline: Bool
        let region: String
        let artists: [TasteArtist]
        let refresh: Int
    }
    @State private var loaded: Request?
    @State private var retry = 0
    @State private var history: [Song] = []
    @State private var frequent: [Song] = []
    var palette = PhonePalette()
    let refresh: Int
    let openSearch: () -> Void
    let openLibrary: () -> Void

    var body: some View {
        let blocked = Set(taste.hidden.map(\.id))
        let request = Request(profile: taste.profileID, offline: offline,
                              region: region, artists: taste.artists, refresh: refresh + retry)
        let recent = TasteMix.weave([history], excluding: blocked, limit: 12)
        let repeatSongs = TasteMix.weave([frequent], excluding: blocked, limit: 12)
        let liked = TasteMix.weave([music.liked], excluding: blocked, limit: 30)
        let choices = feed.mixes
        let picks = feed.picks.filter { !blocked.contains($0.id) }
        let discoveries = feed.discoveries.filter { !blocked.contains($0.id) }
        let related = TasteArtist.unique(choices.flatMap(\.related)).filter { a in !taste.artists.contains { $0.matches(a) } }
        let quickIDs = Set(picks.prefix(4).map(\.id))
        let displayRecent = recent.filter { !quickIDs.contains($0.id) }
        let displayLiked = liked.filter { !quickIDs.contains($0.id) }
        LazyVStack(alignment: .leading, spacing: palette.dense ? 14 : 18) {
            if taste.artists.isEmpty {
                Button { selecting = true } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "person.2.fill").font(.headline)
                        Text(T("Кого ви слухаєте?")).font(.subheadline.bold())
                        Spacer(minLength: 0)
                        Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(palette.tint)
                    }.frame(minHeight: 44).padding(.horizontal, 14).padding(.vertical, 3).phoneGlass(radius: PD.cardRadius)
                }.buttonStyle(.plain).padding(.horizontal)
            }
            if !taste.pins.isEmpty { songs(T("Закріплене"), taste.pins) }
            if !picks.isEmpty {
                featured(choices, picks: picks, repeats: repeatSongs, blocked: blocked)
                if picks.count > 1 { quickPicks(picks) }
            } else if loading {
                ProgressView().frame(maxWidth: .infinity).transition(.phoneFade)
            }
            if !taste.artists.isEmpty {
                artistRow(T("Ваші виконавці"), editable: true, taste.artists.map { artist in
                    choices.first(where: { $0.artist.matches(artist) })?.artist ?? artist
                })
                if !offline && !loading && choices.allSatisfy({ $0.songs.isEmpty }) {
                    Button(T("Спробувати ще раз")) { retry += 1 }.padding(.horizontal).transition(.phoneFade)
                }
            }
            if !discoveries.isEmpty { songs(T("Схожі"), discoveries) }
            if !related.isEmpty { artistRow(T("Подібні виконавці"), Array(related.prefix(12))) }
            if !displayRecent.isEmpty { songs(T("Нещодавно слухали"), displayRecent) }
            if !displayLiked.isEmpty { songs(T("Вподобані"), Array(displayLiked.prefix(12))) }
            HomeTrackShelf(title: T("Нещодавно додані"), tracks: Array(library.tracks.reversed().prefix(8)))
        }
        .animation(PM.standard, value: loading)
        .animation(PM.standard, value: picks.isEmpty)
        .task(id: request) { await fetch(request) }
        .onChange(of: phase) { _, new in if new == .active && loaded == nil { retry += 1 } }
        .onAppear {
            feed.load(profile: taste.profileID)
            history = music.history
            frequent = HomeRecommendations.frequentSongs(plays: music.plays, songs: music.songs, limit: 24)
            feed.recompute(inputs)
            feed.applyPending()
            // The first quick picks are what a tap here plays: have their addresses (and the first one's sound) ready.
            player.preheat(Array(feed.picks.prefix(4)))
        }
        .onChange(of: music.playsVersion, initial: true) { _, _ in
            // Rank only when the play log changes; comparing the log itself costs more than ranking.
            history = music.history
            frequent = HomeRecommendations.frequentSongs(plays: music.plays, songs: music.songs, limit: 24)
            feed.remember(inputs)
        }
        .fullScreenCover(isPresented: $selecting) { PhoneTastePicker().scrollIndicators(.hidden, axes: .vertical) }
    }

    private var inputs: HomeFeed.Inputs {
        HomeFeed.Inputs(artists: taste.artists, rotation: refresh + retry, history: history, frequent: frequent,
                        liked: music.liked, pins: taste.pins, hidden: Set(taste.hidden.map(\.id)),
                        likedAt: music.likedAt, plays: heardPlays.plays, songs: heardPlays.songs)
    }

    /// The statistics when they can be read, otherwise the local taste log (never both: plays would count twice).
    private var heardPlays: (plays: [PlayRecord], songs: [String: Song]) {
        music.statsUnavailable ? TasteLog.shared.history : (music.plays, music.songs)
    }

    /// The artists the mixes are made from: the most listened to, with the chosen ones as the base, and one new one.
    private func sources(_ seeds: [TasteArtist], round: Int) -> [TasteArtist] {
        let heard = heardPlays
        let signals = TasteSignals(seeds: seeds, plays: heard.plays, songs: heard.songs, liked: music.liked,
                                   likedAt: music.likedAt, hidden: Set(taste.hidden.map(\.id)))
        let aliases = TasteEngine.aliases(of: signals)
        var known: [String: TasteArtist] = [:]
        for song in Array(heard.songs.values) + music.liked {
            guard let key = TasteEngine.key(of: song, aliases: aliases), let ref = song.artists.first else { continue }
            if known[key]?.browseID == nil { known[key] = TasteArtist(name: ref.name, browseID: ref.id) }
        }
        let weights = TasteEngine.weights(signals)
        return TasteEngine.sources(weights: weights, seeds: seeds, related: feed.mixes.flatMap(\.related),
                                   round: round, known: known)
    }

    /// Autoplay after a queue started here also continues from the leading artists.
    private var tasteSeeds: [String] { feed.mixes.prefix(3).compactMap { $0.songs.first?.id } }

    private func playHere(_ tracks: [Song], startAt index: Int, shuffled: Bool = false) {
        player.playSongs(tracks, startAt: index, shuffled: shuffled, tasteSeeds: tasteSeeds)
    }

    /// Shown at the end of the "Mixes for you" title once a fresh set is ready; the set on screen never changes by itself.
    private var updateButton: some View {
        Button {
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { update() }
        } label: {
            Label(T("Оновити добірки"), systemImage: "arrow.clockwise")
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 14).frame(minHeight: 34).phoneGlass(radius: PD.heroRadius, interactive: true)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .transition(.opacity)
    }

    /// The person asked for the prepared set.
    private func update() {
        feed.applyPending()
        feed.recompute(inputs, force: true)
    }

    private func songs(_ title: String, _ tracks: [Song]) -> some View {
        ShelfView(shelf: Shelf(title: title, items: tracks.map(Item.song), style: .carousel))
    }

    @ViewBuilder private func featured(_ choices: [TasteMix], picks: [Song], repeats: [Song], blocked: Set<String>) -> some View {
        let otherMixes = choices.compactMap { choice -> TasteMix? in
            let songs = choice.songs.filter { !blocked.contains($0.id) }
            guard !songs.isEmpty, songs != picks else { return nil }
            return TasteMix(artist: choice.artist, songs: songs, related: [])
        }
        let showRepeats = repeats.count > 1 && repeats != picks
        if otherMixes.isEmpty && !showRepeats {
            if feed.freshReady {
                HStack { Spacer(minLength: 0); updateButton }.padding(.horizontal).transition(.phoneFade)
            }
            singleMix(picks)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center) {
                    Text(T("Мікси для вас")).font(.headline.bold()).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    updateButton.phoneReveal(feed.freshReady)
                }.frame(minHeight: 44).padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        mixCard(T("Для вас"), picks, mosaic: true)
                        ForEach(otherMixes) { mix in mixCard(mix.artist.name, mix.songs) }
                        if showRepeats { mixCard(T("Часто слухаєте"), repeats) }
                    }.padding(.horizontal)
                }
            }
        }
    }

    // One mix fills the row instead of leaving half of a carousel blank.
    private func singleMix(_ tracks: [Song]) -> some View {
        HStack(spacing: 6) {
            Button { playHere(tracks, startAt: 0) } label: {
                HStack(spacing: 12) {
                    RemoteImage(url: YTParser.resize(tracks.first?.thumbnail, 240))
                        .frame(width: 76, height: 76)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "play.fill").font(.caption).foregroundStyle(.black)
                                .frame(width: 25, height: 25).background(.white, in: Circle()).padding(5)
                        }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(T("Для вас")).font(.caption.bold()).foregroundStyle(palette.tint)
                        Text(tracks.first?.title ?? "").font(.headline).lineLimit(type.isAccessibilitySize ? nil : 2)
                        Text(tracks.first?.artistText ?? "").font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint(T("Відтворити"))
            if let song = tracks.first {
                Menu { SongMenu(song: song) } label: {
                    Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 44, height: 44)
                }.accessibilityLabel(T("Більше") + ", " + song.title)
            }
        }
        .padding(.horizontal)
    }

    private func mixCard(_ title: String, _ tracks: [Song], mosaic: Bool = false) -> some View {
        let width: CGFloat = type.isAccessibilitySize ? 184 : (palette.dense ? 122 : 144)
        return Button { playHere(tracks, startAt: 0) } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .bottomLeading) {
                    if mosaic && tracks.count >= 4 {
                        Grid(horizontalSpacing: 1, verticalSpacing: 1) {
                            ForEach(0..<2, id: \.self) { row in
                                GridRow {
                                    ForEach(0..<2, id: \.self) { col in
                                        RemoteImage(url: YTParser.resize(tracks[2 * row + col].thumbnail, 240))
                                            .frame(width: width / 2, height: width / 2)
                                    }
                                }
                            }
                        }
                    } else {
                        RemoteImage(url: YTParser.resize(tracks.first?.thumbnail, 420)).frame(width: width, height: width)
                    }
                    LinearGradient(colors: [.clear, palette.ink.opacity(0.05), .black.opacity(0.84)],
                                   startPoint: .top, endPoint: .bottom)
                    HStack(alignment: .bottom) {
                        Image(systemName: "waveform").font(.title2.bold())
                        Spacer()
                        Image(systemName: "play.fill").font(.footnote)
                            .foregroundStyle(.black).frame(width: 34, height: 34).background(.white, in: Circle())
                    }.padding(12).foregroundStyle(.white)
                }.frame(width: width, height: width).clipShape(RoundedRectangle(cornerRadius: palette.dense ? 10 : 18))
                Text(title).font(.headline).lineLimit(type.isAccessibilitySize ? nil : 2)
                Text(tracks.prefix(3).map(\.title).joined(separator: " • "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }.frame(width: width, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(T("Відтворити") + ", " + title)
    }

    private func quickPicks(_ tracks: [Song]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(T("Швидкий вибір")).font(.headline.bold())
                Spacer()
                Button {
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { feed.refreshPicks(inputs) }
                } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 44, height: 44).phoneGlass(radius: PD.cardRadius)
                }.accessibilityLabel(T("Оновити"))
                Button { playHere(tracks, startAt: 0, shuffled: true) } label: {
                    Image(systemName: "shuffle").frame(width: 44, height: 44).phoneGlass(radius: PD.cardRadius)
                }.accessibilityLabel(T("Перемішати"))
            }.padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 18) {
                    ForEach(Array(stride(from: 0, to: min(16, tracks.count), by: 4)), id: \.self) { start in
                        VStack(spacing: palette.dense ? 6 : 10) {
                            ForEach(start..<min(start + 4, tracks.count), id: \.self) { index in
                                let song = tracks[index]
                                HStack(spacing: 4) {
                                    Button { playHere(tracks, startAt: index) } label: {
                                        SongRow(song: song)
                                    }.buttonStyle(.plain)
                                    Menu { SongMenu(song: song) } label: {
                                        Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 44, height: 44)
                                    }.accessibilityLabel(T("Більше") + ", " + song.title)
                                }
                            }
                        }.containerRelativeFrame(.horizontal) { length, _ in length * 0.89 }
                    }
                }.scrollTargetLayout().padding(.horizontal)
            }.scrollTargetBehavior(.viewAligned)
        }
    }

    private func artistRow(_ title: String, editable: Bool = false, _ artists: [TasteArtist]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.headline.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                if editable {
                    Button { selecting = true } label: {
                        Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44)
                    }.accessibilityLabel(T("Редагувати") + " · " + T("Ваші виконавці"))
                }
            }.padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(artists) { artist in
                        NavigationLink(value: MusicRoute.performer(artist)) { portrait(artist) }
                    }
                }.buttonStyle(.plain).padding(.horizontal)
            }
        }
    }

    private func portrait(_ artist: TasteArtist) -> some View {
        VStack {
            TastePortrait(artist: artist)
            Text(artist.name).font(.subheadline.bold()).lineLimit(2).multilineTextAlignment(.center)
        }.frame(width: type.isAccessibilitySize ? 136 : (palette.dense ? 74 : 90))
            .contentShape(Rectangle())
    }

    private func fetch(_ request: Request) async {
        guard loaded != request else { return }
        let artists = request.artists
        if let previous = loaded, previous.profile != request.profile { feed.load(profile: request.profile) }
        if request.offline || loaded.map({ $0.profile == request.profile && $0.artists != artists }) == true {
            feed.clear()
            loaded = nil
        }
        // A fresh saved set needs no network, unless the person pulled to refresh or an artist has no mix yet.
        let pulled = loaded.map { $0.refresh != request.refresh } ?? false
        // A saved set that shares no artist with the chosen ones belongs to another choice.
        let missing = !artists.isEmpty && !feed.mixes.contains { mix in artists.contains { $0.id == mix.id } }
        feed.recompute(inputs, force: pulled)
        guard feed.stale || pulled || missing else { loaded = request; loading = false; return }
        loading = true
        guard phase != .background, !hot, !PhonePolicy.offline, !PhonePolicy.deferExtras else { loading = false; return }
        let selection = sources(artists, round: request.refresh + feed.pickRound)
        var fetched: [TasteMix] = []
        await withTaskGroup(of: TasteMix.self) { tasks in
            var pending = selection.makeIterator()
            for _ in 0..<(PhonePolicy.energySaving ? 1 : 2) {
                if let artist = pending.next() { tasks.addTask { await TasteMix.fetch(artist) } }
            }
            for await mix in tasks {
                guard !Task.isCancelled, !PhonePolicy.deferExtras, artists == taste.artists else { tasks.cancelAll(); return }
                fetched.append(mix)
                if let artist = pending.next() { tasks.addTask { await TasteMix.fetch(artist) } }
            }
        }
        guard !Task.isCancelled, artists == taste.artists else { return }
        guard !PhonePolicy.deferExtras else { loading = false; return }
        feed.recompute(inputs)
        await feed.offer(TasteMix.ordered(fetched, for: selection), visible: phase == .active)
        guard !Task.isCancelled else { return }
        if pulled { update() }
        loaded = request
        loading = false
    }
}
