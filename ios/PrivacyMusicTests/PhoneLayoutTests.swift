import SwiftUI
import XCTest
@testable import PrivacyMusic

final class PhoneLayoutTests: XCTestCase {
    @MainActor
    func testPhoneScreens() async throws {
        let library = LibraryStore()
        let player = try XCTUnwrap(PlayerController.shared)
        let defaults = UserDefaults.standard
        let keys = ["phone.theme", "phone.dense", "phone.tasteComplete"]
        let original = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, original) { defaults.set(value, forKey: key) } }
        defaults.set(true, forKey: "phone.tasteComplete")
        let song = Song(id: "dQw4w9WgXcQ", title: "Never Gonna Give You Up",
                        artists: [NameRef(name: "Rick Astley", id: nil)], duration: 213,
                        thumbnail: "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg")
        if let url = song.thumbnail { _ = await ImageCache.shared.load(url) }
        player.play([song.track], startAt: 0)
        player.pause()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let music = MusicLibrary(directory: directory)
        music.setLiked(song, true)
        let weekend = music.createPlaylist("Weekend", songs: [song])
        for _ in 0..<7 {
            let token = try XCTUnwrap(music.startPlay(song))
            music.updatePlay(token, ms: 200000, final: false)
        }
        // Typed up front: the type checker gives up on a literal this long.
        let frames: [(String, AnyView, Int, Int)] = [
            ("Home", AnyView(RootView()), 393, 852),
            ("Player", AnyView(NowPlayingView()), 393, 790),
            ("Compact", AnyView(NowPlayingView()), 375, 610),
            ("Library", AnyView(NavigationStack { LibraryView().phoneSurface() }), 393, 852),
            ("Dense", AnyView(NavigationStack { LibraryView().phoneSurface() }), 375, 740),
            ("Stats", AnyView(NavigationStack { StatsView() }), 393, 852),
            ("Taste", AnyView(PhoneTastePicker()), 393, 852),
            ("Appearance", AnyView(NavigationStack { PhoneSettings() }), 393, 852),
            ("Backup", AnyView(NavigationStack { PhoneBackupView() }), 393, 852),
            ("Profiles", AnyView(NavigationStack { ProfilesView() }), 393, 852),
            ("Account", AnyView(NavigationStack { AccountView() }), 393, 852),
            ("XLAccount", AnyView(NavigationStack { AccountView() }.dynamicTypeSize(.xLarge)), 393, 852),
            ("ProfileEditor", AnyView(ProfileEditor(card: ProfileCard(nick: String(repeating: "W", count: 24), bio: "Слухаю все")) {}), 393, 852),
            ("ShareProfile", AnyView(ProfileShareSheet(card: ProfileCard(), banner: nil,
                                                       month: StatsView.calc(plays: music.plays, songs: music.songs, days: 30))), 393, 852),
            ("Sound", AnyView(NavigationStack { PlaybackOptions() }), 393, 852),
            ("Privacy", AnyView(NavigationStack { PrivacyOptions() }), 393, 852),
            ("Cache", AnyView(NavigationStack { OfflineMusicView() }), 393, 852),
            ("TripPicker", AnyView(NavigationStack { TripPicker(songs: [song.track], chosen: .constant([song.track.id])) }), 393, 852),
            ("LargeType", AnyView(RootView().dynamicTypeSize(.accessibility2)), 375, 740),
            ("LargePlayer", AnyView(NowPlayingView().dynamicTypeSize(.accessibility2)), 375, 690),
            ("Playlists", AnyView(NavigationStack { PlaylistsView().phoneSurface() }), 393, 852),
            ("Playlist", AnyView(NavigationStack { UserPlaylistView(id: weekend.id).phoneSurface() }), 393, 852),
            ("Liked", AnyView(NavigationStack { LikedSongsView().phoneSurface() }), 393, 852),
            ("Downloads", AnyView(NavigationStack { DownloadsView().phoneSurface() }), 393, 852),
            ("History", AnyView(NavigationStack { HistoryView().phoneSurface() }), 393, 852),
            ("Queue", AnyView(NavigationStack { QueueView().phoneSurface() }), 393, 852),
            ("Search", AnyView(NavigationStack { SearchView().phoneSurface() }), 393, 852),
            ("Actions", AnyView(PhonePlayerActions(track: song.track)), 393, 852),
            ("Equalizer", AnyView(EqualizerSheet()), 393, 852),
            ("Devices", AnyView(NavigationStack { DevicesView().phoneSurface() }), 393, 852),
            ("AddToPlaylist", AnyView(AddToPlaylistSheet(songs: [song])), 393, 852),
            ("ImportPlaylist", AnyView(ImportPlaylistSheet()), 393, 852),
            ("HomeLight", AnyView(RootView()), 393, 852),
            ("LibraryLight", AnyView(NavigationStack { LibraryView().phoneSurface() }), 393, 852),
            ("PlayerLight", AnyView(NowPlayingView()), 393, 790),
            ("Settings", AnyView(NavigationStack { SettingsView() }), 393, 852),
            ("Languages", AnyView(NavigationStack { LanguageList(language: .constant("uk")) }), 393, 852),
            ("light-settings", AnyView(NavigationStack { SettingsView() }), 393, 852),
            ("light-playlist", AnyView(NavigationStack { UserPlaylistView(id: weekend.id).phoneSurface() }), 393, 852),
            ("light-queue", AnyView(NavigationStack { QueueView().phoneSurface() }), 393, 852),
            ("light-search", AnyView(NavigationStack { SearchView().phoneSurface() }), 393, 852),
            ("light-player", AnyView(NowPlayingView()), 393, 790),
            ("XLHome", AnyView(RootView().dynamicTypeSize(.xLarge)), 393, 852),
            ("XLPlaylist", AnyView(NavigationStack { UserPlaylistView(id: weekend.id).phoneSurface() }.dynamicTypeSize(.xLarge)), 393, 852),
            ("XLLiked", AnyView(NavigationStack { LikedSongsView().phoneSurface() }.dynamicTypeSize(.xLarge)), 393, 852),
            ("XLDownloads", AnyView(NavigationStack { DownloadsView().phoneSurface() }.dynamicTypeSize(.xLarge)), 393, 852),
            ("light-add", AnyView(AddToPlaylistSheet(songs: [song])), 393, 852),
            ("IssueCard", AnyView(PlaybackIssueCard(track: song.track, reason: "YouTube просить увійти. Спробуйте вбудований плеєр або відкрийте оригінал.",
                                                    canRetry: true, youtube: URL(string: "https://www.youtube.com"), skip: {}, retry: {},
                                                    watch: {}, alternative: {}, close: {}).dynamicTypeSize(.xLarge)), 393, 300),
            ("NameSheet", AnyView(NameSheet(title: "Новий плейлист", confirm: "Створити") { _, _ in }), 393, 400)
        ]
        for (label, screen, width, height) in frames {
            let dark = !["Compact", "Settings", "HomeLight", "LibraryLight", "PlayerLight",
                         "light-settings", "light-playlist", "light-queue", "light-search", "light-player", "light-add"].contains(label)
            defaults.set(dark ? 2 : 1, forKey: "phone.theme")
            defaults.set(label == "Dense" || label == "Compact", forKey: "phone.dense")
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
            let root = UIHostingController(rootView: screen.environmentObject(player)
                .environmentObject(library).environmentObject(music).environmentObject(Downloads.shared)
                .environmentObject(Link.shared).tint(.pink))
            window.overrideUserInterfaceStyle = dark ? .dark : .light
            window.rootViewController = root
            window.isHidden = false
            defer { window.isHidden = true }
            try await Task.sleep(nanoseconds: ["Home", "Taste", "HomeLight", "XLHome"].contains(label) ? 3_000_000_000 : 550_000_000)
            root.view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(bounds: root.view.bounds).image { _ in
                root.view.drawHierarchy(in: root.view.bounds, afterScreenUpdates: true)
            }
            XCTAssertGreaterThan(image.pngData()?.count ?? 0, 10000)
            let attachment = XCTAttachment(image: image)
            attachment.name = "iPhone-" + label
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
