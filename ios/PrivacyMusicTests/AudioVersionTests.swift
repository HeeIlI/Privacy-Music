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
}
