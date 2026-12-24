import XCTest
@testable import PrivacyMusic

final class BeatTrackerTests: XCTestCase {
    private func check(bpm: Double, swing: Double, file: StaticString = #filePath, line: UInt = #line) {
        let song = SynthSong(bpm: bpm, parts: [(.intro, 4), (.verse, 8), (.outro, 4)], swing: swing)
        let (samples, truth) = song.make()
        let found = BeatTracker.track(.of(mono: samples))
        XCTAssertEqual(found.bpm, bpm, accuracy: 0.5, "tempo at \(bpm), swing \(swing)", file: file, line: line)
        XCTAssertGreaterThanOrEqual(found.confidence, 0.7, "confidence at \(bpm)", file: file, line: line)
        // The first and last beats have nothing around them to lean on.
        let errors = truth.beats.dropFirst(2).dropLast(2).map { beat in
            found.beats.map { abs($0 - beat) }.min() ?? 1
        }.sorted()
        XCTAssertFalse(errors.isEmpty, file: file, line: line)
        XCTAssertLessThanOrEqual(errors[errors.count / 2], 0.010, "median error at \(bpm)", file: file, line: line)
    }

    func testBeatsOfStraightSongs() {
        for bpm in [80.0, 100, 120, 128, 140] { check(bpm: bpm, swing: 0) }
    }

    func testBeatsWithSwing() {
        for bpm in [80.0, 100, 120, 128, 140] { check(bpm: bpm, swing: 0.1) }
    }

    func testPadWithoutRhythmIsNotTrusted() {
        var song = SynthSong(parts: [(.intro, 16)])
        song.drums = false
        XCTAssertLessThan(BeatTracker.track(.of(mono: song.make().samples)).confidence, 0.5)
    }
}
