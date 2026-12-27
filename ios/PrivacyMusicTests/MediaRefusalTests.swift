import XCTest
@testable import PrivacyMusic

final class MediaRefusalTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    func testOneRefusedSongConcernsOnlyItself() {
        var state = StreamResolver.MediaNo()
        XCTAssertFalse(StreamResolver.refusal(&state, videoId: "a", client: "VISIONOS", now: now))
        XCTAssertEqual(StreamResolver.avoid(state, videoId: "a", now: now), "VISIONOS")
        XCTAssertNil(StreamResolver.avoid(state, videoId: "b", now: now))
    }

    func testTheSameSongTwiceIsNotTwoSongs() {
        var state = StreamResolver.MediaNo()
        XCTAssertFalse(StreamResolver.refusal(&state, videoId: "a", client: "VISIONOS", now: now))
        XCTAssertFalse(StreamResolver.refusal(&state, videoId: "a", client: "VISIONOS", now: now + 5))
    }

    func testTwoSongsWithinTenMinutesConcernEverySong() {
        var state = StreamResolver.MediaNo()
        XCTAssertFalse(StreamResolver.refusal(&state, videoId: "a", client: "VISIONOS", now: now))
        XCTAssertTrue(StreamResolver.refusal(&state, videoId: "b", client: "VISIONOS", now: now + 9 * 60))
        XCTAssertEqual(StreamResolver.avoid(state, videoId: "c", now: now + 10 * 60), "VISIONOS")
        XCTAssertNil(StreamResolver.avoid(state, videoId: "c", now: now + 40 * 60))
    }

    func testAnotherNetworkForgets() async {
        let resolver = StreamResolver()
        let url = URL(string: "https://rr1.googlevideo.com/videoplayback?c=VISIONOS")!
        await resolver.mediaRefused("a", client: "VISIONOS")
        let before = await resolver.refuses(url, id: "a")
        XCTAssertTrue(before)
        await resolver.networkMoved()
        let after = await resolver.refuses(url, id: "a")
        XCTAssertFalse(after)
    }
}
