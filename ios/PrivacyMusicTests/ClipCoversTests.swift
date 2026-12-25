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
}
