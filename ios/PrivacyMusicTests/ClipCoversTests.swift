import XCTest
@testable import PrivacyMusic

@MainActor
final class ClipCoversTests: XCTestCase {
    private let frame = "https://i.ytimg.com/vi/E8gmARGvPlI/sddefault.jpg?sqp=abc"

    private func clip(_ title: String = "Last Christmas", thumbnail: String? = nil) -> Track {
        Song(id: "E8gmARGvPlI", title: title, artists: [NameRef(name: "Wham!", id: nil)],
             thumbnail: thumbnail ?? frame, videoType: "MUSIC_VIDEO_TYPE_OMV").track
    }

    func testTheLargeCoverTriesSharpFramesBeforeThePlainSmallOne() {
        let list = PlayerCoverPage.candidates(clip(), release: nil)
        XCTAssertEqual(list.first, "https://i.ytimg.com/vi/E8gmARGvPlI/hq720.jpg")
        XCTAssertEqual(list.last, frame)
        XCTAssertEqual(PlayerCoverPage.candidates(clip(), release: "https://lh3.googleusercontent.com/x=w544-h544-l90-rj").first,
                       "https://lh3.googleusercontent.com/x=w544-h544-l90-rj")
        let square = "https://lh3.googleusercontent.com/y=w544-h544-l90-rj"
        XCTAssertEqual(PlayerCoverPage.candidates(clip(thumbnail: square), release: nil), [square])
    }

    private func audio(_ title: String = "Last Christmas", artist: String = "Wham!", id: String = "aud") -> Song {
        Song(id: id, title: title, artists: [NameRef(name: artist, id: nil)],
             thumbnail: "https://lh3.googleusercontent.com/cover=w120-h120-l90-rj", videoType: "MUSIC_VIDEO_TYPE_ATV")
    }
    private func store() -> UserDefaults {
        let d = UserDefaults(suiteName: "ClipCoversTests")!; d.removePersistentDomain(forName: "ClipCoversTests"); return d
    }

    func testThePairedAudioGivesItsSquareCover() {
        XCTAssertEqual(ClipCovers.match(clip(), in: [audio()]), "https://lh3.googleusercontent.com/cover=w544-h544-l90-rj")
        XCTAssertNotNil(ClipCovers.match(clip("Last Christmas (Official 4K Video)"), in: [audio("Last Christmas - Remastered 2006")]))
    }

    func testNoCoverFromTheClipItselfAnotherSongOrAnotherArtist() {
        let itself = Song(id: "E8gmARGvPlI", title: "Last Christmas", artists: [NameRef(name: "Wham!", id: nil)],
                          thumbnail: frame, videoType: "MUSIC_VIDEO_TYPE_OMV")
        XCTAssertNil(ClipCovers.match(clip(), in: [itself]))
        XCTAssertNil(ClipCovers.match(clip(), in: [audio("Everything She Wants (George Michael Commentary)")]))
        XCTAssertNil(ClipCovers.match(clip(), in: [audio(artist: "Taylor Swift")]))
        XCTAssertNil(ClipCovers.match(clip(), in: []))
    }

    func testAskedOnceThenRemembered() async {
        var asked = 0
        let covers = ClipCovers(defaults: store()) { _ in asked += 1; return [self.audio()] }
        let first = await covers.cover(for: clip())
        let second = await covers.cover(for: clip())
        XCTAssertNotNil(first); XCTAssertEqual(first, second); XCTAssertEqual(asked, 1)
        XCTAssertEqual(covers.known(clip()), first)
    }

    func testNoneIsRememberedButAFailedRequestIsAskedAgain() async {
        var asked = 0
        let none = ClipCovers(defaults: store()) { _ in asked += 1; return [] }
        _ = await none.cover(for: clip()); _ = await none.cover(for: clip())
        XCTAssertEqual(asked, 1)
        asked = 0
        let failing = ClipCovers(defaults: store()) { _ in asked += 1; return nil }
        _ = await failing.cover(for: clip()); _ = await failing.cover(for: clip())
        XCTAssertEqual(asked, 2)
    }

    func testSongsThatAreNotClipsAndPagesThatDoNotAskAreNotLookedUp() async {
        var asked = 0
        let covers = ClipCovers(defaults: store()) { _ in asked += 1; return [self.audio()] }
        _ = await covers.cover(for: clip(thumbnail: "https://lh3.googleusercontent.com/y=w544-h544-l90-rj"))
        _ = await covers.cover(for: clip(), asks: false)
        XCTAssertEqual(asked, 0)
    }
}
