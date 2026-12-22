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

    func testTextOfAnotherRecordingIsNoticed() {
        let long = PhoneLyrics(lines: [.init(text: "a", start: 5), .init(text: "b", start: 220)], source: "LRC")
        XCTAssertTrue(long.mismatch(duration: 175))
        XCTAssertFalse(long.mismatch(duration: 225))
    }
}
