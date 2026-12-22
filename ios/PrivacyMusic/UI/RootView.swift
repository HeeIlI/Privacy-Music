import SwiftUI

struct RootView: View {
    private enum Tab: Hashable { case home, search, library, settings }
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var downloads: Downloads
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var size
    @AppStorage("phone.tasteComplete") private var complete = false
    @AppStorage(I18n.defaultsKey) private var language = I18n.defaultLanguage
    @State private var showNowPlaying = false
    @Namespace private var playerZoom
    @State private var selection = Tab.home
    var palette = PhonePalette()
    private var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    private var type: DynamicTypeSize {
        if !phone || size.isAccessibilitySize || palette.scale == 0 { return size }
        return palette.scale > 0 ? max(size, .xLarge) : .medium
    }

    var body: some View {
        navigation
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
        .fullScreenCover(isPresented: $showNowPlaying) {
            NowPlayingView().environment(\.dynamicTypeSize, type).tint(phone ? palette.tint : nil).modifier(PhonePower())
                .scrollIndicators(.hidden, axes: .vertical)
                .modifier(ZoomDestination(id: "player", namespace: playerZoom))
                .modifier(PlaybackFailureAlert(enabled: true))
        }
        .sheet(item: Binding(get: { showNowPlaying ? nil : music.addToPlaylist }, set: { music.addToPlaylist = $0 })) { pick in AddToPlaylistSheet(songs: pick.songs) }
        .alert(T("Завантаження"), isPresented: Binding(get: { downloads.lastError != nil }, set: { if !$0 { downloads.lastError = nil } })) {
            Button(T("Закрити"), role: .cancel) {}
        } message: { Text(downloads.lastError ?? "") }
        .alert(T("Медіатека"), isPresented: Binding(get: { music.storageError != nil }, set: { if !$0 { music.storageError = nil } })) {
            Button(T("Закрити"), role: .cancel) {}
        } message: { Text(music.storageError ?? "") }
        .onOpenURL { url in
            if url.scheme == PlayerActivityAttributes.openURL.scheme, url.host == "player", player.current != nil {
                showNowPlaying = true
            }
        }
        .modifier(PlaybackFailureAlert(enabled: !showNowPlaying))
    }

    @ViewBuilder private var navigation: some View {
        if phone, #available(iOS 26.1, *) {
            tabs
                .tabBarMinimizeBehavior(reduceMotion || type.isAccessibilitySize ? .never : .onScrollDown)
                .tabViewBottomAccessory(isEnabled: player.current != nil) {
                    PlayerAccessory { showNowPlaying = true }
                        .modifier(ZoomSource(id: "player", namespace: playerZoom))
                }
        } else if phone, #available(iOS 26.0, *) {
            tabs.tabViewBottomAccessory {
                if player.current != nil { PlayerAccessory { showNowPlaying = true }
                        .modifier(ZoomSource(id: "player", namespace: playerZoom)) }
            }
        } else {
            VStack(spacing: 0) {
                tabs.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                if player.current != nil { MiniPlayer { showNowPlaying = true } }
            }
            .background { if phone { PhoneBackdrop() } }
        }
    }

    private var tabs: some View {
        TabView(selection: $selection) {
            tab {
                HomeView(openSearch: { selection = .search }, openLibrary: { selection = .library })
                    .toolbar {
                        if phone {
                            ToolbarItem(placement: .topBarTrailing) {
                                NavigationLink { SettingsView().phoneBack() } label: {
                                    Image(systemName: "gearshape").accessibilityLabel(T("Налаштування"))
                                }
                            }
                        }
                    }
            }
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

    private func tab<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        NavigationStack {
            // One registration per tab stack: Library pages open albums and artists too.
            content().phoneSurface().musicDestinations()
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
    @State private var embedded: Track?
    @State private var alternative: Track?
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
        .alert(T("Не вдалося відтворити"), isPresented: failureShown, presenting: player.failure) { failure in
            if !PhonePolicy.offline, let id = failure.track.videoId, PlaylistShare.isID(id), let url = URL(string: "https://www.youtube.com/watch?v=" + id) {
                Button("Плеєр YouTube тут") { embedded = failure.track }
                Button(T("Інша версія")) { alternative = failure.track }
                Button("YouTube") { openURL(url) }
            }
            if !failure.needsLogin { Button(T("Спробувати ще раз")) { if player.loadGeneration == failure.id { player.resume() } } }
            Button(T("Пропустити")) { if player.loadGeneration == failure.id { player.skipFailed() } }
            Button(T("Закрити"), role: .cancel) {}
        } message: { failure in
            Text(verbatim: failure.track.displayTitle + "\n" + (failure.needsLogin ?
                (StreamResolver.ageCheck(failure.message) ? "YouTube просить підтвердити вік. Відкрийте пісню в YouTube." :
                 "YouTube просить увійти. Спробуйте вбудований плеєр або відкрийте оригінал.") : failure.message))
        }
        .sheet(item: $embedded) { track in YouTubePlayback(track: track).phoneSheet() }
        .sheet(item: Binding(get: { enabled ? player.officialTrack : nil }, set: { if enabled { player.officialTrack = $0 } })) { track in
            YouTubePlayback(track: track).phoneSheet()
        }
        .sheet(item: $alternative) { track in AlternativeView(track: track).phoneSheet() }
        .overlay(alignment: .bottom) {
            ZStack(alignment: .bottom) {
            if enabled, let failure = player.failure, failure.needsLogin {
                LoginFailureBanner(track: failure.track, id: failure.id,
                                   watch: { embedded = failure.track },
                                   skip: { if player.loadGeneration == failure.id { player.skipFailed() } })
                    .padding(.horizontal, 16).padding(.bottom, 84)
                    .transition(noticeTransition)
            }
            if enabled, let note = player.notice {
                Text(note)
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .phoneGlass(radius: PD.heroRadius)
                    .padding(.bottom, 84)
                    .transition(noticeTransition)
            }
            }
            .animation(PM.standard, value: player.notice)
            .animation(PM.standard, value: player.failure?.needsLogin == true)
        }
    }

    private var noticeTransition: AnyTransition {
        reduceMotion ? .phoneFade : .move(edge: .bottom).combined(with: .opacity)
    }

    private var failureShown: Binding<Bool> {
        Binding(get: { enabled && player.failure != nil && player.failure?.needsLogin != true },
                set: { shown in if enabled && !shown { player.failure = nil } })
    }
}

private struct AlternativeView: View {
    let track: Track
    @EnvironmentObject private var player: PlayerController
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
                if loading { ProgressView() }
                else if songs.isEmpty { ContentUnavailableView(error ?? T("Нічого не вдалося знайти"), systemImage: "magnifyingglass") }
            }
            .navigationTitle(T("Інша версія")).navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(T("Закрити")) { dismiss() } }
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

/// Shown instead of an alert when YouTube asks for a sign-in. Moves on by itself after 4 s if the queue has a next song.
private struct LoginFailureBanner: View {
    @EnvironmentObject private var player: PlayerController
    let track: Track
    let id: UUID
    let watch: () -> Void
    let skip: () -> Void
    @State private var held = false

    var body: some View {
        HStack(spacing: 12) {
            // Two lines: a long title must not cut off "unavailable" at the end.
            Text(T("{0} недоступна", track.displayTitle))
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if !PhonePolicy.offline, track.videoId != nil {
                Button(T("Плеєр YouTube")) { held = true; watch() }
            }
            Button(T("Пропустити")) { held = true; skip() }
        }
        .padding(12)
        .phoneGlass(radius: PD.heroRadius)
        .task(id: id) {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled, !held, player.hasNext, player.loadGeneration == id else { return }
            skip()
        }
    }
}
