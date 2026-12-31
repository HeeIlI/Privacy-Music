import Combine
import SwiftUI

/// Privacy Music for iPhone and iPad: YouTube Music (home, search, albums, artists, playlists, streaming) as a guest,
/// plus music files from the device and the phone-backup import. No analytics, no Google SDKs, no accounts,
/// optional direct local pairing and purpose-specific network rules (Music/Net.swift).
@main
struct PrivacyMusicApp: App {
    @StateObject private var library: LibraryStore
    @StateObject private var player: PlayerController
    @StateObject private var profiles = ProfileStore.shared
    @StateObject private var downloads = Downloads.shared
    @StateObject private var link = Link.shared
    @SwiftUI.AppStorage(I18n.defaultsKey) private var language = I18n.defaultLanguage
    @Environment(\.scenePhase) private var scenePhase
    @State private var phaseWork = AppPhaseWork()

    /// Our own sessions keep no cookies (Net.swift); AVPlayer asks the shared store, so it takes none either (C2.2).
    static func refuseSharedCookies(_ store: HTTPCookieStorage = .shared) {
        store.cookieAcceptPolicy = .never
        store.cookies?.forEach(store.deleteCookie)
    }

    init() {
        #if DEBUG
        BodyChanges.start()
        #endif
        UserDefaults.standard.register(defaults: ["phone.transition": 3.0])
        Storage.prepare()
        Self.refuseSharedCookies()
        PhoneThemeMigration.run()
        AheadCache.dropUnmeasured()
        SnowSettings.applySeason()
        // Before the player: it decides about the audio tap as soon as it has a song.
        MixSettings.switchOldOff()
        MixSettings.moveOnlineDefault()
        PlayerController.moveInstantOn()
        MixNightJob.register()
        CPUGuard.shared.start()
        #if PM_DIAGNOSTICS
        // First: everything after it belongs to this build.
        Diag.log("launch", ["build": DiagSummary.build])
        DiagSystem.shared.start()
        DiagSession.checkLastRun()
        #endif
        // The list of names is read once, off the main thread, not by the first row that asks (P12).
        Task.detached(priority: .userInitiated) { _ = RussianFilter.shared }
        let library = LibraryStore()
        // Created right away (not lazily by StateObject): a Live Activity button can launch the app in the
        // background, and its intent needs the controller before any window exists.
        let player = PlayerController(library: library)
        #if DEBUG
        // UI tests only: something in the player without the network.
        if ProcessInfo.processInfo.arguments.contains("-uiTestPlayer") {
            player.play([Track.testTone], startAt: 0)
            player.pause()
        }
        // Two local songs, so the neighbours of a song can be reached without the network.
        if ProcessInfo.processInfo.arguments.contains("-uiTestTones") {
            // Covers of their own, red and blue, so a frame shows whose picture stands under a name.
            var first = Track.testTone
            var second = Track.testTone
            second.id = "bundled:test-tone-2"
            second.title = "Second tone"
            first.hasCover = true
            second.hasCover = true
            try? FileManager.default.createDirectory(at: Storage.covers, withIntermediateDirectories: true)
            for (track, colour) in [(first, UIColor.systemRed), (second, UIColor.systemBlue)] {
                let size = CGSize(width: 400, height: 400)
                let picture = UIGraphicsImageRenderer(size: size).jpegData(withCompressionQuality: 0.9) { context in
                    colour.setFill()
                    context.fill(CGRect(origin: .zero, size: size))
                }
                if let file = track.coverURL { try? picture.write(to: file) }
            }
            player.play([first, second], startAt: 0)
            player.pause()
        }
        SoundTraceFixture.startIfAsked(player)
        if ProcessInfo.processInfo.arguments.contains("-uiTestIssue") { player.showTestIssue() }
        // A queue with a played song, the playing one and songs ahead, for the queue's menu and reordering.
        if ProcessInfo.processInfo.arguments.contains("-uiTestQueue") {
            let names = ["LoveDrug", "Bad Romance", "Monster", "Telephone (feat. Beyoncé)", "Paparazzi", "LoveGame",
                         "Alejandro", "Poker Face", "Speechless", "So Happy I Could Die"]
            // `-uiTestQueueLong`: three times over, for scrolling.
            let listed = ProcessInfo.processInfo.arguments.contains("-uiTestQueueLong") ? names + names + names : names
            let songs = listed.enumerated().map { place, name in
                var song = Track.testTone
                song.id = Track.testToneID + String(place)
                song.title = name
                // The playing song stays a local one, so that nothing is asked for over the network.
                // All of them local for the film of switching songs, which plays one after another.
                if place != 1 && !ProcessInfo.processInfo.arguments.contains("-uiTestQueueLocal") {
                    song.videoId = "uiqueue" + String(place)
                }
                return song
            }
            player.play(songs, startAt: 1)
            player.pause()
        }
        // A song by two performers, so the choice between them can be photographed.
        if ProcessInfo.processInfo.arguments.contains("-uiTestDuet") {
            var duet = Track.testTone
            duet.videoId = "dQw4w9WgXcQ"
            duet.artist = "Adele, Billie Eilish"
            duet.artists = [NameRef(name: "Adele"), NameRef(name: "Billie Eilish")]
            player.play([duet], startAt: 0)
            player.pause()
        }
        if ProcessInfo.processInfo.arguments.contains("-uiTestSeed") { UITestSeed.fill(MusicLibrary.shared) }
        if ProcessInfo.processInfo.arguments.contains("-uiTestMixFacts") { MixFixture.seedMaps() }
        #endif
        #if PM_DIAGNOSTICS
        DiagWatch.shared.attach(player)
        #endif
        _library = StateObject(wrappedValue: library)
        _player = StateObject(wrappedValue: player)
    }

    var body: some Scene {
        WindowGroup {
            if hostingTests {
                Color.clear
            } else if ProcessInfo.processInfo.arguments.contains(where: { $0 == "-uiTestMixSheet" || $0 == "-uiTestMixEditor" }) {
                #if DEBUG
                UITestMix(player: player)
                    .environmentObject(library)
                    .environmentObject(profiles.library)
                    .environmentObject(downloads)
                    .environmentObject(link)
                #else
                appContent
                #endif
            } else if ProcessInfo.processInfo.arguments.contains("-uiTestAbout") {
                #if DEBUG
                UITestAbout()
                #else
                appContent
                #endif
            } else {
                appContent
            }
        }
    }

    private var hostingTests: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        #else
        return false
        #endif
    }

    private var appContent: some View {
        RootView(player: player)
            .diagOffer()
            .environmentObject(library)
            .environmentObject(player)
            .environmentObject(profiles.library)
            .environmentObject(downloads)
            .environmentObject(link)
            // T() reads the language directly, so rebuilding the tree on change re-translates every screen.
            .id(language + profiles.active)
        // Playlists kept offline fetch their new songs by themselves.
        .onReceive(MusicLibrary.shared.$version.receive(on: DispatchQueue.main)) { _ in
            downloads.syncOffline(MusicLibrary.shared)
        }
        .onReceive(NotificationCenter.default.publisher(for: PhoneResources.networkChanged).receive(on: DispatchQueue.main)) { _ in
            downloads.syncOffline(MusicLibrary.shared)
        }
        .onChange(of: scenePhase) { _, phase in
            if UIDevice.current.userInterfaceIdiom == .phone {
                PhoneResources.shared.update(background: phase == .background)
            }
            #if PM_DIAGNOSTICS
            if phase == .active {
                DiagSystem.shared.foreground()
                Diag.log("resume")
                // On the next turn: the application is not yet "active" while the phase changes.
                DispatchQueue.main.async { DiagHitch.shared.watch("resume") }
            }
            if phase == .background { DiagSystem.shared.background() }
            Diag.log("action", ["app": phase == .active ? "active" : phase == .background ? "background" : "inactive"])
            DiagSession.phaseChanged(active: phase == .active, background: phase == .background,
                                     playing: player.isPlaying)
            #endif
            if phase == .background { MixNightJob.schedule() }
            let jobs = phaseWork.jobs(for: phase)
            if jobs.contains(.refresh) {
                SnowSettings.applySeason()
                MusicLibrary.shared.retryStats()
                downloads.syncOffline(MusicLibrary.shared)
                StorageCleaner.autoCleanIfDue(player: player)
                // The computer may have come back while the app was away; syncing follows the connection.
                if link.enabled { link.connect() }
                // Starts the Live Activity if playback began while the app was in the background.
                player.publishState()
                player.warmUp()
            }
            if jobs.contains(.save) { saveEverything() }
        }
        // Closed from the app switcher while on screen: the scene goes only inactive, never to the background.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
            saveEverything()
        }
    }

    private func saveEverything() {
        player.saveState()
        player.waitForSavedState()
        player.flushListening()
        MusicLibrary.shared.flushStats()
        MusicLibrary.shared.flushPendingSave()
        ArtistPortraits.shared.flush()
        Equalizer.shared.flush()
        LibrarySnapshots.saveIfDue(MusicLibrary.shared)
    }
}
