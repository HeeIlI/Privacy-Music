import XCTest
@testable import PrivacyMusic

final class PhonePlayerPanelTests: XCTestCase {
    func testRelatedWaitsForVisibilityAndKeepsTheLoadedPage() {
        XCTAssertNil(PhoneQueueChoices.request(shown: false, refresh: 0, loaded: nil))
        XCTAssertEqual(PhoneQueueChoices.request(shown: true, refresh: 0, loaded: nil), 0)
        XCTAssertNil(PhoneQueueChoices.request(shown: true, refresh: 0, loaded: 0))
        XCTAssertNil(PhoneQueueChoices.request(shown: false, refresh: 1, loaded: 0))
        XCTAssertEqual(PhoneQueueChoices.request(shown: true, refresh: 1, loaded: 0), 1)
    }

    func testQueueFiltersHiddenQueuedAndVideoResultsAndPrioritizesNewTracks() {
        let songs = ["", "a", "a", "b", "ignored", "queued"].map { Song(id: $0, title: $0) }
        let choices = PhoneQueueChoices.select(songs + [Song(id: "video", title: "Video", isVideo: true)],
                                              excluding: ["queued", "ignored"], previous: ["a"])
        XCTAssertEqual(choices.map(\.id), ["b", "a"])
    }

    func testRepeatedLRCStampsWithOffsetAndMetadata() throws {
        let rows = ["[ar:Example]", "[00:20.50][00:07.30]Again", "[offset:+300]"]
        let lines = try XCTUnwrap(PhoneLyrics.stamped(rows))
        XCTAssertEqual(lines.map(\.text), ["Again", "Again"])
        XCTAssertEqual(try XCTUnwrap(lines.first?.start), 7, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(lines.last?.start), 20.2, accuracy: 0.001)
        XCTAssertNil(PhoneLyrics.stamped(["[00:05.50]Some", "Untimed"]))
    }

    func testEndCuesAndBackwardSeeks() {
        let text = PhoneLyrics(lines: [.init(text: "One", start: 3, end: 5),
                                       .init(text: "Two", start: 10)], source: "")
        XCTAssertEqual(text.active(at: 10, duration: 15), 1)
        XCTAssertNil(text.active(at: 5, duration: 15))
        XCTAssertEqual(text.active(at: 4, duration: 15), 0)
        // "One" is sung for about 1.2 s: the rest of the cue does not stretch the fill.
        XCTAssertEqual(text.fraction(0, at: 3.6, duration: 15), 0.5, accuracy: 0.001)
        XCTAssertNil(text.active(at: 0, duration: 15))
    }

    func testAlbumYearUsesStandaloneReleaseField() {
        XCTAssertEqual(PhoneTrackDetails.year(in: "Artist • Album • 1999"), "1999")
        XCTAssertNil(PhoneTrackDetails.year(in: "The 1975 • Album"))
    }

    func testImportedLyricsUseTheirOwnTimestampsAndRespectBreaks() throws {
        let text = "\u{feff}[00:03.05]A\r\n[00:08.00]\r\n[01:03.00]B"
        let lyrics = try PhonePlayerLRC.decode(Data(text.utf8))
        XCTAssertFalse(lyrics.estimated)
        XCTAssertNil(lyrics.active(at: 20, duration: 210))
        XCTAssertEqual(lyrics.active(at: 63, duration: 210), 1)
        XCTAssertThrowsError(try PhonePlayerLRC.decode(Data("No timestamps".utf8)))
        XCTAssertThrowsError(try PhonePlayerLRC.decode(Data(repeating: 0, count: 256 * 1024 + 1)))
    }

    func testLocalLyricsArePerSongAndProfile() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("test.lrc")
        try Data("[00:12.00]First".utf8).write(to: input)
        let local = PhonePlayerLRC(trackID: "../example", directory: folder)
        XCTAssertEqual(local.file.deletingLastPathComponent().lastPathComponent, "Lyrics")
        _ = try await local.store(from: input)
        try Data("Invalid".utf8).write(to: input)
        do { _ = try await local.store(from: input); XCTFail("Accepted malformed replacement") } catch {}
        let saved = try await local.load()
        XCTAssertEqual(saved?.lines.first?.text, "First")
        let otherSong = try await PhonePlayerLRC(trackID: "other", directory: folder).load()
        let otherProfile = try await PhonePlayerLRC(trackID: "../example", directory: folder.appendingPathComponent("B")).load()
        XCTAssertNil(otherSong)
        XCTAssertNil(otherProfile)
    }

    func testRelatedSkipsHiddenAndQueuedSongsWithIndependentIndexes() {
        let songs = ["a", "b", "c", "d", "a", "d"].map { Song(id: $0, title: $0) }
        let result = PhoneQueueChoices.select(songs, excluding: ["b"], previous: ["a"], hidden: ["c"])
        XCTAssertEqual(result.map(\.id), ["d", "a"])
    }

    @MainActor func testRelatedKeyIgnoresSameSeed() {
        XCTAssertEqual(PhoneRelatedStore.key(videoID: "a", seed: "a"), PhoneRelatedStore.key(videoID: "a", seed: nil))
        XCTAssertNotEqual(PhoneRelatedStore.key(videoID: "a", seed: "a"), PhoneRelatedStore.key(videoID: "a", seed: "b"))
    }

    func testValueWithinGivesUpLate() async {
        let slow = Task<Int, Never> {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            return 1
        }
        let started = ProcessInfo.processInfo.systemUptime
        let late = await PhoneRelatedStore.value(of: slow, within: 0.05)
        XCTAssertNil(late)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 2, "returns at the deadline, not with the task")
        slow.cancel()
        let quick = await PhoneRelatedStore.value(of: Task<Int, Never> { 2 }, within: 5)
        XCTAssertEqual(quick, 2)
    }
}
