import SwiftUI
import UIKit

/// Where a tap on an item leads inside a tab's NavigationStack.
enum MusicRoute: Hashable {
    case collection(String, Item)
    case artist(String)
    case performer(TasteArtist)
}

/// A cover from YouTube Music (cached on the device), or a placeholder while it loads.
struct RemoteImage: View {
    let url: String?
    var round = false
    var thumbnail = false
    /// No rounded corners, for a picture that runs to the screen edges.
    var sharp = false
    /// A small copy of the same picture, shown blurred until the big one is here (L1).
    var preview: String? = nil
    var cardURL: String? = nil
    private var cachedPreview: UIImage? {
        if let preview, small?.0 == preview { return small?.1 }
        if let cardURL, let hit = CoverMemory.hit(YTParser.resize(cardURL, 400)) { return hit }
        guard let preview else { return nil }
        return CoverMemory.hit(preview + "#square150") ?? CoverMemory.hit(preview)
    }
    @State private var small: (String, UIImage)?
    @AppStorage("phone.offline") private var offline = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var imageKey: String? { url.map { thumbnail ? $0 + "#square150" : $0 } }
    @State private var picture: (String, UIImage)?
    /// The picture that could not be had: our own art stands in until a later appearance tries again.
    @State private var failure: (key: String, at: Date)?

    var body: some View {
        let side: Int? = thumbnail ? 150 : nil
        let image = picture?.0 == imageKey ? picture?.1
            : url.flatMap { url in imageKey.flatMap { CoverMemory.now(url, key: $0, side: side, memoryOnly: true) } }
        // A tall portrait in a circle keeps its top, where the face is (F9).
        let tall = round && image.map { $0.size.height > $0.size.width * 1.15 } == true
        return Rectangle().fill(.quaternary)
            .overlay(alignment: tall ? .top : .center) {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill().transition(.opacity)
                } else if url == nil || failure?.key == imageKey {
                    PhoneArtFallback(seed: url ?? "")
                } else if let image = cachedPreview {
                    Image(uiImage: image).resizable().scaledToFill().blur(radius: 16, opaque: true)
                        .transition(.opacity)
                }
            }
            // Only a cover that arrives later fades in; one already in memory is there in the first frame.
            .animation(reduceMotion ? nil : preview == nil ? PM.quick : PM.standard, value: picture?.0)
        .contentShape(Rectangle())
        .clipShape(round ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: sharp ? 0 : PD.rowArtRadius, style: .continuous)))
        .task(id: imageKey.map { $0 + (offline ? "#disk" : "") }) {
            guard let url, let key = imageKey, picture?.0 != key else { return }
            while !Task.isCancelled {
                await AppFront.notInBackground()
                if await loaded(url, key: key) { return }
                await AppFront.nextReturn()
            }
        }
        .task(id: preview) {
            guard let preview, picture?.0 != imageKey, let file = await ImageCache.shared.load(preview),
                  let image = await CoverMemory.picture(preview, local: file), !Task.isCancelled else { return }
            small = (preview, image)
        }
        .accessibilityHidden(true)
    }

    /// False: it could not be had now, and is asked for again when the app comes back.
    private func loaded(_ url: String, key: String) async -> Bool {
        if let image = CoverMemory.hit(key) { picture = (key, image); return true }
        if let failure, failure.key == key, -failure.at.timeIntervalSinceNow < 60 { return false }
        for attempt in 0..<2 {
            if attempt > 0 {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled else { return false }
            }
            if let image = await read(url, key: key) {
                picture = (key, image)
                failure = nil
                return true
            }
            guard !Task.isCancelled, !offline else { break }
        }
        if !Task.isCancelled { failure = (key, Date()) }
        return false
    }

    private func read(_ url: String, key: String) async -> UIImage? {
        let candidates = YTParser.videoThumbnails(url)
        for candidate in candidates {
            guard let file = await ImageCache.shared.load(candidate), !Task.isCancelled,
                  let image = await CoverMemory.picture(key, local: file, side: thumbnail ? 150 : nil) else { continue }
            return image
        }
        return nil
    }
}

// MARK: - rows and cards

struct SongRow: View {
    @Environment(\.dynamicTypeSize) private var type
    let song: Song
    var index: Int?
    /// The album's own artist: a row by the same artist does not repeat the name.
    var hideArtist: String? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var playing: NowPlayingMark { .shared }
    @EnvironmentObject private var music: MusicLibrary
    @ObservedObject private var filter = RussianFilter.shared
    /// Quick picks mark what is already on the phone. Not observed: every progress tick would redraw each row.
    var marksDownload = false
    var showsLike = true
    var showsDuration = true
    /// The album's picture, for its rows that come without one of their own (F39).
    var fallbackCover: String? = nil
    /// The player's lists use the queue's larger cover.
    var art: CGFloat = PD.hit
    var artRadius: CGFloat = 6 // the owner's row (F39, A)
    /// The key of the song's map, where the list shows tempo and key while the mix is on.
    var factsKey: String? = nil
    @AppStorage(MixSettings.onKey) private var mixOn = false

    var body: some View {
        let _ = Diag.count("row.body")
        let hidden = filter.blocks(song)
        let shownKey = mixOn || MixSettings.on ? factsKey : nil
        TrackColumns(title: song.title, subtitle: song.artistText == hideArtist ? "" : song.artistText,
                     duration: showsDuration ? LengthBook.shared.seconds(for: song) : nil,
                     isCurrent: playing.videoID == song.id, factsKey: shownKey) {
            if let index {
                ZStack {
                    if playing.videoID == song.id {
                        Image(systemName: "waveform").font(.footnote).foregroundStyle(Color.accentColor)
                            .symbolEffect(.variableColor.iterative, isActive: playing.isPlaying && !reduceMotion)
                    } else {
                        Text("\(index + 1)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                .frame(width: PD.section)
            } else {
                RemoteImage(url: YTParser.resize(song.thumbnail ?? fallbackCover, 120), thumbnail: true, sharp: true)
                    .frame(width: art, height: art)
                    .clipShape(RoundedRectangle(cornerRadius: artRadius, style: .continuous))
                    // The playing song: a small wave over its cover.
                    .overlay {
                        if playing.videoID == song.id {
                            Image(systemName: "waveform").font(.footnote.weight(.bold)).foregroundStyle(.white)
                                .symbolEffect(.variableColor.iterative, isActive: playing.isPlaying && !reduceMotion)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: artRadius, style: .continuous))
                        }
                    }
            }
        } marks: {
            if hidden {
                Image(systemName: "nosign").font(.caption2).foregroundStyle(.secondary)
                    .accessibilityLabel(T("Приховано фільтром"))
            }
            if showsLike, music.isLiked(song.id) { Image(systemName: "heart.fill").font(.footnote).foregroundStyle(.tertiary) }
            if marksDownload, Downloads.shared.isDownloaded(song.id) {
                Image(systemName: "arrow.down.circle.fill").font(.footnote).foregroundStyle(.secondary)
                    .accessibilityLabel(T("Завантажено"))
            }
        }
        .opacity(hidden ? 0.45 : 1)
        .contentShape(Rectangle())
        .phoneSongMenu(song)
    }
}

/// Long-press menu of a song.
struct SongMenu: View {
    @ObservedObject private var taste = PhoneTaste.shared
    @ObservedObject private var downloads = Downloads.shared
    let song: Song
    /// Actions only: not observed, so a menu is not rebuilt on every playback event.
    private var player: PlayerController? { PlayerController.shared }
    @EnvironmentObject private var music: MusicLibrary
    /// One plain list, for VoiceOver actions and the «…» button; the long press has a row of three on top.
    var flat = false
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        if flat {
            queueActions
            libraryActions
            moreActions
        } else {
            // With larger text three buttons in a row break their words: two stay, the radio moves under «Ще».
            let large = type >= .xLarge
            ControlGroup {
                queueButtons
                if !large { radioButton }
            }
            libraryActions
            Menu {
                if large { radioButton }
                moreActions
            } label: { Label(T("Ще"), systemImage: "ellipsis") }
        }
    }

    @ViewBuilder private var queueActions: some View {
        queueButtons
        radioButton
    }

    @ViewBuilder private var queueButtons: some View {
        Button { player?.playNext(song.track) } label: { Label(T("Наступною"), systemImage: "text.insert") }
        Button { player?.enqueue(song.track) } label: { Label(T("У чергу"), systemImage: "text.append") }
    }

    private var radioButton: some View {
        Button { player?.playRadio(song) } label: { Label(T("Радіо"), systemImage: "dot.radiowaves.left.and.right") }
    }

    @ViewBuilder private var libraryActions: some View {
        Button { music.addToPlaylist = MusicLibrary.Pick(songs: [song]) } label: { Label(T("Додати до плейлиста"), systemImage: "text.badge.plus") }
        if downloads.progress[song.id] != nil {
            Button { downloads.cancel(song.id) } label: { Label(T("Скасувати завантаження"), systemImage: "xmark.circle") }
        } else if downloads.isDownloaded(song.id) {
            Button(role: .destructive) { downloads.remove(song.id) } label: { Label(T("Видалити завантаження"), systemImage: "trash") }
        } else {
            Button { downloads.download([song]) } label: { Label(T("Завантажити"), systemImage: "arrow.down.circle") }
        }
        Button { Self.toggleLike(song, in: music) } label: {
            Label(music.isLiked(song.id) ? T("Прибрати лайк") : T("Подобається"), systemImage: music.isLiked(song.id) ? "heart.fill" : "heart")
        }
    }

    /// Liking a song marked «Не цікавить» takes that mark off.
    static func toggleLike(_ song: Song, in music: MusicLibrary) {
        if UIDevice.current.userInterfaceIdiom == .phone, !music.isLiked(song.id), PhoneTaste.shared.isHidden(song.id) {
            PhoneTaste.shared.toggleHidden(song)
        }
        music.toggleLike(song)
    }

    @ViewBuilder private var moreActions: some View {
        if UIDevice.current.userInterfaceIdiom == .phone {
            Button {
                if !taste.isHidden(song.id), music.isLiked(song.id) { music.setLiked(song, false) }
                taste.toggleHidden(song)
            } label: {
                Label(taste.isHidden(song.id) ? T("Прибрати «Не цікавить»") : T("Не цікавить"),
                      systemImage: taste.isHidden(song.id) ? "hand.thumbsdown.fill" : "hand.thumbsdown")
            }
            Button { taste.togglePin(song) } label: {
                Label(taste.isPinned(song.id) ? T("Відкріпити з головної") : T("Закріпити на головній"),
                      systemImage: taste.isPinned(song.id) ? "pin.slash" : "pin")
            }
        }
        FilterMenuButton(key: "s:" + song.id, title: song.title, hidden: RussianFilter.shared.blocks(song))
        ShareLink(item: URL(string: "https://music.youtube.com/watch?v=\(song.id)")!) { Label(T("Поділитися"), systemImage: "square.and.arrow.up") }
    }
}

struct ItemCard: View {
    let item: Item
    var width: CGFloat = 150
    /// A shelf of videos only keeps their 16:9 shape.
    var wide = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RemoteImage(url: YTParser.resize(item.thumbnail, 400), round: item.isArtist)
                .frame(width: width, height: wide ? width * 9 / 16 : width)
            Text(item.title).font(PT.card).lineLimit(2)
            if !item.subtitle.isEmpty { Text(item.subtitle).font(PT.cardSub).foregroundStyle(.secondary).lineLimit(2) }
        }
        .frame(width: width, alignment: .leading).contentShape(Rectangle())
    }
}

/// An item that opens its page (album, playlist, artist) or plays (song).
struct ItemLink<Content: View>: View {
    let item: Item
    var queue: [Song] = []
    @ViewBuilder var content: () -> Content
    private var player: PlayerController? { PlayerController.shared }
    @Environment(\.openMusic) private var openMusic

    @ViewBuilder private func link<Face: View>(_ route: MusicRoute, @ViewBuilder label: () -> Face) -> some View {
        if let openMusic {
            Button { openMusic(route) } label: { label() }
        } else {
            NavigationLink(value: route) { label() }
        }
    }

    var body: some View {
        switch item {
        case .song(let s):
            Button {
                if let i = queue.firstIndex(where: { $0.id == s.id }), queue.count > 1 { player?.playSongs(queue, startAt: i) } else { player?.playRadio(s) }
            } label: { content() }
            .buttonStyle(.plain)
            .phoneSongMenu(s)
        case .album(let a):
            link(.collection(a.browseId, item)) { content() }.buttonStyle(.plain).modifier(CardMenu(item: item))
        case .playlist(let p):
            link(.collection(p.browseId, item)) { content() }.buttonStyle(.plain).modifier(CardMenu(item: item))
        case .artist(let a):
            let artist = TasteArtist(name: a.name, browseID: a.browseId, thumbnail: a.thumbnail)
            let route = UIDevice.current.userInterfaceIdiom == .phone
                ? MusicRoute.performer(artist) : MusicRoute.artist(a.browseId)
            link(route) { content().contentShape(Rectangle()) }.buttonStyle(.plain).modifier(CardMenu(item: item))
        }
    }
}

/// The long-press menu of a card, on iPhone only (the iPad layout is as before).
private struct CardMenu: ViewModifier {
    let item: Item

    func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .phone {
            content.phoneItemMenu(item)
        } else {
            content
        }
    }
}

struct ItemRow: View {
    let item: Item
    var body: some View {
        if let s = item.song {
            SongRow(song: s)
        } else {
            HStack(spacing: 12) {
                RemoteImage(url: YTParser.resize(item.thumbnail, 120), round: item.isArtist, thumbnail: true).frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).lineLimit(1)
                    Text(item.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
    }
}

/// A shelf: a horizontal row of cards, or a list of rows (songs).
struct ShelfView: View {
    var palette = PhonePalette()
    private var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    let shelf: Shelf
    @Environment(\.dynamicTypeSize) private var type
    @ObservedObject private var taste = PhoneTaste.shared
    @ObservedObject private var filter = RussianFilter.shared
    /// Keeps the filtered items too, dimmed ("Show" under the search results).
    var showFiltered = false
    /// Without the cards marked "not interested" and what the content filter hides.
    private var items: [Item] {
        var result = shelf.items
        if !showFiltered, filter.enabled { result.removeAll { filter.blocks($0) } }
        guard phone, !taste.hiddenCards.isEmpty else { return result }
        let cards = Set(taste.hiddenCards.map(\.id))
        return result.filter { $0.song != nil || !cards.contains($0.id) }
    }
    @Environment(\.tabPlayer) private var tabPlayer
    @Environment(\.snowSeen) private var visibleShelf
    private var canWarm: Bool { visibleShelf && tabPlayer?.mounted != true }
    private var videoWidth: CGFloat { type.isAccessibilitySize ? 280 : palette.dense ? 200 : 240 }

    /// Decodes the next four covers of a carousel before they scroll into view.
    private func warm(after item: Item) {
        guard canWarm, !PhonePolicy.energySaving, let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        let urls = items.dropFirst(i + 1).prefix(4).map { YTParser.resize($0.thumbnail, 400) }
        guard !urls.isEmpty else { return }
        Task { await CoverWarmup.warm(urls) }
    }

    var body: some View {
        if !items.isEmpty {
            content.task(id: canWarm ? items.prefix(24).map(\.id) : nil) {
                guard canWarm else { return }
                await AppFront.notInBackground()
                guard !Task.isCancelled else { return }
                let pixels = shelf.style == .carousel ? 400 : 120
                let urls = items.prefix(24).map { YTParser.resize($0.thumbnail, pixels) }
                if shelf.style == .carousel { await CoverWarmup.warm(urls, limit: 4) }
                else { await CoverWarmup.ahead(urls, limit: 24) }
            }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title = shelf.title {
                if phone { PhoneSectionHeader(title) } else { Text(title).font(PT.section).padding(.horizontal, side) }
            }
            if shelf.style == .carousel {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        let songs = phone ? items.compactMap(\.song) : []
                        let videos = phone && !items.isEmpty && items.allSatisfy { $0.song?.isVideo == true }
                        ForEach(items) { item in
                            ItemLink(item: item, queue: songs) {
                                ItemCard(item: item, width: videos ? videoWidth : phone ? (palette.dense ? 132 : 166) : 150,
                                         wide: videos)
                            }
                            .onAppear { warm(after: item) }
                        }
                    }
                    .padding(.horizontal, side)
                }
            } else {
                let songs = items.compactMap(\.song)
                VStack(spacing: 10) {
                    ForEach(items.prefix(shelf.isTopResult ? 6 : 12)) { item in
                        ItemLink(item: item, queue: songs) { ItemRow(item: item) }
                    }
                }
                .padding(.horizontal, side)
            }
        }
    }

    /// One left edge on the phone (DA0): the same 20 pt everywhere.
    private var side: CGFloat { phone ? PD.margin : 16 }
}

struct LoadError: View {
    let message: String
    let retry: () -> Void
    var body: some View {
        let missing = message == T("Нічого не вдалося знайти")
        // The request's own verdict: the path monitor called a weak LTE link "no network".
        let offline = message == T("Немає з'єднання з мережею")
        PhoneEmptyState(title: missing ? message : offline ? T("Немає з'єднання з мережею") : T("Не вдалося завантажити"),
                        symbol: missing ? "magnifyingglass" : offline ? "wifi.slash" : "exclamationmark.arrow.triangle.2.circlepath",
                        message: missing || offline ? nil : message) {
            Button(T("Спробувати ще раз"), action: retry).phoneAction()
        }
        // The network came back: ask again without waiting for the button.
        .onReceive(NotificationCenter.default.publisher(for: PhoneResources.changed)) { _ in
            if offline && PhoneResources.shared.online { retry() }
        }
    }
}

extension View {
    /// Album, playlist and artist pages for items in this NavigationStack.
    func musicDestinations() -> some View {
        navigationDestination(for: MusicRoute.self) { MusicPage(route: $0) }
            // A sheet's own stack opens its pages by value, also when the sheet stands over a chained page.
            .environment(\.openMusic, nil)
    }
}

/// The album, playlist or artist page of a route.
struct MusicPage: View {
    let route: MusicRoute

    var body: some View {
        switch route {
        case .collection(let id, let item):
            BrowsePageView(browseId: id, openingHeader: PageHeader(title: item.title, subtitle: item.subtitle,
                thumbnail: item.thumbnail, kind: item.id.hasPrefix("a:") ? .album : .playlist))
                .id(route).phoneSurface().phoneBack()
        case .artist(let id):
            BrowsePageView(browseId: id).id(route).phoneSurface().phoneBack()
        case .performer(let artist):
            BrowsePageView(browseId: artist.browseID ?? "", expectedArtist: artist)
                .id(route).phoneSurface().phoneBack()
        }
    }
}

/// For a page pushed outside the stack's path (`navigationDestination(item:)`, the player's artist or album): the
/// system keeps such a page above everything in the path, so a `NavigationLink(value:)` on it opened its page
/// underneath, again with every tap (IMG_1266). Here the page on top pushes the next one itself, one at a time.
struct RouteChain: ViewModifier {
    @State private var next: MusicRoute?

    func body(content: Content) -> some View {
        content
            .environment(\.openMusic) { if next == nil { next = $0 } }
            .navigationDestination(item: $next) { ChainedPage(route: $0) }
    }
}

private struct ChainedPage: View {
    let route: MusicRoute
    var body: some View { MusicPage(route: route).modifier(RouteChain()) }
}

private struct OpenMusicKey: EnvironmentKey {
    static let defaultValue: ((MusicRoute) -> Void)? = nil
}

extension EnvironmentValues {
    var openMusic: ((MusicRoute) -> Void)? {
        get { self[OpenMusicKey.self] }
        set { self[OpenMusicKey.self] = newValue }
    }
}

// MARK: - Home

struct HomeView: View {
    @ObservedObject private var taste = PhoneTaste.shared
    @State private var shelves: [Shelf] = []
    @State private var error: String?
    @State private var loading = false
    @ObservedObject var editing = HomeEditRequest.shared
    /// The YouTube Music shelves stay folded until asked for, so Home starts with what is yours.
    @State private var showMore = false
    @AppStorage(Customize.hiddenKey) private var hiddenSections = ""
    let openSearch: () -> Void
    let openLibrary: () -> Void

    init(openSearch: @escaping () -> Void, openLibrary: @escaping () -> Void) {
        self.openSearch = openSearch
        self.openLibrary = openLibrary
    }

    var body: some View {
        Group {
            if UIDevice.current.userInterfaceIdiom == .phone {
                phoneHome
            } else {
                tabletHome
            }
        }
        .navigationTitle(UIDevice.current.userInterfaceIdiom == .phone ? greeting : T("Головна"))
        .task { if shelves.isEmpty { await load() } }
    }

    var palette = PhonePalette()

    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: T("Доброго ранку")
        case 12..<18: T("Добрий день")
        case 18..<23: T("Добрий вечір")
        default: T("Доброї ночі")
        }
    }

    @State private var scrollingHome = false
    private var phoneHome: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: palette.dense ? 20 : 28) {
                // No pull to refresh: the system's spinner stayed frozen over the tiles (IMG_1052). ↻ on the picks does it.
                PhoneTasteHome(scrolling: scrollingHome, refresh: 0, openSearch: openSearch, openLibrary: openLibrary,
                               reload: { Task { await load(force: true) } }, mixes: youtubeSection)
            }
            .padding(.top, 4).padding(.bottom)
        }
        .modifier(HomeScrollPhase(scrolling: $scrollingHome))
        .diagScroll()
        // Edit mode (HM): its own bar stands where the greeting was, and the choice capsules get their menu.
        .safeAreaInset(edge: .top, spacing: 0) {
            // The cards pass under the bar: the same blur as the other pages' bars, up to the screen's edge.
            if editing.active {
                HomeEditBar().padding(.bottom, PD.tight / 2).background(.regularMaterial).transition(.opacity)
            }
        }
        .overlay(alignment: .bottom) { if editing.active { HomeEditUndoNote() } }
        .phoneChoiceHost()
        .toolbar(editing.active ? .hidden : .automatic, for: .navigationBar)
        // The greeting stands between the profile picture and the gear (IMG_0981).
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(greeting).font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.8) // fonts-ok: the greeting keeps her placement (IMG_0981)
                    .accessibilityAddTraits(.isHeader)
            }
        }
    }

    private var youtubeSection: AnyView? {
        guard !editing.active, !HomeSection.hidden(hiddenSections).contains(HomeSection.youtube),
              !shelves.isEmpty || loading || error != nil else { return nil }
        return AnyView(
            VStack(alignment: .leading, spacing: 16) {
                PhoneSectionHeader(title: T("Добірки YouTube Music")) {
                    if showMore {
                        Button(T("Сховати")) { withAnimation(PM.standard) { showMore = false } }
                            .font(.subheadline.weight(.semibold))
                            .buttonStyle(.pmText)
                    }
                }
                if showMore {
                    ForEach(visibleShelves) { ShelfView(shelf: $0) }
                    if loading && shelves.isEmpty {
                        PhoneLoading().transition(.phoneFade)
                    } else if let error {
                        LoadError(message: error) { Task { await load() } }.transition(.phoneFade)
                    }
                } else if let error, shelves.isEmpty {
                    LoadError(message: error) { Task { await load() } }.transition(.phoneFade)
                } else {
                    HomeMixesTeaser(covers: teaserCovers, show: { withAnimation(PM.standard) { showMore = true } })
                        .transition(.phoneFade)
                }
            }
            .animation(PM.standard, value: loading)
        )
    }

    /// What the blurred tiles may be made from: the saved shelves first, then what was liked.
    private var teaserCovers: [String] {
        var seen = Set<String>()
        let shelf = visibleShelves.flatMap(\.items).prefix(8).compactMap { $0.thumbnail }
        let own = MusicLibrary.shared.liked.prefix(8).compactMap { $0.thumbnail }
        return (shelf + own).filter { seen.insert($0).inserted }
    }

    private var visibleShelves: [Shelf] {
        let hidden = Set(taste.hidden.map(\.id))
        return shelves.compactMap { source in
            var shelf = source
            shelf.items.removeAll { item in item.song.map { hidden.contains($0.id) } ?? false }
            return shelf.items.isEmpty ? nil : shelf
        }
    }

    private var tabletHome: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                ForEach(shelves) { ShelfView(shelf: $0) }
            }
            .padding(.vertical)
        }
        .overlay {
            if shelves.isEmpty {
                if let error { LoadError(message: error) { Task { await load() } } }
                else if loading { PhoneLoading() }
            }
        }
    }

    /// Shows the saved shelves at once and asks the network only when they are old or a retry was tapped.
    /// Shelves already on screen are not swapped under the person: the fresh ones show at the next launch.
    private func load(force: Bool = false) async {
        let key = HomeShelves.key
        if !force, !PhonePolicy.offline, let saved = HomeShelves.load(key: key) {
            if shelves.isEmpty { shelves = saved.shelves }
            if Date().timeIntervalSince(saved.date) < HomeFeed.lifetime { return }
        }
        loading = true; defer { loading = false }
        do {
            let fresh = try await YTMusic.shared.home().shelves
            HomeShelves.save(fresh, key: key)
            if force || shelves.isEmpty { shelves = fresh }
            error = nil
        } catch {
            if !Task.isCancelled, force || shelves.isEmpty { self.error = error.userMessage }
        }
    }
}

struct HomeTrackShelf: View {
    let title: String
    let tracks: [Track]

    var body: some View {
        if !tracks.isEmpty {
            VStack(alignment: .leading, spacing: PD.gap) {
                PhoneSectionHeader(title)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(Array(tracks.enumerated()), id: \.offset) { index, track in
                            HomeTrackButton(track: track, queue: tracks, index: index)
                        }
                    }
                    .padding(.horizontal, PD.margin)
                }
            }
        }
    }
}

private struct HomeTrackButton: View {
    private var player: PlayerController { PlayerController.shared! } // no state read here: not observed
    let track: Track
    let queue: [Track]
    let index: Int

    var body: some View {
        Button { player.play(queue, startAt: index) } label: {
            HomeTrackCard(track: track).equatable()
        }
        .buttonStyle(.plain)
    }
}

private struct HomeTrackCard: View, Equatable {
    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 140
    let track: Track

    init(track: Track) { self.track = track }

    static func == (left: Self, right: Self) -> Bool { left.track == right.track }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverView(track: track, size: width)
                .shadow(color: .black.opacity(0.12), radius: 5, y: 3)
            Text(track.displayTitle).font(.subheadline.weight(.semibold)).lineLimit(2)
            if track.artist?.isEmpty == false {
                Text(track.displayArtist).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .frame(width: width, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Search

struct SearchView: View {
    var palette = PhonePalette()
    @ScaledMetric(relativeTo: .headline) private var tileWidth: CGFloat = 140
    @State private var playlistRequest = false
    @ObservedObject private var genreArt = GenreArt.shared
    @State private var filter = Filter.all
    @State private var retry = 0
    @State private var completedRequest: Int?
    private var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    private enum Filter: CaseIterable {
        case all, songs, albums, artists, playlists
        var title: String {
            switch self {
            case .all: T("Усе")
            case .songs: T("Пісні")
            case .albums: T("Альбоми")
            case .artists: T("Виконавці")
            case .playlists: T("Плейлисти")
            }
        }
        func matches(_ item: Item) -> Bool {
            switch (self, item) {
            case (.all, _), (.songs, .song), (.artists, .artist), (.albums, .album), (.playlists, .playlist): true
            default: false
            }
        }
    }
    @EnvironmentObject private var music: MusicLibrary
    @State private var query = ""
    @State private var submitted = ""
    @State private var results: [Shelf] = []
    @State private var suggestions: [String] = []
    @ObservedObject private var contentFilter = RussianFilter.shared
    @State private var showFiltered = false
    @State private var error: String?
    @State private var loading = false

    var body: some View {
        let _ = Diag.mark("search")
        #if DEBUG
        let _ = BodyChanges.on ? Self._printChanges() : ()
        #endif
        Group {
            if submitted.isEmpty && phone {
                phoneSuggestions
            } else if submitted.isEmpty {
                List {
                    if !suggestions.isEmpty {
                        ForEach(suggestions, id: \.self) { s in
                            Button { submit(s) } label: { Label(s, systemImage: "magnifyingglass") }.foregroundStyle(.primary)
                        }
                    } else if !music.searches.isEmpty {
                        Section {
                            ForEach(music.searches, id: \.self) { s in
                                Button { submit(s) } label: { Label(s, systemImage: "clock.arrow.circlepath") }.foregroundStyle(.primary)
                            }
                        } header: {
                            HStack { Text(T("Нещодавні")); Spacer(); Button(T("Очистити")) { music.clearSearches() }.font(.caption) }
                        }.phoneRows()
                    } else {
                        PhoneEmptyState(T("Пошук у YouTube Music"), symbol: "magnifyingglass",
                                        message: T("Пісні, альбоми, виконавці й плейлисти. Запити не прив'язані до акаунта."))
                    }
                }
                .listStyle(.plain)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        if phone && (!results.isEmpty || playlistRequest) { filterBar }
                        if phone && (filter == .all || filter == .playlists) {
                            ForEach(music.playlists.filter { $0.name.localizedCaseInsensitiveContains(submitted) }) { list in
                                localPlaylist(list).padding(.horizontal, PD.margin)
                            }
                        }
                        if playlistRequest && results.isEmpty {
                            if loading { PhoneLoading().transition(.phoneFade) }
                            else if let error { LoadError(message: error) { retry += 1 }.transition(.phoneFade) }
                            else if !music.playlists.contains(where: { $0.name.localizedCaseInsensitiveContains(submitted) }) {
                                PhoneEmptyState(T("Нічого не знайдено"), symbol: "magnifyingglass", message: submitted).transition(.phoneFade)
                            }
                        }
                        if filter == .all {
                            ForEach(results) { ShelfView(shelf: $0, showFiltered: showFiltered) }
                        } else {
                            let items = filteredItems
                            let songs = items.compactMap(\.song)
                            ForEach(items) { item in
                                ItemLink(item: item, queue: songs) { ItemRow(item: item) }
                                    .padding(.horizontal, PD.margin)
                            }
                        }
                        if filteredCount > 0 {
                            FilteredFooter(count: filteredCount, shown: $showFiltered)
                        }
                    }.padding(.vertical, 22)
                }
                .diagScroll()
                .overlay {
                    if !playlistRequest && results.isEmpty && !(phone && music.playlists.contains { $0.name.localizedCaseInsensitiveContains(submitted) }) {
                        ZStack {
                            if loading { PhoneLoading().transition(.phoneFade) }
                            else if let error { LoadError(message: error) { retry += 1 }.transition(.phoneFade) }
                            else { PhoneEmptyState(T("Нічого не знайдено"), symbol: "magnifyingglass", message: submitted).transition(.phoneFade) }
                        }
                        .animation(PM.standard, value: loading)
                    }
                }
            }
        }
        .navigationTitle(T("Пошук"))
        // No `.large` here: it won over the line below and left the title under an empty bar.
        .phoneRootTitle()
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: T("Що хочете послухати?"))
        .onSubmit(of: .search) { submit(query) }
        .onChange(of: submitted) { _, _ in showFiltered = false }
        .onChange(of: query) { _, q in
            if q != submitted || q.isEmpty {
                submitted = ""
                results = []
                suggestions = []
                loading = false
                error = nil
            }
        }
        .task(id: query) {
            let input = query.trimmingCharacters(in: .whitespacesAndNewlines)
            suggestions = []
            guard !input.isEmpty, submitted.isEmpty else { return }
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, submitted.isEmpty else { return }
            if let s = try? await YTMusic.shared.suggestions(input), !Task.isCancelled, submitted.isEmpty,
               input == query.trimmingCharacters(in: .whitespacesAndNewlines) {
                suggestions = contentFilter.enabled && contentFilter.languageOn ? s.filter { !RussianFilter.isRussian($0) } : s
            }
        }
        .task(id: "\(retry)|\(submitted)") {
            guard !submitted.isEmpty, completedRequest != retry else { return }
            await run(submitted)
        }
    }

    private var filteredItems: [Item] {
        var ids = Set<String>()
        return results.flatMap(\.items).filter {
            filter.matches($0) && (showFiltered || !contentFilter.blocks($0)) && ids.insert($0.id).inserted
        }
    }

    private var filteredCount: Int {
        guard contentFilter.enabled else { return 0 }
        var ids = Set<String>()
        return results.flatMap(\.items)
            .filter { (filter == .all || filter.matches($0)) && contentFilter.blocks($0) && ids.insert($0.id).inserted }.count
    }

    private var filterBar: some View {
        let items = results.flatMap(\.items)
        let options = Filter.allCases.filter { option in
            option == .playlists || option == .all || (!playlistRequest && items.contains(where: option.matches))
        }
        return ScrollView(.horizontal, showsIndicators: false) {
            PhoneGlassRow {
            HStack(spacing: 8) {
                ForEach(options, id: \.self) { option in
                    Button {
                        if option == .playlists && !playlistRequest {
                            submit(submitted, playlists: true)
                        } else if option != .playlists && playlistRequest {
                            submit(submitted)
                        } else { filter = option }
                    } label: {
                        Text(option.title).font(.subheadline.bold())
                            .foregroundStyle(filter == option ? palette.base : Color.primary)
                            .padding(.horizontal, 15).frame(minHeight: 44)
                            .background(filter == option ? Color.primary : .clear,
                                        in: RoundedRectangle(cornerRadius: palette.dense ? 9 : 18))
                            .phoneGlass(radius: palette.dense ? 9 : 18, interactive: true)
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(filter == option ? .isSelected : [])
                }
            }.padding(.horizontal, PD.margin)
            }
        }
    }

    private func localPlaylist(_ list: UserPlaylist) -> some View {
        NavigationLink {
            UserPlaylistView(id: list.id).phoneSurface().phoneBack()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "music.note.list").frame(width: 44, height: 44).background(.quaternary, in: RoundedRectangle(cornerRadius: PD.rowArtRadius))
                VStack(alignment: .leading) {
                    Text(list.name).font(.headline)
                    Text(T("Медіатека")).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var phoneSuggestions: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: palette.dense ? 14 : 20) {
                if query.isEmpty {
                    if !music.searches.isEmpty {
                        HStack {
                            Text(T("Нещодавні")).font(PT.section)
                            Spacer()
                            Button(T("Очистити")) { music.clearSearches() }
                                .font(.subheadline.weight(.semibold)).foregroundStyle(palette.tint)
                        }
                        recentList(Array(music.searches.prefix(8)))
                    }
                    // Personal first, general lower (F22.2).
                    VStack(alignment: .leading, spacing: 0) {
                        ReleasesSection()
                        MoodsSection(spacing: palette.dense ? 14 : 20)
                    }
                    // The title stands as close to its tiles as the titles of the sections above.
                    Text(T("Жанри")).font(PT.section).accessibilityAddTraits(.isHeader)
                        .padding(.bottom, PD.gap - (palette.dense ? 14 : 20))
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: PD.gap), GridItem(.flexible(), spacing: PD.gap)],
                              spacing: PD.gap) {
                        ForEach(PhoneGenre.names, id: \.self) { genre in
                            Button { submit(genre, playlists: true, remember: false) } label: {
                                GenreTile(title: genre, color: palette.mono ? Color.gray : genreColor(genre),
                                          art: palette.mono ? nil : genreArt.covers[genre])
                            }.buttonStyle(.plain)
                        }
                    }
                    ChartSection()
                    Text(T("Пісні, альбоми, виконавці й плейлисти. Запити не прив'язані до акаунта."))
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Button { submit(query, playlists: true) } label: {
                        Label(T("Плейлисти") + " · " + query, systemImage: "music.note.list")
                            .font(.headline).frame(minHeight: 44)
                    }
                    ForEach(music.playlists.filter { $0.name.localizedCaseInsensitiveContains(query) }.prefix(3)) { list in
                        localPlaylist(list)
                    }
                    searchRows([query] + suggestions.filter { $0 != query }, symbol: "magnifyingglass")
                }
            }.padding(.horizontal, PD.margin).padding(.top, PD.tight)
        }
        .diagScroll()
        .safeAreaPadding(.bottom, 80)
        .task { genreArt.refreshIfNeeded() }
        .phoneSoftEdges()
        .scrollDismissesKeyboard(.interactively)
    }

    /// Sixteen different hues; seven steps apart, so tiles side by side and one under the other never match.
    private func genreColor(_ genre: String) -> Color {
        let index = PhoneGenre.names.firstIndex(of: genre) ?? 0
        return Color(hue: Double(index * 7 % 16) / 16, saturation: 0.69, brightness: 0.80)
    }

    /// A list, not chips of different widths: tap to search, ✕ to forget one (J5+).
    private func recentList(_ rows: [String]) -> some View {
        VStack(spacing: 0) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: PD.gap) {
                    Button { submit(row) } label: {
                        HStack(spacing: PD.gap) {
                            Image(systemName: "clock.arrow.circlepath").font(.footnote).foregroundStyle(.secondary)
                                .frame(width: PD.margin + PD.tight / 2)
                            Text(row).font(.body).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: PD.hit).contentShape(Rectangle())
                    }
                    Button { music.removeSearch(row) } label: {
                        Image(systemName: "xmark").font(.footnote).foregroundStyle(.secondary)
                            .frame(width: PD.hit, height: PD.hit).contentShape(Rectangle())
                    }
                    .accessibilityLabel(T("Видалити"))
                }
                .buttonStyle(.plain)
                if row != rows.last { Divider().overlay(palette.hairline).padding(.leading, PD.hit - PD.tight / 2) }
            }
        }
        .padding(.leading, PD.gap)
        .background(PhoneCardFill(radius: PD.heroRadius))
        .animation(PM.standard, value: rows)
    }

    private func searchRows(_ rows: [String], symbol: String) -> some View {
        VStack(spacing: 0) {
            ForEach(rows, id: \.self) { row in
                Button { submit(row) } label: {
                    HStack(spacing: 14) {
                        Image(systemName: symbol).foregroundStyle(.secondary)
                        Text(row).lineLimit(1)
                        Spacer()
                        Image(systemName: "arrow.up.left").font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 46).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14).phoneGlass(radius: PD.heroRadius)
    }

    /// `remember: false` for genre tiles: they are not something the person typed.
    private func submit(_ q: String, playlists: Bool = false, remember: Bool = true) {
        let q = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        query = q; submitted = q; suggestions = []
        if remember { music.addSearch(q) }
        playlistRequest = playlists
        filter = playlists ? .playlists : .all
        results = []
        loading = true
        retry += 1
    }

    @MainActor private func run(_ q: String) async {
        guard !q.isEmpty else { return }
        results = []; error = nil; loading = true
        do {
            let request = playlistRequest ? PhoneGenre.playlistQuery(q) : q
            let shelves = try await YTMusic.shared.search(request)
            guard !Task.isCancelled, submitted == q else { return }
            results = shelves
            if playlistRequest {
                filter = .playlists
                if filteredItems.isEmpty {
                    results = []
                }
            }
            if phone && !playlistRequest { PlayerController.shared?.preheat(shelves.flatMap(\.items).compactMap(\.song)) }
        } catch {
            guard !Task.isCancelled, submitted == q else { return }
            self.error = error.userMessage
        }
        completedRequest = retry
        loading = false
    }
}

// MARK: - Album / playlist / artist

struct BrowsePageView: View {
    @ObservedObject private var taste = PhoneTaste.shared
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var palette = PhonePalette()
    let browseId: String
    var expectedArtist: TasteArtist? = nil
    var openingHeader: PageHeader? = nil
    private var displayed: Page? {
        if let page { return page }
        guard UIDevice.current.userInterfaceIdiom == .phone else { return nil }
        let known = openingHeader ?? expectedArtist.map {
            PageHeader(title: $0.name, thumbnail: $0.thumbnail, kind: .artist)
        }
        return known.map { Page(header: $0, shelves: []) }
    }

    @ViewBuilder private var placeholder: some View {
        if page == nil {
            if let error { LoadError(message: error) { Task { await load() } }.transition(.phoneFade) }
            else { PhoneLoading(rows: 6, delay: 0).transition(.phoneFade) }
        }
    }
    @EnvironmentObject private var music: MusicLibrary
    @State private var channel: String?
    @State private var localRank: Int?
    private var player: PlayerController { PlayerController.shared! } // no state read here: not observed
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var page: Page?
    @State private var error: String?
    /// How far the artist hero has scrolled away: 0 at the top, 1 when it is gone.
    @State private var collapse: CGFloat = 0
    @State private var pageWidth: CGFloat = 393
    @State private var starting = false
    @State private var requestToken: UUID?
    @State private var collecting = false
    @State private var notice: String?
    @ObservedObject private var contentFilter = RussianFilter.shared
    @State private var showFiltered = false

    private func visible(_ songs: [Song]) -> [Song] { showFiltered ? songs : contentFilter.allowed(songs) }

    private var filteredCount: Int {
        guard contentFilter.enabled, let page else { return 0 }
        return page.shelves.flatMap(\.items).filter { contentFilter.blocks($0) }.count
    }

    var body: some View {
        ScrollView {
            if let page = displayed {
                if UIDevice.current.userInterfaceIdiom == .phone, let header = page.header, header.kind == .artist {
                    VStack(alignment: .leading, spacing: PD.section) {
                        VStack(alignment: .leading, spacing: PD.tight) {
                            artistHero(header)
                            artistActions(header, songs: visible(page.songs.filter { !$0.isVideo }))
                                .disabled(self.page == nil)
                        }
                        ForEach(artistShelves(page.shelves)) { ShelfView(shelf: $0, showFiltered: showFiltered) }
                        if filteredCount > 0 { FilteredFooter(count: filteredCount, shown: $showFiltered) }
                        if self.page == nil { placeholder }
                        else { ArtistAboutSection(header: header, localRank: localRank) }
                    }
                    .padding(.bottom, PD.section)
                } else if UIDevice.current.userInterfaceIdiom == .phone, let header = page.header {
                    VStack(alignment: .leading, spacing: 0) {
                        collectionHeader(header, songs: visible(page.songs))
                        placeholder
                        VStack(alignment: .leading, spacing: PD.section) {
                            ForEach(page.shelves) { shelf in
                                if shelf.style == .list {
                                    phoneTracks(visible(shelf.items.compactMap(\.song)),
                                                cover: header.kind == .album ? header.thumbnail : nil)
                                } else {
                                    ShelfView(shelf: shelf, showFiltered: showFiltered)
                                }
                            }
                            if filteredCount > 0 { FilteredFooter(count: filteredCount, shown: $showFiltered) }
                            if header.kind == .album, let text = header.description, !text.isEmpty {
                                DescriptionCard(text: text)
                            }
                        }
                    }
                    .padding(.bottom, PD.section)
                } else {
                    VStack(alignment: .leading, spacing: 24) {
                        if let h = page.header { header(h, songs: visible(page.songs)) }
                        ForEach(page.shelves) { shelf in
                            if shelf.style == .list && page.header?.kind != .artist {
                                trackList(visible(shelf.items.compactMap(\.song)), numbered: page.header?.kind == .album)
                            } else {
                                ShelfView(shelf: shelf, showFiltered: showFiltered)
                            }
                        }
                        if filteredCount > 0 { FilteredFooter(count: filteredCount, shown: $showFiltered) }
                    }
                    .padding(.bottom, 24)
                }
            }
        }
        .overlay {
            ZStack {
                if displayed == nil { placeholder }
            }
            .animation(PM.standard, value: page == nil)
        }
        .modifier(ArtistChrome(active: heroPage, collapse: $collapse, height: heroHeight))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pageWidth = $0 }
        .navigationTitle(UIDevice.current.userInterfaceIdiom == .phone ? "" : (page?.header?.title ?? ""))
        .navigationBarTitleDisplayMode(.inline)
        .task { if page == nil { await load() } }
        .onDisappear {
            if let requestToken { player.cancelCollection(requestToken) }
            requestToken = nil
            starting = false
        }
        .toolbar {
            if heroPage, let name = displayed?.header?.title {
                ToolbarItem(placement: .principal) {
                    Text(name).font(.headline).lineLimit(1)
                        .opacity(min(1, max(0, (collapse - 0.8) * 5)))
                        .accessibilityHidden(collapse < 0.8)
                }
            }
            if let h = page?.header, h.kind == .album || h.kind == .playlist {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button { Task { await saveCopy(h) } } label: {
                            Label(T("Зберегти копію на пристрої"), systemImage: "square.and.arrow.down.on.square")
                        }
                        Button { Task { await downloadAll(h) } } label: {
                            Label(T("Завантажити"), systemImage: "arrow.down.circle")
                        }.disabled(PhonePolicy.offline)
                    } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityLabel(T("Більше"))
                    .disabled(collecting)
                }
            }
        }
        .phoneToast($notice, symbol: "checkmark.circle")
    }

    @MainActor private func load() async {
        do {
            error = nil
            let result: Page
            if let expectedArtist {
                let (matched, confirmed) = try await expectedArtist.confirmedPage()
                guard !Task.isCancelled else { return }
                channel = matched.browseID
                result = confirmed
            } else {
                result = try await YTMusic.shared.browse(browseId)
            }
            guard !Task.isCancelled else { return }
            page = result
            if let header = result.header, header.kind == .artist {
                let ranking = await StatsMemo.calc(music, days: 28).artists
                guard !Task.isCancelled else { return }
                localRank = ranking.firstIndex { $0.0.localizedCaseInsensitiveCompare(header.title) == .orderedSame }
                    .map { $0 + 1 }
            }
            guard !Task.isCancelled else { return }
            error = nil
            if UIDevice.current.userInterfaceIdiom == .phone {
                PlayerController.shared?.preheat(result.shelves.flatMap(\.items).compactMap(\.song))
            }
            await preferAlbumAudio()
        } catch { if !Task.isCancelled { self.error = error.userMessage } }
    }

    /// Album pages sometimes list the music video where the album audio exists: swap those rows for the audio.
    @MainActor private func preferAlbumAudio() async {
        guard var shown = page, let header = shown.header, header.kind == .album || header.kind == .playlist,
              let pid = header.playlistId,
              shown.songs.contains(where: { AudioVersion.isClip($0.videoType) }),
              let queue = try? await YTMusic.shared.playlistSongs(pid), !Task.isCancelled else { return }
        for i in shown.shelves.indices where shown.shelves[i].style == .list {
            let rows = shown.shelves[i].items.compactMap(\.song)
            guard rows.count == shown.shelves[i].items.count else { continue }
            // Only an album page lists the recording's own length; a playlist lists the clip's.
            let swapped = AudioVersion.replace(rows, with: queue, checkLength: header.kind == .album)
            for (row, audio) in zip(rows, swapped) { AudioVersions.shared.remember(clip: row.id, audio: audio.id) }
            shown.shelves[i].items = swapped.map(Item.song)
        }
        page = shown
    }

    private var heroPage: Bool { UIDevice.current.userInterfaceIdiom == .phone && displayed?.header?.kind == .artist }
    private var heroHeight: CGFloat { min(pageWidth * 1.05, 440) }

    private func artist(_ header: PageHeader) -> TasteArtist {
        TasteArtist(name: header.title, browseID: channel ?? browseId,
                    thumbnail: header.thumbnail ?? expectedArtist?.thumbnail)
    }

    private func artistHero(_ header: PageHeader) -> some View {
        let height = heroHeight
        let picture = artist(header).thumbnail
        return Color.clear
            .frame(height: height)
            .overlay {
                RemoteImage(url: YTParser.resize(picture, width: 1200, height: Int(1200 * height / max(1, pageWidth))), sharp: true,
                            preview: YTParser.resize(picture, width: 120, height: Int(120 * height / max(1, pageWidth))), cardURL: picture)
            }
            .clipped()
            // The clock and the back button stay readable over a light photo (AH8).
            .overlay(alignment: .top) {
                LinearGradient(colors: [.black.opacity(0.45), .clear], startPoint: .top, endPoint: .bottom).frame(height: 110)
            }
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [palette.base.opacity(0), palette.base], startPoint: .top, endPoint: .bottom)
                    .frame(height: height * 0.45)
            }
            .accessibilityHidden(true)
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: PD.tight / 2) {
                    Text(header.title).font(PT.hero)
                        .lineLimit(dynamicType >= .xLarge ? 3 : 2).minimumScaleFactor(0.8)
                        .accessibilityAddTraits(.isHeader)
                    ArtistBondLine(artist: artist(header), subtitle: header.secondSubtitle, faded: collapse > 0.6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, PD.margin)
                .opacity(min(1, max(0, (0.9 - collapse) / 0.3)))
            }
    }

    /// One calm row: play, then shuffle and follow as circles, all 44 pt high (AH2).
    private func artistActions(_ header: PageHeader, songs: [Song]) -> some View {
        let artist = artist(header)
        let selected = taste.artists.contains { $0.matches(artist) }
        let idle = starting || (songs.isEmpty && header.playlistId == nil && header.radioPlaylistId == nil)
        return HStack(spacing: PD.gap) {
            Button { play(header, songs: songs, shuffled: false) } label: {
                Label(T("Відтворити"), systemImage: "play.fill")
                    .font(.subheadline.weight(.semibold)).lineLimit(1)
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .foregroundStyle(palette.onTint)
                    .padding(.horizontal, PD.margin)
                    .frame(maxWidth: .infinity, minHeight: PD.action)
                    .background(palette.tint, in: Capsule())
            }
            .disabled(idle)
            Button { play(header, songs: songs, shuffled: true) } label: { circle("shuffle", on: false) }
                .accessibilityLabel(T("Перемішати"))
                .disabled(idle)
            Button {
                if selected { taste.setArtists(taste.artists.filter { !$0.matches(artist) }) }
                else { taste.setArtists(taste.artists + [artist]) }
            } label: { circle(selected ? "checkmark" : "plus", on: selected) }
            .accessibilityLabel(selected ? T("Відписатися") : T("Підписатися"))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .sensoryFeedback(.impact(weight: .light), trigger: selected) { _, _ in Haptics.on }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, PD.margin)
    }

    private func circle(_ symbol: String, on: Bool) -> some View {
        Image(systemName: symbol).font(.body.weight(.semibold))
            .contentTransition(.symbolEffect(.replace))
            .foregroundStyle(on ? palette.tint : Color.primary)
            .frame(width: PD.action, height: PD.action)
            .background(Color.primary.opacity(0.10), in: Circle())
            .contentShape(Circle())
            .animation(PM.quick, value: symbol)
    }

    private enum ArtistShelfKind: CaseIterable {
        case songs, albums, playlists, other, artists

        init(items: [Item]) {
            if items.isEmpty {
                self = .other
            } else if items.allSatisfy({ $0.song != nil }) {
                self = .songs
            } else if items.allSatisfy({ if case .album = $0 { return true }; return false }) {
                self = .albums
            } else if items.allSatisfy({ if case .playlist = $0 { return true }; return false }) {
                self = .playlists
            } else if items.allSatisfy(\.isArtist) {
                self = .artists
            } else {
                self = .other
            }
        }

        var title: String? {
            switch self {
            case .songs: T("Пісні")
            case .albums: T("Альбоми")
            case .playlists: T("Плейлисти")
            case .artists: T("Подібні виконавці")
            case .other: nil
            }
        }
    }

    private func artistShelves(_ shelves: [Shelf]) -> [Shelf] {
        var result: [Shelf] = []
        for kind in ArtistShelfKind.allCases {
            for var shelf in shelves where ArtistShelfKind(items: shelf.items) == kind {
                if shelf.title == nil { shelf.title = kind.title }
                result.append(shelf)
            }
        }
        return result
    }

    @ViewBuilder private func header(_ h: PageHeader, songs: [Song]) -> some View {
        VStack(spacing: 12) {
            RemoteImage(url: YTParser.resize(h.thumbnail, 800), round: h.kind == .artist)
                .frame(width: h.kind == .artist ? 200 : 240, height: h.kind == .artist ? 200 : 240)
                .shadow(radius: 10, y: 4)
            Text(h.title).font(.title2.bold()).multilineTextAlignment(.center)
            if !h.subtitle.isEmpty { Text(h.subtitle).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center) }
            if !h.secondSubtitle.isEmpty { Text(h.secondSubtitle).font(.caption).foregroundStyle(.secondary) }
            let actions = dynamicType >= .xLarge
                ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
            actions {
                Button { play(h, songs: songs, shuffled: false) } label: { Label(T("Відтворити"), systemImage: "play.fill").frame(maxWidth: .infinity) }
                    .buttonStyle(.pmPrimary)
                Button { play(h, songs: songs, shuffled: true) } label: { Label(T("Перемішати"), systemImage: "shuffle").frame(maxWidth: .infinity) }
                    .buttonStyle(.pmSecondary)
            }
            .disabled(starting || (songs.isEmpty && h.playlistId == nil && h.radioPlaylistId == nil))
            .padding(.horizontal, PD.margin)
            if let description = h.description, !description.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(description).font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(expanded || dynamicType.isAccessibilitySize ? nil : 4)
                        .fixedSize(horizontal: false, vertical: true)
                    if !dynamicType.isAccessibilitySize {
                        Button(expanded ? T("Згорнути") : T("Більше")) { expanded.toggle() }
                            .font(.subheadline.bold()).frame(minHeight: 44)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, PD.margin)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top)
    }

    private func collectionHeader(_ h: PageHeader, songs: [Song]) -> some View {
        let (author, facts) = CollectionFacts.split(h.subtitle, h.secondSubtitle)
        return CollectionHeader(title: h.title, primary: author, meta: facts, metaLines: 1,
                                note: h.kind == .album ? nil : h.description,
                                canPlay: !(songs.isEmpty && h.playlistId == nil && h.radioPlaylistId == nil), starting: starting,
                                play: { play(h, songs: songs, shuffled: false) },
                                shuffle: { play(h, songs: songs, shuffled: true) }) {
            RemoteImage(url: YTParser.resize(h.thumbnail, 800), preview: YTParser.resize(h.thumbnail, 120), cardURL: h.thumbnail)
        }
    }

    private func phoneTracks(_ songs: [Song], cover: String? = nil) -> some View {
        return LazyVStack(spacing: 0) {
            ForEach(Array(songs.enumerated()), id: \.offset) { i, s in
                Button {
                    player.playSongs(songs, startAt: i)
                    appendRest(after: songs)
                } label: {
                    SongRow(song: s, fallbackCover: cover)
                        .padding(.horizontal, PD.margin).padding(.vertical, PD.tight - 2)
                        // Rows of one list are one height, with a second line or without (F39).
                        .frame(minHeight: 60)
                }.buttonStyle(.plain)
            }
        }
        .coversAhead(songs)
    }

    private func trackList(_ songs: [Song], numbered: Bool) -> some View {
        VStack(spacing: 10) {
            ForEach(Array(songs.enumerated()), id: \.offset) { i, s in
                Button {
                    player.playSongs(songs, startAt: i)
                    appendRest(after: songs)
                } label: { SongRow(song: s, index: numbered ? i : nil) }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, PD.margin)
        .coversAhead(songs)
    }

    /// The page shows only the first songs of a long playlist: the rest join the queue once they are loaded.
    private func appendRest(after shown: [Song]) {
        guard let h = page?.header, h.kind != .artist, h.playlistId != nil else { return }
        Task {
            let all = await allSongs(h)
            guard all.count > shown.count, visible(all).first?.id == shown.first?.id else { return }
            player.continueQueue(with: all, after: shown)
        }
    }

    /// The whole album or playlist, not only the rows the page shows.
    @MainActor private func allSongs(_ h: PageHeader) async -> [Song] {
        let shown = page?.songs ?? []
        guard let pid = h.playlistId else { return shown }
        collecting = true
        defer { collecting = false }
        let all = (try? await YTMusic.shared.playlistSongs(pid)) ?? []
        return all.isEmpty ? shown : all
    }

    @MainActor private func saveCopy(_ h: PageHeader) async {
        let songs = await allSongs(h)
        guard !songs.isEmpty else { return }
        _ = music.createPlaylist(h.title, songs: songs, description: h.description ?? "")
        notice = T("Створено локальну копію")
    }

    @MainActor private func downloadAll(_ h: PageHeader) async {
        let songs = await allSongs(h)
        guard !songs.isEmpty else { return }
        Downloads.shared.download(songs)
        notice = T("Завантаження розпочато")
    }

    /// Plays the whole album / playlist (all of it, not only what the page shows), or the artist's radio.
    private func play(_ h: PageHeader, songs: [Song], shuffled: Bool) {
        let pid = h.kind == .artist ? (h.playlistId ?? (songs.isEmpty ? h.radioPlaylistId : nil)) : h.playlistId
        guard let pid else { player.playAll(songs, shuffled: shuffled); return }
        starting = true
        let profile = taste.profileID
        let generation = player.loadGeneration
        let fetch = Task { (try? await YTMusic.shared.playlistSongs(pid)) ?? [] }
        let token = player.beginCollection(fetch)
        requestToken = token
        Task { @MainActor in
            let timeout = Task {
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                if !Task.isCancelled { fetch.cancel() }
            }
            let all = await fetch.value
            timeout.cancel()
            guard requestToken == token else { return }
            requestToken = nil
            starting = false
            guard player.collectionRequest == token else { return }
            player.cancelCollection(token)
            guard !Task.isCancelled, taste.profileID == profile, player.loadGeneration == generation else { return }
            let playable = all.filter { !$0.isVideo || h.kind != .artist }
            let chosen = playable.isEmpty ? songs : playable
            if chosen.isEmpty { notice = T("Не вдалося завантажити"); return }
            player.playAll(chosen, shuffled: shuffled)
        }
    }
}

// MARK: - Liked songs (in the Library tab)

struct LikedSongsView: View {
    var body: some View { UserPlaylistView(id: nil) }
}

/// The artist page runs its photo under the status bar; the bar appears as the photo leaves (AH1, AH5).
private struct ArtistChrome: ViewModifier {
    var palette = PhonePalette()
    let active: Bool
    @Binding var collapse: CGFloat
    let height: CGFloat

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), active {
            content
                .ignoresSafeArea(edges: .top)
                .phoneHeroEdges()
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    min(1, max(0, (geometry.contentOffset.y + geometry.contentInsets.top) / max(1, height - 100)))
                } action: { _, value in collapse = value }
                .toolbarBackground(palette.backing, for: .navigationBar)
                .toolbarBackground(collapse > 0.9 ? Visibility.visible : Visibility.hidden, for: .navigationBar)
                .toolbarColorScheme(collapse < 0.8 ? ColorScheme.dark : nil, for: .navigationBar)
        } else { content }
    }
}

/// One look for every genre: 16:9, the same shade from below, the name bottom left. Without a picture, our own art.
private struct GenreTile: View {
    let title: String
    let color: Color
    let art: String?

    var body: some View {
        Color.clear
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if let art {
                    RemoteImage(url: art, sharp: true).transition(.phoneFade)
                } else {
                    PhoneArtFallback(color: color)
                }
            }
            .overlay(alignment: .bottom) {
                GeometryReader { geometry in
                    LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                        .frame(height: geometry.size.height * 0.6)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
            .overlay(alignment: .bottomLeading) {
                Text(title).font(PT.section).foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .padding(PD.gap)
            }
            .clipShape(RoundedRectangle(cornerRadius: PD.heroRadius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: PD.heroRadius, style: .continuous))
    }
}
