import SwiftUI

/// The local library never enters the artist-catalogue fetch. Refreshing rotates the mix sources.
struct PhoneTasteHome: View {
    @EnvironmentObject private var music: MusicLibrary
    @ObservedObject private var log = PlayLog.shared // redraws when a song is added to the log
    @EnvironmentObject private var library: LibraryStore
    /// Actions only (P4): Home was rebuilt, every shelf recomputed, on each playback event.
    private var player: PlayerController? { PlayerController.shared }
    private static var preheated: (ids: [String], at: Date)?

    /// New songs at once, the same ones again after five minutes.
    private static func preheatDue(_ ids: [String]) -> Bool {
        if let last = preheated, last.ids == ids, Date().timeIntervalSince(last.at) < 300 { return false }
        preheated = (ids, Date())
        return true
    }
    @ObservedObject private var taste = PhoneTaste.shared
    @ObservedObject private var downloads = Downloads.shared
    @Environment(\.dynamicTypeSize) private var type
    @AppStorage("phone.offline") private var offline = false
    @AppStorage("phone.region") private var region = "global"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var feed = HomeFeed.shared
    @ObservedObject private var filter = RussianFilter.shared
    @AppStorage(Customize.sectionsKey) private var sectionOrder = ""
    @AppStorage(Customize.hiddenKey) private var hiddenSections = ""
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
    @State private var picksHeight: CGFloat = 0
    /// Home is the screen in front (not another tab, not under the player).
    @Environment(\.tabPlayer) private var tabPlayer
    @Environment(\.snowSeen) private var selectedTab
    private var front: Bool { selectedTab && tabPlayer?.mounted != true }
    /// The play log changed while Home was not looked at.
    @State private var stale = false
    @AppStorage(HomeTiles.key) private var savedTiles = ""
    @AppStorage(HomeTiles.styleKey) private var sectionStyles = ""
    @ObservedObject var edit = HomeEditSession.shared
    @ObservedObject var editing = HomeEditRequest.shared
    @State private var history: [Song] = []
    @State private var ranking: Task<Void, Never>?
    @State private var frequent: [Song] = []
    var palette = PhonePalette()
    var scrolling = false
    let refresh: Int
    let openSearch: () -> Void
    let openLibrary: () -> Void
    /// ↻ also asks for fresh YouTube Music shelves, which pulling down used to do.
    var reload: () -> Void = {}
    /// The YouTube Music section: the last of the sections.
    var mixes: AnyView? = nil

    var body: some View {
        let _ = Diag.mark("home")
        #if DEBUG
        let _ = BodyChanges.on ? Self._printChanges() : ()
        #endif
        let blocked = Set(taste.hidden.map(\.id))
        let request = Request(profile: taste.profileID, offline: offline,
                              region: region, artists: taste.artists, refresh: refresh + retry)
        let recent = TasteMix.weave([filter.allowed(history)], excluding: blocked, limit: 12)
        let repeatSongs = TasteMix.weave([filter.allowed(frequent)], excluding: blocked, limit: 12)
        let liked = TasteMix.weave([filter.allowed(music.liked)], excluding: blocked, limit: 30)
        let choices = feed.mixes.filter { !filter.blocks($0.artist) }
        let picks = filter.allowed(feed.picks).filter { !blocked.contains($0.id) }
        let discoveries = filter.allowed(feed.discoveries).filter { !blocked.contains($0.id) }
        let related = TasteArtist.unique(choices.flatMap(\.related))
            .filter { a in !taste.artists.contains { $0.matches(a) } && !filter.blocks(a) }
        let quickIDs = Set(picks.prefix(4).map(\.id))
        let displayRecent = recent.filter { !quickIDs.contains($0.id) }
        let displayLiked = liked.filter { !quickIDs.contains($0.id) }
        LazyVStack(alignment: .leading, spacing: palette.dense ? 14 : 18) {
            if editing.active {
                HomeEditContent(face: { tileFace($0) }, thumbs: { section in
                    thumbs(section, picks: picks, choices: choices, discoveries: discoveries,
                           related: related, recent: displayRecent, liked: displayLiked)
                })
            } else {
                // Order and visibility: Settings → Customization.
                let shown = HomeSection.visible(order: sectionOrder, hidden: hiddenSections)
                let entry = shown.first {
                    titled($0, picks: picks, choices: choices, repeats: repeatSongs, blocked: blocked,
                           discoveries: discoveries, related: related, recent: displayRecent, liked: displayLiked)
                }
                ForEach(shown, id: \.self) { section in
                    Group {
                    // What has a title here is repeated in `titled`: change both.
                    switch section {
                    case .quick: quickAccess
                    case .pins:
                        if !taste.pins.isEmpty { songs(T("Закріплене"), taste.pins, .pins) }
                    case .mixes:
                        if !picks.isEmpty {
                            featured(choices, picks: picks, repeats: repeatSongs, blocked: blocked)
                        } else if loading {
                            PhoneLoading().transition(.phoneFade)
                        }
                        // The choice from the first launch is changed in Settings only; Home just offers a retry when it gave nothing.
                        if !taste.artists.isEmpty && !offline && !loading && choices.allSatisfy({ $0.songs.isEmpty }) {
                            Button(T("Спробувати ще раз")) { retry += 1 }.padding(.horizontal, PD.margin).transition(.phoneFade)
                        }
                    case .picks:
                        if picks.count > 1 { quickPicks(picks) }
                    case .discoveries:
                        if !discoveries.isEmpty { songs(T("Схожі"), discoveries, .discoveries) }
                    case .related:
                        if !related.isEmpty { artistRow(T("Подібні виконавці"), Array(related.prefix(12))) }
                    case .recent:
                        if !displayRecent.isEmpty { songs(T("Нещодавно слухали"), displayRecent, .recent) }
                    case .liked:
                        if !displayLiked.isEmpty { songs(T("Вподобані"), Array(displayLiked.prefix(12)), .liked) }
                    case .added:
                        HomeTrackShelf(title: T("Нещодавно додані"),
                                       tracks: Array(library.tracks.reversed().lazy.filter { !filter.blocks($0) }.prefix(8)))
                    }
                    }
                    .environment(\.sectionEditEntry, section == entry ? { openEdit() } : nil)
                }
                if let mixes { mixes }
                // Only when no section has a title (e.g. only the tiles): a quiet line.
                if entry == nil {
                    Button { openEdit() } label: {
                        Label(T("Змінити Головну"), systemImage: "square.grid.2x2").font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: PD.hit)
                    }
                    .foregroundStyle(.secondary)
                }
            }
        }
        // A long press on an empty spot, as on the iPhone's home screen.
        .background {
            if !editing.active {
                Color.clear.contentShape(Rectangle()).onLongPressGesture { beginEdit() }
            }
        }
        .animation(PM.standard, value: editing.active)
        // Saved by the session; assigned here too, so that this storage does not show the old values.
        .onChange(of: edit.written) { _, changes in
            if let value = changes[HomeTiles.key] { savedTiles = value }
            if let value = changes[HomeTiles.styleKey] { sectionStyles = value }
            if let value = changes[Customize.sectionsKey] { sectionOrder = value }
            if let value = changes[Customize.hiddenKey] { hiddenSections = value }
        }
        .animation(PM.standard, value: loading)
        .task(id: request) { await fetch(request) }
        // A notification, not `scenePhase`: reading that rebuilt every shelf each time Control Center was opened.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            if loaded == nil { retry += 1 }
        }
        .onAppear {
            feed.load(profile: taste.profileID)
            // The first time on the spot, so that Home does not come up empty.
            if history.isEmpty {
                history = music.history
                frequent = HomeRecommendations.frequentSongs(plays: music.plays, songs: music.songs, limit: 24)
            } else {
                rankPlays()
            }
            feed.recompute(inputs)
            feed.applyPending()
            // The first quick picks and the latest songs are what a tap here plays: have their addresses (and the first
            // one's sound) ready.
            // Not on every return to Home: the same songs were asked for again and again, over the radio too.
            let next = Array(feed.picks.prefix(4)) + Array(history.prefix(2))
            if Self.preheatDue(next.map(\.id)) { player?.preheat(next) }
        }
        .onChange(of: music.playsVersion, initial: true) { _, _ in
            // Rank only when the play log changes; comparing the log itself costs more than ranking. And not under
            // the player: it was done there a second after each song started, and the frames were late.
            if front || history.isEmpty { rankPlays() } else { stale = true }
        }
        .background {
            // No observation of the player in the body that filters and weaves all the shelves.
            if stale && selectedTab { ResumeHomeRanking(model: tabPlayer, resume: rankPlays) }
        }
        .onChange(of: scrolling || editing.active, initial: true) { _, hold in
            feed.holdRanking(hold)
            if !hold && stale && front { rankPlays() }
        }
        .onDisappear { ranking?.cancel(); feed.holdRanking(false) }
    }

    /// Two passes over the whole play log: off the main thread, from a copy.
    private func rankPlays() {
        guard !scrolling && !editing.active else { stale = true; return }
        stale = false
        let owner = taste.profileID
        let plays = music.plays, songs = music.songs
        ranking?.cancel()
        ranking = Task { @MainActor in
            let ranked = await Task.detached(priority: .utility) {
                (MusicLibrary.recent(plays, songs), HomeRecommendations.frequentSongs(plays: plays, songs: songs, limit: 24))
            }.value
            guard !Task.isCancelled, owner == taste.profileID else { return }
            guard front, !scrolling && !editing.active else { stale = true; return }
            // The same songs in the same order are not put in again: all of Home was laid out for it, at every song.
            withTransaction(Transaction(animation: nil)) {
                if ranked.0.map(\.id) != history.map(\.id) { history = ranked.0 }
                if ranked.1.map(\.id) != frequent.map(\.id) { frequent = ranked.1 }
            }
            feed.remember(inputs, owner: owner)
        }
    }

    private var inputs: HomeFeed.Inputs {
        HomeFeed.Inputs(artists: taste.artists, rotation: refresh + retry, history: history, frequent: frequent,
                        liked: music.liked, pins: taste.pins, hidden: Set(taste.hidden.map(\.id)),
                        likedAt: music.likedAt, plays: heardPlays.plays, songs: heardPlays.songs)
    }

    /// The statistics when they can be read, otherwise the local taste log (never both: plays would count twice).
    private var heardPlays: (plays: [PlayRecord], songs: [String: Song]) {
        music.statsUnavailable ? music.tasteLog.history : (music.plays, music.songs)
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
                                   round: round, known: known).filter { !filter.blocks($0) }
    }

    /// Autoplay after a queue started here also continues from the leading artists.
    private var tasteSeeds: [String] { feed.mixes.prefix(3).compactMap { filter.allowed($0.songs).first?.id } }

    private func playHere(_ tracks: [Song], startAt index: Int, shuffled: Bool = false) {
        player?.playSongs(tracks, startAt: index, shuffled: shuffled, tasteSeeds: tasteSeeds)
    }

    /// Shown at the end of the "Mixes for you" title once a fresh set is ready; the set on screen never changes by itself.
    private var updateButton: some View {
        Button {
            withAnimation(reduceMotion ? nil : PM.standard) { update() }
        } label: {
            Image(systemName: "arrow.clockwise")
        }
        .buttonStyle(.pmIcon)
        .accessibilityLabel(T("Оновити добірки"))
        .transition(.opacity)
    }

    /// The person asked for the prepared set.
    private func update() {
        feed.applyPending()
        feed.recompute(inputs, force: true)
    }

    @ViewBuilder private func songs(_ title: String, _ tracks: [Song], _ section: HomeSection) -> some View {
        if HomeTiles.listSections(sectionStyles).contains(section.rawValue) {
            VStack(alignment: .leading, spacing: PD.gap) {
                PhoneSectionHeader(title)
                    .contextMenu { editButton }
                VStack(spacing: palette.dense ? 6 : 10) {
                    ForEach(Array(tracks.prefix(5).enumerated()), id: \.element.id) { index, song in
                        Button { playHere(tracks, startAt: index) } label: { SongRow(song: song, marksDownload: true) }
                            .buttonStyle(.plain)
                            .accessibilityActions { SongMenu(song: song, flat: true) }
                    }
                }
                .padding(.horizontal, PD.margin)
            }
        } else {
            ShelfView(shelf: Shelf(title: title, items: tracks.map(Item.song), style: .carousel))
        }
    }

    private func openEdit() {
        edit.toTop = true
        beginEdit()
    }

    /// Whether the section draws a title now, the conditions of the switch in `body`.
    private func titled(_ section: HomeSection, picks: [Song], choices: [TasteMix], repeats: [Song],
                        blocked: Set<String>, discoveries: [Song], related: [TasteArtist],
                        recent: [Song], liked: [Song]) -> Bool {
        switch section {
        case .quick: return false
        case .pins: return !filter.allowed(taste.pins).isEmpty
        case .mixes:
            guard !picks.isEmpty else { return false }
            let parts = featuredParts(choices, picks: picks, repeats: repeats, blocked: blocked)
            return !parts.others.isEmpty || parts.showRepeats
        case .picks: return picks.count > 1
        case .discoveries: return !discoveries.isEmpty
        case .related: return !related.isEmpty
        case .recent: return !recent.isEmpty
        case .liked: return !liked.isEmpty
        case .added: return library.tracks.contains { !filter.blocks($0) }
        }
    }

    /// The mixes besides «For you», and whether «Often played» has its own card.
    private func featuredParts(_ choices: [TasteMix], picks: [Song], repeats: [Song],
                               blocked: Set<String>) -> (others: [TasteMix], showRepeats: Bool) {
        let others = choices.compactMap { choice -> TasteMix? in
            let songs = filter.allowed(choice.songs).filter { !blocked.contains($0.id) }
            guard !songs.isEmpty, songs != picks else { return nil }
            return TasteMix(artist: choice.artist, songs: songs, related: [])
        }
        return (others, repeats.count > 1 && repeats != picks)
    }

    private var editButton: some View {
        Button { beginEdit() } label: { Label(T("Змінити Головну"), systemImage: "pencil") }
    }

    private func beginEdit() {
        withAnimation(PM.standard) { edit.begin(automaticTiles: automaticTiles) }
    }

    /// Four covers from what the section holds now, for its folded card.
    private func thumbs(_ section: HomeSection, picks: [Song], choices: [TasteMix], discoveries: [Song],
                        related: [TasteArtist], recent: [Song], liked: [Song]) -> [HomeThumb] {
        func covers(_ songs: [Song]) -> [HomeThumb] { songs.prefix(4).map { HomeThumb(url: $0.thumbnail) } }
        switch section {
        case .quick: return []
        case .pins: return covers(taste.pins)
        case .mixes: return covers(([picks] + choices.map(\.songs)).compactMap(\.first))
        case .picks: return covers(picks)
        case .discoveries: return covers(discoveries)
        case .related: return related.prefix(4).map { HomeThumb(url: $0.thumbnail, round: true) }
        case .recent: return covers(recent)
        case .liked: return covers(liked)
        case .added:
            return library.tracks.reversed().lazy.filter { !filter.blocks($0) }.prefix(4).map { HomeThumb(track: $0) }
        }
    }

    @ViewBuilder private func featured(_ choices: [TasteMix], picks: [Song], repeats: [Song], blocked: Set<String>) -> some View {
        let parts = featuredParts(choices, picks: picks, repeats: repeats, blocked: blocked)
        let otherMixes = parts.others, showRepeats = parts.showRepeats
        if otherMixes.isEmpty && !showRepeats {
            if feed.freshReady {
                HStack { Spacer(minLength: 0); updateButton }.padding(.horizontal, PD.margin).transition(.phoneFade)
            }
            singleMix(picks)
        } else {
            VStack(alignment: .leading, spacing: PD.gap) {
                PhoneSectionHeader(title: T("Мікси для вас")) {
                    updateButton.phoneReveal(feed.freshReady)
                }.frame(minHeight: PD.hit)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        mixCard(T("Для вас"), picks)
                        ForEach(otherMixes) { mix in mixCard(mix.artist.shownName, mix.songs) }
                        if showRepeats { mixCard(T("Часто слухаєте"), repeats) }
                    }.padding(.horizontal, PD.margin)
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
                        Text(tracks.first?.title ?? "").font(PT.card).lineLimit(type.isAccessibilitySize ? nil : 2)
                        Text(tracks.first?.artistText ?? "").font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint(T("Відтворити"))
            if let song = tracks.first {
                Menu { SongMenu(song: song, flat: true) } label: {
                    Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 44, height: 44)
                }.accessibilityLabel(T("Більше") + ", " + song.title)
            }
        }
        .padding(.horizontal, PD.margin)
    }

    private func mixCard(_ title: String, _ tracks: [Song]) -> some View {
        let width: CGFloat = type.isAccessibilitySize ? 190 : palette.dense ? 132 : 156
        return Button { playHere(tracks, startAt: 0) } label: {
            VStack(alignment: .leading, spacing: PD.tight) {
                RemoteImage(url: YTParser.resize(tracks.first?.thumbnail, 420))
                    .frame(width: width, height: width)
                    .clipShape(RoundedRectangle(cornerRadius: PD.heroRadius, style: .continuous))
                Text(title).font(PT.card).lineLimit(type.isAccessibilitySize ? nil : 1)
                Text(mixSubtitle(tracks)).font(PT.cardSub).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
            }.frame(width: width, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            ControlGroup {
                Button { playHere(tracks, startAt: 0) } label: { Label(T("Слухати"), systemImage: "play") }
                Button { playHere(tracks, startAt: 0, shuffled: true) } label: { Label(T("Перемішати"), systemImage: "shuffle") }
                if let first = tracks.first {
                    Button { player?.playRadio(first) } label: { Label(T("Радіо"), systemImage: "dot.radiowaves.left.and.right") }
                }
            }
        } preview: {
            MenuPreview(artwork: tracks.first?.thumbnail, title: title, subtitle: mixSubtitle(tracks))
        }
        .accessibilityLabel(T("Відтворити") + ", " + title)
    }

    /// "Artist and N more" under a mix.
    private func mixSubtitle(_ tracks: [Song]) -> String {
        var names: [String] = []
        for song in tracks {
            if let name = song.artists.first?.name, !names.contains(name) { names.append(name) }
        }
        guard let first = names.first else { return "" }
        return names.count > 1 ? T("{0} і ще {1}", first, names.count - 1) : first
    }

    /// No half-empty row (F7.10): an odd count takes the history tile too, or gives up the last playlist.
    private var quickLists: ([UserPlaylist], Bool) {
        var lists = Array(music.playlists.sorted { $0.modified > $1.modified }.prefix(4))
        let odd = ((music.liked.isEmpty ? 0 : 1) + (downloads.songs.isEmpty ? 0 : 1) + lists.count) % 2 == 1
        let showHistory = odd && !history.isEmpty
        if odd, !showHistory, !lists.isEmpty { lists.removeLast() }
        return (lists, showHistory)
    }

    /// What Home showed before anything was arranged: liked, downloads, the latest playlists, two in a row.
    private var automaticTiles: [HomeTile] {
        let quick = quickLists
        var tiles: [HomeTile] = []
        if !music.liked.isEmpty { tiles.append(HomeTile(kind: .liked)) }
        if !downloads.songs.isEmpty { tiles.append(HomeTile(kind: .downloads)) }
        tiles += quick.0.map { HomeTile(kind: .playlist, ref: $0.id, title: $0.name) }
        if quick.1 { tiles.append(HomeTile(kind: .history)) }
        return tiles
    }

    /// The person's tiles; a playlist that was deleted since is left out.
    private var tiles: [HomeTile] {
        guard let saved = HomeTiles.decode(savedTiles) else { return automaticTiles }
        return saved.filter { tile in tile.kind != .playlist || music.playlists.contains { $0.id == tile.ref } }
    }

    @ViewBuilder private var quickAccess: some View {
        let rows = HomeTiles.rows(tiles, columns: type.isAccessibilitySize ? 1 : 2)
        if !rows.isEmpty {
            VStack(spacing: PD.tight) {
                ForEach(rows, id: \.first?.id) { row in
                    HStack(spacing: PD.tight) {
                        ForEach(row) { tile in
                            tileLink(tile)
                                .contextMenu {
                                    editButton
                                    Button {
                                        savedTiles = HomeTiles.encode(tiles.filter { $0.id != tile.id })
                                    } label: { Label(T("Відкріпити з головної"), systemImage: "pin.slash") }
                                }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, PD.margin)
        }
    }

    @ViewBuilder private func tileLink(_ tile: HomeTile) -> some View {
        switch tile.kind {
        case .liked:
            NavigationLink { LikedSongsView().phoneBack().phoneSurface() } label: { tileFace(tile) }
        case .downloads:
            NavigationLink { DownloadsView().phoneBack().phoneSurface() } label: { tileFace(tile) }
        case .history:
            NavigationLink { HistoryView().phoneBack().phoneSurface() } label: { tileFace(tile) }
        case .playlist:
            NavigationLink { UserPlaylistView(id: tile.ref).phoneBack().phoneSurface() } label: { tileFace(tile) }
        case .album:
            NavigationLink { BrowsePageView(browseId: tile.ref).phoneBack().phoneSurface() } label: { tileFace(tile) }
        case .artist:
            NavigationLink {
                BrowsePageView(browseId: tile.ref, expectedArtist: TasteArtist(name: tile.title, browseID: tile.ref))
                    .phoneSurface().phoneBack()
            } label: {
                tileFace(tile)
            }
        case .mix:
            Button {
                if let mix = feed.mixes.first(where: { $0.id == tile.ref }) { playHere(mix.songs, startAt: 0) }
            } label: {
                tileFace(tile)
            }
        }
    }

    /// The tile as it looks; the edit mode draws the same one.
    private func tileFace(_ tile: HomeTile) -> some View {
        quickTile(tile) {
            switch tile.kind {
            case .liked: quickSymbol("heart.fill")
            case .downloads: quickSymbol("arrow.down.circle.fill")
            case .history: quickSymbol("clock.fill")
            case .playlist:
                if let list = music.playlists.first(where: { $0.id == tile.ref }) { PlaylistCover(playlist: list) }
            case .album, .mix: RemoteImage(url: YTParser.resize(tile.thumbnail, 240))
            case .artist:
                TastePortrait(artist: TasteArtist(name: tile.title, browseID: tile.ref, thumbnail: tile.thumbnail))
            }
        }
    }

    private func quickSymbol(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.title3).foregroundStyle(palette.onTint)
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(palette.tint)
    }

    /// The cover sits flush with the left edge; both tiles of a row are equally tall and the name is centred.
    private func quickTile<Cover: View>(_ tile: HomeTile, @ViewBuilder cover: () -> Cover) -> some View {
        let side: CGFloat = tile.large ? 88 : PD.trackRow
        return HStack(spacing: PD.tight) {
            cover().frame(width: side, height: side).clipped()
            TileTitle(text: HomeTileText.title(tile), font: tile.large ? PT.tileLarge : PT.tile)
            Spacer(minLength: 0)
            if tile.large {
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.trailing, PD.gap).accessibilityHidden(true)
            }
        }
        .frame(minHeight: side, maxHeight: .infinity)
        .background(PhoneCardFill(radius: PD.heroRadius))
        .clipShape(RoundedRectangle(cornerRadius: PD.heroRadius, style: .continuous))
        .contentShape(Rectangle())
    }

    private func quickPicks(_ tracks: [Song]) -> some View {
        VStack(alignment: .leading, spacing: PD.gap) {
            PhoneSectionHeader(title: T("Швидкий вибір")) {
                Button {
                    // No animation: old and new titles were drawn over each other while they crossed.
                    feed.noteShown(Array(tracks.prefix(16)))
                    feed.refreshPicks(inputs)
                    reload()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }.buttonStyle(.pmIcon).accessibilityLabel(T("Оновити"))
                Button { playHere(tracks, startAt: 0, shuffled: true) } label: {
                    Image(systemName: "shuffle")
                }.buttonStyle(.pmIcon).accessibilityLabel(T("Перемішати"))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 0) {
                    ForEach(Array(stride(from: 0, to: min(16, tracks.count), by: 4)), id: \.self) { start in
                        VStack(spacing: palette.dense ? 6 : 10) {
                            ForEach(start..<min(start + 4, tracks.count), id: \.self) { index in
                                let song = tracks[index]
                                Button { playHere(tracks, startAt: index) } label: {
                                    SongRow(song: song, marksDownload: true)
                                }
                                .buttonStyle(.plain)
                                // The menu is the long press; VoiceOver gets the same entries as actions.
                                .accessibilityActions { SongMenu(song: song, flat: true) }
                            }
                        }
                        .padding(.horizontal, PD.margin)
                        .containerRelativeFrame(.horizontal)
                    }
                }.scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .animation(nil, value: tracks.map(\.id))
            // The list only grows: titles of one and two lines must not pull the sections below up and down.
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { picksHeight = max(picksHeight, $0) }
            .frame(minHeight: picksHeight, alignment: .top)
        }
        .onAppear { feed.noteShown(Array(tracks.prefix(4))) }
        // The picks may arrive after the section has appeared.
        .onChange(of: tracks.prefix(4).map(\.id)) { _, _ in feed.noteShown(Array(tracks.prefix(4))) }
        .onChange(of: type) { _, _ in picksHeight = 0 }
        .coversAhead(Array(tracks.prefix(16)))
    }

    private func artistRow(_ title: String, _ artists: [TasteArtist]) -> some View {
        VStack(alignment: .leading, spacing: PD.gap) {
            PhoneSectionHeader(title)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(artists) { artist in
                        NavigationLink(value: MusicRoute.performer(artist)) { portrait(artist) }
                            .contextMenu {
                                if let id = artist.browseID {
                                    ItemMenu(item: .artist(ArtistItem(browseId: id, name: artist.name, subtitle: "",
                                                                      thumbnail: artist.thumbnail)))
                                }
                            } preview: {
                                MenuPreview(artwork: artist.thumbnail, round: true, title: artist.shownName)
                            }
                    }
                }.buttonStyle(.plain).padding(.horizontal, PD.margin)
            }
        }
    }

    private func portrait(_ artist: TasteArtist) -> some View {
        let diameter: CGFloat = type.isAccessibilitySize ? 120 : palette.dense ? 68 : 84
        return VStack {
            TastePortrait(artist: artist).frame(width: diameter, height: diameter)
            Text(artist.shownName).font(.subheadline.weight(.medium)).lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.center).allowsTightening(true).minimumScaleFactor(0.9)
        }.frame(width: diameter + 16)
            .contentShape(Rectangle())
    }

    /// A mix is asked for after the song: while it still plays from the start of its file, mixes wait (at most
    /// 30 s, so that a stuck flag cannot keep Home empty). All are still fetched: a saved set replaces the old one
    /// whole, so leaving some out would shrink it.
    nonisolated private static func fetchAfterMusic(_ artist: TasteArtist) async -> TasteMix {
        let started = ProcessInfo.processInfo.systemUptime
        while MediaFirst.busy, !Task.isCancelled, ProcessInfo.processInfo.systemUptime - started < 30 {
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        await MediaFirst.wait()
        return await TasteMix.fetch(artist)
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
        guard UIApplication.shared.applicationState != .background, !PhonePolicy.hot, !PhonePolicy.offline, !PhonePolicy.deferExtras else { loading = false; return }
        let selection = sources(artists, round: request.refresh + feed.pickRound)
        var fetched: [TasteMix] = []
        await withTaskGroup(of: TasteMix.self) { tasks in
            var pending = selection.makeIterator()
            for _ in 0..<(PhonePolicy.energySaving ? 1 : 2) {
                if let artist = pending.next() { tasks.addTask { await Self.fetchAfterMusic(artist) } }
            }
            for await mix in tasks {
                guard !Task.isCancelled, !PhonePolicy.deferExtras, artists == taste.artists else { tasks.cancelAll(); return }
                fetched.append(mix)
                if let artist = pending.next() { tasks.addTask { await Self.fetchAfterMusic(artist) } }
            }
        }
        guard !Task.isCancelled, request.profile == taste.profileID, artists == taste.artists else { return }
        guard !PhonePolicy.deferExtras else { loading = false; return }
        feed.recompute(inputs)
        await feed.offer(TasteMix.ordered(fetched, for: selection), visible: UIApplication.shared.applicationState == .active)
        guard !Task.isCancelled else { return }
        if pulled { update() }
        loaded = request
        loading = false
    }
}

struct HomeScrollPhase: ViewModifier {
    @Binding var scrolling: Bool
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollPhaseChange { _, phase in scrolling = phase != .idle }
                .onDisappear { scrolling = false }
        } else { content }
    }
}

private struct ResumeHomeRanking: View {
    let model: PlayerTransition?
    let resume: () -> Void

    var body: some View {
        Color.clear.task(id: model?.mounted) {
            guard model?.mounted != true else { return }
            await Task.yield()
            if !Task.isCancelled, model?.mounted != true { resume() }
        }
    }
}
