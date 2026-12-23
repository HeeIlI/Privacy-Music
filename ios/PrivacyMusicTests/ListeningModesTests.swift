import XCTest
@testable import PrivacyMusic

/// F16-R: every new setting changes what the app does.
final class ListeningModesTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suite = "modes-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    func testQualityFollowsTheNetwork() {
        defaults.set("high", forKey: "phone.quality")
        XCTAssertEqual(StreamQuality.playback(expensive: false, defaults: defaults), "high", "the old choice carries over")
        XCTAssertEqual(StreamQuality.playback(expensive: true, defaults: defaults), "high")
        defaults.set("low", forKey: StreamQuality.cellKey)
        defaults.set("auto", forKey: StreamQuality.wifiKey)
        XCTAssertEqual(StreamQuality.playback(expensive: false, defaults: defaults), "auto")
        XCTAssertEqual(StreamQuality.playback(expensive: true, defaults: defaults), "low")
        XCTAssertEqual(StreamQuality.download(expensive: false, defaults: defaults), "high")
        defaults.set("low", forKey: StreamQuality.downloadKey)
        XCTAssertEqual(StreamQuality.download(expensive: false, defaults: defaults), "low")
    }

    func testDataSaverActsOnlyOnMobileData() {
        defaults.set("high", forKey: "phone.quality")
        defaults.set(true, forKey: StreamQuality.saverKey)
        XCTAssertFalse(StreamQuality.saving(expensive: false, defaults: defaults))
        XCTAssertEqual(StreamQuality.playback(expensive: false, defaults: defaults), "high")
        XCTAssertEqual(StreamQuality.playback(expensive: true, defaults: defaults), "low")
        XCTAssertEqual(StreamQuality.download(expensive: true, defaults: defaults), "low")
        XCTAssertEqual(StreamQuality.coverSide(544, saving: true), 300)
        XCTAssertEqual(StreamQuality.coverSide(120, saving: true), 120)
        XCTAssertEqual(StreamQuality.coverSide(544, saving: false), 544)
    }

    func testPrivateSessionEnds() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertFalse(PrivateSession.isOn(defaults, now: now))
        defaults.set(PrivateSession.until(choice: 3600, now: now), forKey: PrivateSession.key)
        XCTAssertTrue(PrivateSession.isOn(defaults, now: now.addingTimeInterval(3599)))
        XCTAssertFalse(PrivateSession.isOn(defaults, now: now.addingTimeInterval(3601)))
        defaults.set(PrivateSession.until(choice: -1, now: now), forKey: PrivateSession.key)
        XCTAssertTrue(PrivateSession.isOn(defaults, now: now.addingTimeInterval(1_000_000)))
        defaults.set(PrivateSession.until(choice: 0, now: now), forKey: PrivateSession.key)
        XCTAssertFalse(PrivateSession.isOn(defaults, now: now))
    }

    func testOnlyATimedSessionHasAnEnd() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(PrivateSession.remaining(1_000_060, now: now), 60)
        XCTAssertEqual(PrivateSession.remaining(999_000, now: now), 0)
        XCTAssertNil(PrivateSession.remaining(0, now: now))
        XCTAssertNil(PrivateSession.remaining(-1, now: now))
    }

    func testAlbumsFadeOnlyWhenGaplessIsOff() {
        func kind(_ gapless: Bool) -> TransitionKind {
            TransitionPlan.kind(sameAlbum: true, fadeSeconds: 4, length: 200, nextReady: true, externalRoute: false,
                                repeatOne: false, gapless: gapless)
        }
        XCTAssertEqual(kind(true), .stitch)
        XCTAssertEqual(kind(false), .crossfade(4))
    }

    func testHapticsSwitch() {
        XCTAssertTrue(Haptics.on(defaults))
        defaults.set(false, forKey: Haptics.key)
        XCTAssertFalse(Haptics.on(defaults))
    }

    func testLicencesNameEveryBundledLibrary() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "lib.min", withExtension: "js", subdirectory: "ejs"))
        let header = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "*/")[0]
        let bundled = header.components(separatedBy: "\n").compactMap { line -> String? in
            line.components(separatedBy: "Name: ").count == 2 ? line.components(separatedBy: "Name: ")[1]
                .trimmingCharacters(in: .whitespaces) : nil
        }
        XCTAssertEqual(bundled.count, 2)
        for library in bundled {
            XCTAssertTrue(OpenSourceLicense.all.contains { $0.id.hasPrefix(library) }, library)
        }
    }

    @MainActor func testDownloadingLikedSongsIsRemembered() {
        let downloads = Downloads.shared
        let before = downloads.offlinePlaylists.contains(Downloads.likedID)
        defer { downloads.setOffline(Downloads.likedID, before, music: MusicLibrary.shared) }
        downloads.setOffline(Downloads.likedID, true, music: MusicLibrary.shared)
        XCTAssertTrue(downloads.offlinePlaylists.contains(Downloads.likedID))
        downloads.setOffline(Downloads.likedID, false, music: MusicLibrary.shared)
        XCTAssertFalse(downloads.offlinePlaylists.contains(Downloads.likedID))
    }
}
