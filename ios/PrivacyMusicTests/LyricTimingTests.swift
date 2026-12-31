import XCTest
@testable import PrivacyMusic

final class LyricTimingTests: XCTestCase {
    func testClockInterpolatesBetweenTicksAndNeverStepsBack() {
        var clock = LyricTime()
        clock.anchor(position: 10, host: 100, rate: 1)
        XCTAssertEqual(clock.time(at: 100.25), 10.25, accuracy: 0.005)
        // A reading 40 ms behind the prediction is jitter.
        clock.anchor(position: 10.21, host: 100.25, rate: 1)
        XCTAssertGreaterThanOrEqual(clock.time(at: 100.25), 10.25 - 0.001)
        clock.anchor(position: 60, host: 101, rate: 1)
        XCTAssertEqual(clock.time(at: 101), 60, accuracy: 0.001)
        clock.anchor(position: 61, host: 102, rate: 0)
        XCTAssertEqual(clock.time(at: 110), 61, accuracy: 0.001)
    }

    func testOpeningInTheMiddleJumps() {
        XCTAssertEqual(LyricsScrollPlan.decide(from: 1, to: 2), .animate)
        XCTAssertEqual(LyricsScrollPlan.decide(from: 1, to: 30), .jump)
        XCTAssertEqual(LyricsScrollPlan.decide(from: nil, to: 30), .jump)
    }

    func testSyllables() {
        XCTAssertEqual(SungText.syllables("пісня"), 2)
        XCTAssertEqual(SungText.syllables("Україна"), 4)
        XCTAssertEqual(SungText.syllables("tomorrow"), 3)
        XCTAssertTrue((1...2).contains(SungText.syllables("fire")))
    }

    func testInstrumentalDoesNotStretchTheFill() {
        XCTAssertEqual(SungText.sungEnd("la la", start: 10, limit: 40), 11.2, accuracy: 0.001)
        XCTAssertEqual(SungText.fraction("la la", timed: nil, start: 10, end: 11.2, at: 20), 1)
        XCTAssertEqual(SungText.fraction("la la", timed: nil, start: 10, end: 11.2, at: 10), 0)
    }

    func testEnhancedTagsGiveWordTimesAndLeaveCleanText() throws {
        let lines = try XCTUnwrap(PhoneLyrics.stamped(["[00:10.00]<00:10.00>Hello <00:11.50>world"]))
        XCTAssertEqual(lines[0].text, "Hello world")
        XCTAssertEqual(lines[0].words?.map(\.start), [10, 11.5])
        let fill = SungText.fraction(lines[0].text, timed: lines[0].words, start: 10, end: 13, at: 11.5)
        XCTAssertEqual(fill, 6.0 / 11, accuracy: 0.001)
    }

    func testTimedFillCountsSpaces() {
        XCTAssertEqual(SungText.spans("go on", words: ["go", "on", ""]), [3, 2, 0])
        XCTAssertEqual(SungText.spans("Hello world", words: ["Hello ", "world"]), [6, 5])
        XCTAssertEqual(SungText.spans("abc", words: ["x", "yz"]), [1, 2])
        let words = [PhoneLyrics.Word(text: "go", start: 1), PhoneLyrics.Word(text: "on", start: 2)]
        XCTAssertEqual(SungText.fraction("go on", timed: words, start: 1, end: 3, at: 2), 3.0 / 5, accuracy: 0.001)
    }

    func testLineWithoutWordsLightsWhole() {
        let worded = PhoneLyrics.Line(text: "one", start: 1, words: [PhoneLyrics.Word(text: "one", start: 1)])
        let song = PhoneLyrics(lines: [worded, .init(text: "two three", start: 10)], source: "LRC")
        XCTAssertEqual(song.fraction(1, at: 9.9, duration: 30), 0)
        XCTAssertEqual(song.fraction(1, at: 10.1, duration: 30), 1)
        let plain = PhoneLyrics(lines: [.init(text: "two three", start: 10)], source: "LRC")
        XCTAssertLessThan(plain.fraction(0, at: 10.1, duration: 30), 1)
    }

    func testGlyphEdge() {
        let widths: [[CGFloat]] = [[10, 10], [20, 20]]
        let starts: [[CGFloat]] = [[0, 10], [0, 20]]
        XCTAssertEqual(LyricFillMath.edge(lit: 0, glyphWidths: widths, glyphMinX: starts), [0, nil])
        XCTAssertEqual(LyricFillMath.edge(lit: 1.5, glyphWidths: widths, glyphMinX: starts), [15, nil])
        XCTAssertEqual(LyricFillMath.edge(lit: 3.5, glyphWidths: widths, glyphMinX: starts),
                       [.greatestFiniteMagnitude, 30])
        XCTAssertEqual(LyricFillMath.edge(lit: 4, glyphWidths: widths, glyphMinX: starts),
                       [.greatestFiniteMagnitude, .greatestFiniteMagnitude])
    }

    func testTextOfAnotherRecordingIsNoticed() {
        let long = PhoneLyrics(lines: [.init(text: "a", start: 5), .init(text: "b", start: 220)], source: "LRC")
        XCTAssertTrue(long.mismatch(duration: 175))
        XCTAssertFalse(long.mismatch(duration: 225))
    }
}
