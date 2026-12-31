import SwiftUI

struct RootView: View {
    let player: PlayerController

    var body: some View { RootContent(player: player) }
}

/// Observe the presentation here. The navigation value is built by the parent, outside this observation.
private struct PlayerLayers<Tabs: View, Layers: View>: View {
    let tabs: Tabs
    let decorate: (Tabs) -> Layers
    var body: some View { decorate(tabs) }
}

/// The tabs observe only song presence through hasSongChanges.
private struct RootContent: View {
    private enum Tab: Hashable { case home, search, library, settings }
    let player: PlayerController
    @State private var hasSong: Bool
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var downloads: Downloads
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var size
    @AppStorage("phone.tasteComplete") private var complete = false
    @AppStorage(I18n.defaultsKey) private var language = I18n.defaultLanguage
    @State private var tabletPlayerShown = false
    private var showNowPlaying: Bool {
        get { phone ? transition.shown : tabletPlayerShown }
        nonmutating set {
            guard phone else { tabletPlayerShown = newValue; return }
            transition.still = reduceMotion
            if newValue { transition.open() } else { transition.close() }
        }
    }
    @State private var transition = PlayerTransition()
    @State private var selection = RootContent.startTab
    @AppStorage("phone.classicTabs") private var classicTabs = false
    var palette = PhonePalette()

    init(player: PlayerController) {
        self.player = player
        // Right in the first frame: the mini player and the bar must not jump in after the launch.
        _hasSong = State(initialValue: player.current != nil)
    }

    /// The tab the app opens on (Settings → Customization).
    private static var startTab: Tab {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return .home }
        switch UserDefaults.standard.string(forKey: Customize.startTabKey) {
        case "library": return .library
        case "search": return .search
        default: return .home
        }
    }
    private var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    private var type: DynamicTypeSize {
        if !phone || size.isAccessibilitySize || palette.scale == 0 { return size }
        return palette.scale > 0 ? max(size, .xLarge) : .medium
    }

    var body: some View {
        let _ = Diag.mark("root")
        #if DEBUG
        let _ = BodyChanges.on ? Self._printChanges() : ()
        #endif
        PlayerLayers(tabs: navigation.environment(\.tabPlayer, phone ? transition : nil)) { tabs in
            decorate(tabs)
        }
    }

    private func decorate<Tabs: View>(_ tabs: Tabs) -> some View {
        tabs
        .diagTrace(tab: "\(selection)", player: showNowPlaying)
        .environment(transition)
        .onChange(of: transition.mounted) { _, mounted in
            guard !mounted, let credit = transition.pendingCredit else { return }
            transition.pendingCredit = nil
            PlayerRouter.shared.credit = credit
        }
        .onReceive(RussianFilter.shared.$revision.dropFirst()) { _ in
            player.applyContentFilter()
            HomeFeed.shared.refilter()
        }
        .environment(\.dynamicTypeSize, type)
        .modifier(PhonePower())
        // No scroll bars anywhere; covers and sheets have their own trees and set it again.
        .scrollIndicators(.hidden, axes: .vertical)
        .tint(phone ? palette.tint : nil)
        .preferredColorScheme(phone ? palette.mode : nil)
        // Dates and numbers follow the app language, not the iPhone region ("13 грудня 2026", not "13 December 2026").
        .environment(\.locale, language == "system" ? Locale.autoupdatingCurrent : Locale(identifier: I18n.current))
        .fullScreenCover(isPresented: Binding(get: { phone && !complete }, set: { _ in })) {
            PhoneTastePicker().modifier(PhonePower()).environment(\.dynamicTypeSize, type).interactiveDismissDisabled()
                .scrollIndicators(.hidden, axes: .vertical)
        }
        // The iPad keeps the system cover; on the phone the player is a layer (below).
        .fullScreenCover(isPresented: Binding(get: { !phone && showNowPlaying }, set: { showNowPlaying = $0 })) {
            largePlayer
        }
        .sheet(item: Binding(get: { showNowPlaying ? nil : music.addToPlaylist }, set: { music.addToPlaylist = $0 })) { pick in AddToPlaylistSheet(songs: pick.songs) }
        .phoneToast(Binding(get: { downloads.lastError }, set: { downloads.lastError = $0 }), lift: miniLift)
        .phoneToast(Binding(get: { music.storageError }, set: { music.storageError = $0 }), lift: miniLift)
        .onOpenURL { url in
            if url.scheme == PlayerActivityAttributes.openURL.scheme, url.host == "player", player.current != nil {
                showNowPlaying = true
            }
        }
        .modifier(PlaybackFailureAlert(enabled: !showNowPlaying, lift: miniLift))
        .accessibilityHidden(phone && showNowPlaying)
        // Under the open, still player nothing is drawn. A close sets `moving` in the same transaction, so the tabs
        // and their bar are back on its very first frame. `progress` is read only while the player stands still.
        .opacity(transition.shown && !transition.moving && transition.progress >= 1 ? 0 : 1)
        .onReceive(player.hasSongChanges) { present in
            hasSong = present
            if phone && !present { transition.close() }
        }
        .overlay {
            if phone {
                PlayerHost(model: transition) {
                    largePlayer
                        .environment(\.playerClose) { showNowPlaying = false }
                        .accessibilityAction(.escape) { showNowPlaying = false }
                }
            }
        }
        .environment(transition)
        // Home's edit mode (HM1): leaving that screen any way counts as "Done".
        .onChange(of: selection) { _, tab in if tab != .home { HomeEditSession.shared.finish() } }
        .onChange(of: showNowPlaying) { _, shown in if shown { HomeEditSession.shared.finish() } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            HomeEditSession.shared.finish()
        }
    }

    private var largePlayer: some View {
        NowPlayingView().environment(\.dynamicTypeSize, type).tint(phone ? palette.tint : nil).modifier(PhonePower())
            .scrollIndicators(.hidden, axes: .vertical)
            .modifier(PlaybackFailureAlert(enabled: showNowPlaying))
    }

    /// The mini player tells the large one where to grow from.
    private func anchored<Content: View>(_ content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            if !frame.isEmpty { transition.miniFrame = frame }
        }
    }

    /// How far notices rise so that they stand above the mini player, not on it.
    private var miniLift: CGFloat { sliding && !showNowPlaying && hasSong ? PD.rowArt : 0 }

    /// The tabs are pages that slide, by a tap and under a finger alike. On iOS 26 that is both navigations: the
    /// system's bar stands over the pages either way. Before it, «Класична навігація» keeps the system tabs.
    private var sliding: Bool {
        guard phone else { return false }
        if #available(iOS 26.0, *) { return true }
        if #available(iOS 18.0, *) { return !classicTabs }
        return false
    }

    private var page: Binding<Int> {
        Binding(get: { selection == .library ? 1 : selection == .search ? 2 : 0 },
                set: { selection = $0 == 1 ? .library : $0 == 2 ? .search : .home })
    }

    @ViewBuilder private var navigation: some View {
        if sliding, #available(iOS 18.0, *) {
            PhonePager(page: page, items: [(T("Головна"), "house.fill"), (T("Медіатека"), "music.note.list"),
                                           (T("Пошук"), "magnifyingglass")], song: hasSong,
                       classic: classicTabs) { index in
                switch index {
                case 1: LibraryView()
                case 2: SearchView()
                default: home
                }
            } accessory: {
                if hasSong {
                    // iOS 26 draws the capsule itself (the system's accessory); older systems get our own.
                    if #available(iOS 26.0, *) {
                        anchored(PlayerAccessory { showNowPlaying = true })
                    } else {
                        anchored(MiniPlayer(open: { showNowPlaying = true }, docked: true))
                    }
                }
            }
        } else {
            VStack(spacing: 0) {
                tabs.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                if hasSong { MiniPlayer { showNowPlaying = true } }
            }
            .background { if phone { PhoneBackdrop() } }
        }
    }

    private var tabs: some View {
        TabView(selection: $selection) {
            tab { home }
            .tabItem { Label(T("Головна"), systemImage: "house.fill") }.tag(Tab.home)
            tab { LibraryView() }
                .tabItem { Label(T("Медіатека"), systemImage: "music.note.list") }.tag(Tab.library)
            tab { SearchView() }
                .tabItem { Label(T("Пошук"), systemImage: "magnifyingglass") }.tag(Tab.search)
            if !phone {
                tab { SettingsView() }
                    .tabItem { Label(T("Налаштування"), systemImage: "gearshape") }.tag(Tab.settings)
            }
        }
    }

    private var home: some View {
        HomeView(openSearch: { selection = .search }, openLibrary: { selection = .library })
            .toolbar {
                if phone {
                    ToolbarItem(placement: .topBarLeading) {
                        NavigationLink { AccountView().phoneBack() } label: {
                            ProfileAvatar(id: ProfileStore.shared.active, size: 30)
                                .accessibilityLabel(T("Акаунт"))
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink { SettingsView().phoneBack() } label: {
                            Image(systemName: "gearshape").accessibilityLabel(T("Налаштування"))
                        }
                    }
                }
            }
    }

    private func turnTab(_ step: Int) {
        let next = min(2, max(0, page.wrappedValue + step))
        if next != page.wrappedValue { page.wrappedValue = next }
    }

    private func tab<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        NavigationStack {
            // One registration per tab stack: Library pages open albums and artists too.
            content().phoneSurface(root: true).musicDestinations()
                .background { if phone { TabSwipe(turn: turnTab) } }
        }
    }
}

/// The system back button (with its edge swipe that follows the finger), shown as a chevron only.
private struct PhoneBack: ViewModifier {
    func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .phone {
            content.toolbarRole(.editor)
        } else { content }
    }
}

extension View { func phoneBack() -> some View { modifier(PhoneBack()) } }

private struct PlaybackFailureAlert: ViewModifier {
    @EnvironmentObject private var player: PlayerController
    let enabled: Bool
    var lift: CGFloat = 0
    @State private var embedded: Track?
    @State private var alternative: Track?
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
        .sheet(item: $embedded) { track in YouTubePlayback(track: track).phoneSheet() }
        .sheet(item: Binding(get: { enabled ? player.officialTrack : nil }, set: { if enabled { player.officialTrack = $0 } })) { track in
            YouTubePlayback(track: track).phoneSheet()
        }
        .sheet(item: $alternative) { track in AlternativeView(track: track).phoneSheet() }
        .overlay(alignment: .bottom) {
            ZStack(alignment: .bottom) {
            if enabled, let failure = player.failure {
                issueCard(failure)
                    .padding(.bottom, PD.overlayBottom + lift)
                    .transition(noticeTransition)
            }
            if enabled, let note = player.notice, player.failure == nil {
                PhoneToast(text: note, symbol: "info.circle")
                    .padding(.bottom, PD.overlayBottom + lift)
                    .transition(noticeTransition)
            }
            }
            .animation(PM.standard, value: player.notice)
            .animation(PM.sheet, value: player.failure?.id)
        }
    }

    private var noticeTransition: AnyTransition {
        reduceMotion ? .phoneFade : .move(edge: .bottom).combined(with: .opacity)
    }

    private func issueCard(_ failure: PlayerController.Failure) -> some View {
        let id = failure.track.videoId
        let youtube = !PhonePolicy.offline ? id.flatMap { PlaylistShare.isID($0) ? URL(string: "https://www.youtube.com/watch?v=" + $0) : nil } : nil
        let reason = !failure.needsLogin ? failure.message
            : StreamResolver.ageCheck(failure.message) ? T("YouTube просить підтвердити вік. Відкрийте пісню в YouTube.")
            : T("YouTube просить увійти. Спробуйте вбудований плеєр або відкрийте оригінал.")
        return PlaybackIssueCard(track: failure.track, reason: reason, canRetry: !failure.needsLogin, youtube: youtube,
                                 skip: { if player.loadGeneration == failure.id { player.skipFailed() } },
                                 retry: { if player.loadGeneration == failure.id { player.resume() } },
                                 watch: { embedded = failure.track },
                                 alternative: { alternative = failure.track },
                                 close: { player.failure = nil })
    }
}

private struct AlternativeView: View {
    let track: Track
    private var player: PlayerController { PlayerController.shared! } // no state read here: not observed
    @Environment(\.dismiss) private var dismiss
    @State private var songs: [Song] = []
    @State private var loading = true
    @State private var error: String?
    var body: some View {
        NavigationStack {
            List(songs) { song in
                Button {
                    player.playAlternative(song, for: track)
                    dismiss()
                } label: { SongRow(song: song) }.buttonStyle(.plain)
            }.phoneRows()
            .phoneSurface()
            .overlay {
                if loading { PhoneLoading() }
                else if songs.isEmpty { PhoneEmptyState(error ?? T("Нічого не вдалося знайти"), symbol: "magnifyingglass") }
            }
            .navigationTitle(T("Інша версія")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { SheetCloseButton { dismiss() } } }
            .task {
                defer { loading = false }
                do {
                    let shelves = try await YTMusic.shared.search([track.artist, track.title].compactMap { $0 }.joined(separator: " "))
                    var seen = Set<String>()
                    songs = shelves.flatMap(\.items).compactMap(\.song).filter {
                        !$0.isVideo && $0.id != track.videoId && seen.insert($0.id).inserted
                    }
                    player.preheat(songs)
                } catch { self.error = error.userMessage }
            }
        }
    }
}
