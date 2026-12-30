import XCTest
@testable import PrivacyMusic

final class AudioVersionTests: XCTestCase {
    private let atv = "MUSIC_VIDEO_TYPE_ATV", omv = "MUSIC_VIDEO_TYPE_OMV"

    func testASwappedRowTakesTheAudiosCover() {
        let clip = [Song(id: "v", title: "Last Christmas (Official Video)", thumbnail: "https://i.ytimg.com/vi/v/sddefault.jpg", videoType: omv)]
        let audio = [Song(id: "a", title: "Last Christmas", thumbnail: "https://lh3.googleusercontent.com/c=w120-h120", videoType: atv)]
        XCTAssertEqual(AudioVersion.replace(clip, with: audio).first?.thumbnail, "https://lh3.googleusercontent.com/c=w120-h120")
    }

    private func nav(_ type: String) -> JSONObj {
        ["watchEndpoint": ["videoId": "x", "watchEndpointMusicSupportedConfigs":
            ["watchEndpointMusicConfig": ["musicVideoType": type]]]]
    }

    private func panel(_ id: String, _ type: String) -> JSONObj {
        ["playlistPanelVideoRenderer": ["videoId": id, "title": ["runs": [["text": "Open Hearts"]]],
                                        "navigationEndpoint": nav(type)] as JSONObj]
    }

    private func wrapper(primary: JSONObj, counterpart: JSONObj) -> JSONObj {
        ["playlistPanelVideoWrapperRenderer": ["primaryRenderer": primary,
                                               "counterpart": [["counterpartRenderer": counterpart]]] as JSONObj]
    }

    func testAlbumRowWithoutATitleLinkTakesItsTypeFromThePlayButton() throws {
        let row: JSONObj = ["musicResponsiveListItemRenderer": [
            "playlistItemData": ["videoId": "x"],
            "flexColumns": [["musicResponsiveListItemFlexColumnRenderer": ["text": ["runs": [["text": "Open Hearts"]]]]]],
            "overlay": ["musicItemThumbnailOverlayRenderer": ["content": ["musicPlayButtonRenderer":
                ["playNavigationEndpoint": nav(omv)]]]]] as JSONObj]
        let song = try XCTUnwrap(YTParser.item(row)?.song)
        XCTAssertEqual(song.videoType, omv)
        XCTAssertFalse(song.isVideo, "an album row stays a song: downloads and picks leave videos out")
    }

    func testQueuePrefersTheAudioCounterpart() throws {
        let song = try XCTUnwrap(YTParser.item(wrapper(primary: panel("clip", omv), counterpart: panel("audio", atv)))?.song)
        XCTAssertEqual(song.id, "audio")
        XCTAssertFalse(song.isVideo)
        let kept = try XCTUnwrap(YTParser.item(wrapper(primary: panel("audio", atv), counterpart: panel("clip", omv)))?.song)
        XCTAssertEqual(kept.id, "audio")
    }

    func testAlbumRowsSwapOnlyClips() {
        let rows = [Song(id: "a", title: "One", videoType: atv), Song(id: "c", title: "Open Hearts", videoType: omv)]
        let queue = [Song(id: "a", title: "One", videoType: atv), Song(id: "d", title: "Open Hearts", videoType: atv)]
        XCTAssertEqual(AudioVersion.replace(rows, with: queue).map(\.id), ["a", "d"])
        XCTAssertEqual(AudioVersion.replace(rows, with: []).map(\.id), ["a", "c"])
    }

    func testAClipIsNotSwappedForAnotherTrackWithTheSameWordsOutsideBrackets() {
        let rows = [Song(id: "com", title: "Everything She Wants (George Michael Commentary)", videoType: atv),
                    Song(id: "edit", title: "Everything She Wants (Edit)", videoType: omv)]
        XCTAssertEqual(AudioVersion.replace(rows, with: rows).map(\.id), ["com", "edit"])
        // A clip's own annotations still go: the audio of "X (Official Video)" is "X".
        let clip = [Song(id: "v", title: "Last Christmas (Official Video)", videoType: omv)]
        let audio = [Song(id: "a", title: "Last Christmas", videoType: atv)]
        XCTAssertEqual(AudioVersion.replace(clip, with: audio).map(\.id), ["a"])
        // Guests named in only one of the two titles do not part them.
        for (video, sound) in [("Song (feat. X) (Official Video)", "Song"), ("Song (Official Video)", "Song (feat. X)")] {
            let row = [Song(id: "v", title: video, videoType: omv)]
            let other = [Song(id: "a", title: sound, videoType: atv)]
            XCTAssertEqual(AudioVersion.replace(row, with: other).map(\.id), ["a"], video)
        }
    }

    func testSongSavedWithoutATypeStillDecodes() throws {
        let old = #"{"id":"a","title":"t","artists":[],"isVideo":false}"#
        XCTAssertNil(try JSONDecoder().decode(Song.self, from: Data(old.utf8)).videoType)
    }

    func testLooseKeyIgnoresTheArtistInFrontAndVideoBrackets() {
        XCTAssertEqual(AudioVersion.looseKey("The Weeknd - Big Sleep (Official Music Video)", artists: ["The Weeknd"]),
                       AudioVersion.looseKey("Big Sleep", artists: ["The Weeknd"]))
    }

    private func audio(_ id: String, _ title: String = "Big Sleep", artist: String = "The Weeknd", seconds: Int = 225) -> Song {
        Song(id: id, title: title, artists: [NameRef(name: artist)], duration: seconds, videoType: atv)
    }

    func testAnotherArtistLengthOrVideoIsTurnedDown() {
        func reject(_ song: Song) -> AudioVersion.Reject? {
            AudioVersion.reject(song, title: "Big Sleep", artists: ["The Weeknd"], albumLength: 226)
        }
        XCTAssertEqual(reject(audio("a", artist: "Somebody")), .artist)
        XCTAssertEqual(reject(audio("a", seconds: 252)), .length)
        XCTAssertNil(reject(audio("a")))
        var clip = audio("a")
        clip.videoType = omv
        XCTAssertEqual(reject(clip), .notAudio)
        let best = AudioVersion.best(title: "Big Sleep", artists: ["The Weeknd"], albumLength: 226,
                                     in: [audio("x", "Other"), audio("y")])
        XCTAssertEqual(best.song?.id, "y")
        XCTAssertEqual(best.seen, 2)
    }

    @MainActor
    private func versions(album: [Song] = [], queue: [Song] = [], search: [Song] = [],
                          now: @escaping () -> Date = Date.init, file: URL? = nil) -> AudioVersions {
        let sources = AudioVersions.Sources(album: { _ in ([], album) }, queue: { _ in queue }, search: { _ in search })
        let url = file ?? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        return AudioVersions(file: url, sources: sources, now: now)
    }

    private func clipTrack(_ id: String) -> Track {
        Song(id: id, title: "Big Sleep", artists: [NameRef(name: "The Weeknd")],
             album: NameRef(name: "Album", id: "MPRE1"), duration: 226, videoType: omv).track
    }

    @MainActor
    func testSearchIsAskedWhenAlbumAndQueueHaveNoPairAndThePairIsSaved() async {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        let first = versions(search: [audio("sound")], file: file)
        let found = await first.find(for: clipTrack("clipSearch"))
        XCTAssertEqual(found?.source, "search")
        XCTAssertEqual(found?.id, "sound")
        first.flush()
        XCTAssertEqual(versions(file: file).known("clipSearch"), "sound")
    }

    @MainActor
    func testNoPairIsAskedAgainAfterHalfAnHour() async {
        var time = Date(timeIntervalSince1970: 1_000_000)
        let book = versions(now: { time })
        let track = clipTrack("clipNone")
        let first = await book.find(for: track)
        XCTAssertEqual(first?.source, "none")
        XCTAssertEqual(first?.remembered, false)
        XCTAssertFalse(book.maySwap(track))
        let second = await book.find(for: track)
        XCTAssertEqual(second?.remembered, true)
        time += 31 * 60
        XCTAssertTrue(book.maySwap(track))
        let third = await book.find(for: track)
        XCTAssertEqual(third?.remembered, false)
    }

    @MainActor
    func testARememberedPairSettlesTheSong() {
        let book = versions()
        let track = clipTrack("clipKnown")
        XCTAssertNil(book.prepared(track))
        book.remember(clip: "clipKnown", audio: "sound")
        XCTAssertEqual(book.prepared(track), "sound")
        XCTAssertNil(AudioVersions.preparedID(track: track, known: nil))
        XCTAssertEqual(AudioVersions.preparedID(track: track, known: "clipKnown"), "clipKnown")
    }

    func testOnlyAnUnmarkedOrOwnRecordingIsAClipStandIn() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        try Data([1, 2, 3]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(OfflineAudio.isClipStandIn(file: file, videoId: "clip"))
        OfflineAudio.mark(file, recording: "clip")
        XCTAssertTrue(OfflineAudio.isClipStandIn(file: file, videoId: "clip"))
        OfflineAudio.mark(file, recording: "sound")
        XCTAssertEqual(OfflineAudio.recording(of: file), "sound")
        XCTAssertFalse(OfflineAudio.isClipStandIn(file: file, videoId: "clip"))
    }

    func testAStatedLengthFarFromTheAlbumsIsAWrongRecording() {
        XCTAssertTrue(PlayerController.wrongRecording(stated: 252, listed: 226))
        XCTAssertFalse(PlayerController.wrongRecording(stated: 225, listed: 226))
        XCTAssertFalse(PlayerController.wrongRecording(stated: nil, listed: 226))
    }
}
