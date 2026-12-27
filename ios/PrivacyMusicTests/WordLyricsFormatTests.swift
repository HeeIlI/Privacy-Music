import XCTest
@testable import PrivacyMusic

/// Word timing from Better Lyrics (TTML) and NetEase (yrc); the same cases as Android WordLyricsTest.kt.
@MainActor
final class WordLyricsFormatTests: XCTestCase {
    private let ttml = """
    <tt><head><metadata><ttm:agent xml:id="v1"/></metadata></head><body><div>
    <p begin="7.926" end="9.318"><span begin="7.926" end="8.342">First</span> <span begin="8.342" end="8.826">things</span> <span begin="9.0" end="9.318">first</span></p>
    <p begin="00:01:02.500" end="00:01:04.000"><span begin="1:02.500" end="1:03.000">Be</span><span begin="1:03.000" end="1:03.400">liev</span><span begin="1:03.400" end="1:04.000">er&apos;s</span><span ttm:role="x-bg" begin="1:03.5" end="1:04"><span begin="1:03.5" end="1:04">(ooh)</span></span></p>
    <p begin="70.0" end="72.0">Just a line</p></div></body></tt>
    """

    func testBetterLyricsTTML() {
        XCTAssertEqual(WordLyricsFormat.ttmlToLRC(ttml),
                       "[00:07.926]<00:07.926>First <00:08.342>things<00:08.826> <00:09.000>first<00:09.318>\n"
                       + "[01:02.500]<01:02.500>Be<01:03.000>liev<01:03.400>er's<01:04.000>\n[01:10.000]Just a line")
    }

    func testTTMLReachesTheLyricsWithWords() throws {
        let rows = WordLyricsFormat.ttmlToLRC(ttml).components(separatedBy: "\n")
        let lines = try XCTUnwrap(PhoneLyrics.stamped(rows))
        XCTAssertEqual(lines.map(\.text), ["First things first", "Believer's", "Just a line"])
        for line in lines.prefix(2) {
            XCTAssertEqual(try XCTUnwrap(line.words).map(\.text).joined(), line.text)
        }
        XCTAssertNil(lines[2].words)
    }

    func testNetEaseYrc() {
        let yrc = "{\"t\":0,\"c\":[{\"tx\":\"作词: \"}]}\n[7850,1560](7850,510,0)First (8360,450,0)things (8810,600,0)first"
        XCTAssertEqual(WordLyricsFormat.yrcToLRC(yrc),
                       "[00:07.850]<00:07.850>First <00:08.360>things <00:08.810>first<00:09.410>")
        XCTAssertFalse(WordLyricsFormat.rushed(yrc))
        XCTAssertTrue(WordLyricsFormat.rushed("[21469,1637](21469,500,0)З(21969,34,0)а(22003,34,0)к(22037,33,0)і(22070,34,0)н"))
    }

    func testEmptyRowsAndStamp() {
        XCTAssertNil(WordLyricsFormat.wordRow([]))
        XCTAssertNil(WordLyricsFormat.wordRow([.init(start: 0, end: 0, text: " ")]))
        XCTAssertEqual(WordLyricsFormat.stamp(62_500), "01:02.500")
        XCTAssertEqual(WordLyricsFormat.stamp(-5), "00:00.000")
    }

    func testEmptyTextHasNoWordControl() {
        let lyrics = PhoneLyrics(lines: [.init(text: "  ", start: 0, words: [])], source: "")
        XCTAssertFalse(lyrics.hasWords)
        XCTAssertFalse(lyrics.hasText)
        XCTAssertEqual(lyrics.textLines, ["  "])
    }

    func testMalformedWordAndSavedDurationCannotOverflow() throws {
        XCTAssertEqual(WordLyricsFormat.yrcToLRC("[1,100](\(Int.max),100,0)bad"), "")
        XCTAssertEqual(formatTime(Double(Int.max)), "0:00")
        XCTAssertEqual(formatTime(61.8), "1:01")
        let bad = try XCTUnwrap(PlaylistShare.song(["id": "bad", "duration": Int.max]))
        XCTAssertNil(bad.duration) // length-ok: verifies rejected import
        let old = Song(id: "invalid-duration", title: "A", duration: Int.max)
        let decoded = try JSONDecoder().decode(Song.self, from: JSONEncoder().encode(old))
        XCTAssertNil(LengthBook.shared.seconds(for: decoded))
    }
}
