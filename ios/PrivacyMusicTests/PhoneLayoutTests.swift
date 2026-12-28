import SwiftUI
import XCTest
@testable import PrivacyMusic

final class PhoneLayoutTests: XCTestCase {
    @MainActor
    func testPhoneScreens() async throws {
        let library = LibraryStore()
        let player = try XCTUnwrap(PlayerController.shared)
        let defaults = UserDefaults.standard
        let keys = ["phone.themeID", "phone.themeAuto", "phone.dense", "phone.tasteComplete", RussianFilter.enabledKey]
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
            ("Home", AnyView(RootView(player: player)), 393, 852),
            ("Player", AnyView(NowPlayingView()), 393, 790),
            ("Compact", AnyView(NowPlayingView()), 375, 610),
            ("Library", AnyView(NavigationStack { LibraryView().phoneSurface() }), 393, 852),
            ("Dense", AnyView(NavigationStack { LibraryView().phoneSurface() }), 375, 740),
            ("Stats", AnyView(NavigationStack { StatsView() }), 393, 852),
            ("Customize", AnyView(NavigationStack { CustomizeView() }), 393, 852),
            ("XLCustomize", AnyView(NavigationStack { CustomizeView() }.dynamicTypeSize(.xLarge)), 393, 852),
            ("HomeNewTile", AnyView(HomePinSheet()), 393, 640),
            ("Content", AnyView(NavigationStack { ContentFilterView() }), 393, 852),
            ("XLContent", AnyView(NavigationStack { ContentFilterView() }.dynamicTypeSize(.xLarge)), 393, 852),
            ("Taste", AnyView(PhoneTastePicker()), 393, 852),
            ("Appearance", AnyView(NavigationStack { PhoneSettings() }), 393, 852),
            ("Backup", AnyView(NavigationStack { PhoneBackupView() }), 393, 852),
            ("Profiles", AnyView(NavigationStack { ProfilesView() }), 393, 852),
            ("XLProfiles", AnyView(NavigationStack { ProfilesView() }.dynamicTypeSize(.xLarge)), 393, 852),
            ("Account", AnyView(NavigationStack { AccountView() }), 393, 852),
            ("XLAccount", AnyView(NavigationStack { AccountView() }.dynamicTypeSize(.xLarge)), 393, 852),
            ("ProfileEditor", AnyView(ProfileEditor(card: ProfileCard(nick: String(repeating: "W", count: 24), bio: "Слухаю все")) {}), 393, 852),
            ("ShareProfile", AnyView(ProfileShareSheet(card: ProfileCard(), banner: nil,
                                                       month: StatsView.calc(plays: music.plays, songs: music.songs, days: 30))), 393, 852),
            ("Sound", AnyView(NavigationStack { PlaybackOptions() }), 393, 852),
            ("SoundQuality", AnyView(NavigationStack { SoundOptions() }), 393, 852),
            ("Licenses", AnyView(NavigationStack { LicensesView() }), 393, 852),
            ("LyricsSettings", AnyView(NavigationStack { LyricsOptions() }), 393, 852),
            ("Recommendations", AnyView(NavigationStack { RecommendationOptions() }), 393, 852),
            ("XLPrivacy", AnyView(NavigationStack { PrivacyOptions() }.dynamicTypeSize(.xLarge)), 393, 852),
            ("About", AnyView(NavigationStack { AboutOptions() }), 393, 852),
            ("Privacy", AnyView(NavigationStack { PrivacyOptions() }), 393, 852),
            ("Cache", AnyView(NavigationStack { OfflineMusicView() }), 393, 852),
            ("TripPicker", AnyView(NavigationStack { TripPicker(songs: [song.track], chosen: .constant([song.track.id])) }), 393, 852),
            ("LargeType", AnyView(RootView(player: player).dynamicTypeSize(.accessibility2)), 375, 740),
            ("LargePlayer", AnyView(NowPlayingView().dynamicTypeSize(.accessibility2)), 375, 690),
            ("Playlists", AnyView(NavigationStack { PlaylistsView().phoneSurface() }), 393, 852),
            ("Playlist", AnyView(NavigationStack { UserPlaylistView(id: weekend.id).phoneSurface() }), 393, 852),
            ("Liked", AnyView(NavigationStack { LikedSongsView().phoneSurface() }), 393, 852),
            ("Downloads", AnyView(NavigationStack { DownloadsView().phoneSurface() }), 393, 852),
            ("History", AnyView(NavigationStack { HistoryView().phoneSurface() }), 393, 852),
            ("Queue", AnyView(NavigationStack { QueueView().phoneSurface() }), 393, 852),
            ("Search", AnyView(NavigationStack { SearchView().phoneSurface() }), 393, 852),
            ("Actions", AnyView(PhonePlayerActions(track: song.track, afterDismiss: { $0() })), 393, 852),
            ("Equalizer", AnyView(EqualizerSheet()), 393, 852),
            ("Devices", AnyView(NavigationStack { DevicesView().phoneSurface() }), 393, 852),
            ("XLDevices", AnyView(NavigationStack { DevicesView().phoneSurface() }.dynamicTypeSize(.xLarge)), 393, 852),
            ("AddToPlaylist", AnyView(AddToPlaylistSheet(songs: [song])), 393, 852),
            ("ImportPlaylist", AnyView(ImportPlaylistSheet()), 393, 852),
            ("HomeLight", AnyView(RootView(player: player)), 393, 852),
            ("LibraryLight", AnyView(NavigationStack { LibraryView().phoneSurface() }), 393, 852),
            ("PlayerLight", AnyView(NowPlayingView()), 393, 790),
            ("Settings", AnyView(NavigationStack { SettingsView() }), 393, 852),
            ("Languages", AnyView(NavigationStack { LanguageList(language: .constant("uk")) }), 393, 852),
            ("light-settings", AnyView(NavigationStack { SettingsView() }), 393, 852),
            ("light-playlist", AnyView(NavigationStack { UserPlaylistView(id: weekend.id).phoneSurface() }), 393, 852),
            ("light-queue", AnyView(NavigationStack { QueueView().phoneSurface() }), 393, 852),
            ("light-search", AnyView(NavigationStack { SearchView().phoneSurface() }), 393, 852),
            ("light-player", AnyView(NowPlayingView()), 393, 790),
            ("XLHome", AnyView(RootView(player: player).dynamicTypeSize(.xLarge)), 393, 852),
            ("XLPlaylist", AnyView(NavigationStack { UserPlaylistView(id: weekend.id).phoneSurface() }.dynamicTypeSize(.xLarge)), 393, 852),
            ("XLLiked", AnyView(NavigationStack { LikedSongsView().phoneSurface() }.dynamicTypeSize(.xLarge)), 393, 852),
            ("XLDownloads", AnyView(NavigationStack { DownloadsView().phoneSurface() }.dynamicTypeSize(.xLarge)), 393, 852),
            // The owner reads at xLarge: every main screen once more at that size (review of 3b).
            ("XLLibrary", AnyView(NavigationStack { LibraryView().phoneSurface() }.dynamicTypeSize(.xLarge)), 393, 852),
            ("XLSearch", AnyView(NavigationStack { SearchView().phoneSurface() }.dynamicTypeSize(.xLarge)), 393, 852),
            ("XLSettings", AnyView(NavigationStack { SettingsView() }.dynamicTypeSize(.xLarge)), 393, 852),
            ("XLPlaylists", AnyView(NavigationStack { PlaylistsView().phoneSurface() }.dynamicTypeSize(.xLarge)), 393, 852),
            ("XLCache", AnyView(NavigationStack { OfflineMusicView() }.dynamicTypeSize(.xLarge)), 393, 852),
            ("XLStats", AnyView(NavigationStack { StatsView() }.dynamicTypeSize(.xLarge)), 393, 852),
            ("XLSound", AnyView(NavigationStack { PlaybackOptions() }.dynamicTypeSize(.xLarge)), 393, 852),
            ("XLEqualizer", AnyView(EqualizerSheet().dynamicTypeSize(.xLarge)), 393, 852),
            ("light-add", AnyView(AddToPlaylistSheet(songs: [song])), 393, 852),
            ("IssueCard", AnyView(PlaybackIssueCard(track: song.track, reason: "YouTube просить увійти. Спробуйте вбудований плеєр або відкрийте оригінал.",
                                                    canRetry: true, youtube: URL(string: "https://www.youtube.com"), skip: {}, retry: {},
                                                    watch: {}, alternative: {}, close: {}).dynamicTypeSize(.xLarge)), 393, 300),
            ("NameSheet", AnyView(NameSheet(title: "Новий плейлист", confirm: "Створити") { _, _ in }), 393, 400),
            ("IssueCardSE", AnyView(PlaybackIssueCard(track: song.track, reason: "YouTube просить увійти. Спробуйте вбудований плеєр або відкрийте оригінал.",
                                                      canRetry: true, youtube: URL(string: "https://www.youtube.com"), skip: {}, retry: {},
                                                      watch: {}, alternative: {}, close: {})), 375, 300),
            ("SEPlayer", AnyView(PhonePlayer()), 375, 647),
            ("XLPlayer", AnyView(PhonePlayer().dynamicTypeSize(.xLarge)), 393, 790),
            ("MaxPlayer", AnyView(PhonePlayer()), 430, 880),
            ("MiddleCover", AnyView(PhonePlayer()), 393, 790),
            ("PlayerQueue", AnyView(PhonePlayer(startsWithQueue: true)), 393, 790),
            ("XLPlayerQueue", AnyView(PhonePlayer(startsWithQueue: true).dynamicTypeSize(.xLarge)), 375, 647)
        ]
        for (label, screen, width, height) in frames {
            // A screen whose layout never settles hangs the whole run: the log names it.
            print("PhoneLayoutTests screen \(label)")
            let dark = !["Compact", "Settings", "HomeLight", "LibraryLight", "PlayerLight",
                         "light-settings", "light-playlist", "light-queue", "light-search", "light-player", "light-add"].contains(label)
            // Three songs from here on: the carousel has neighbours and the queue has rows.
            if label == "MiddleCover" {
                let others = ["First neighbour", "Second neighbour"].enumerated().map { offset, title in
                    Song(id: "neighbour-\(offset)", title: title, artists: [NameRef(name: "Artist", id: nil)], duration: 180)
                }
                player.play([others[0].track, song.track, others[1].track], startAt: 1)
                player.pause()
            }
            RussianFilter.shared.enabled = label.hasSuffix("Content")
            defaults.set(dark ? "shovk" : "perly", forKey: "phone.themeID")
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
