import XCTest
@testable import PrivacyMusic

final class TrackAnalyzerTests: XCTestCase {
    private func analyse(_ song: SynthSong, dropping seconds: Double = 0) throws -> (TrackMap, SynthSong.Truth) {
        let (samples, truth) = song.make()
        let cut = Array(samples.dropFirst(Int(seconds * SynthSong.rate)))
        return (try XCTUnwrap(TrackAnalyzer.map(.of(mono: cut))), truth)
    }

    /// Every bar of the map begins on a true downbeat.
    private func offDownbeats(_ map: TrackMap, _ truth: SynthSong.Truth, shift: Double = 0) -> [Double] {
        map.barTimes.filter { time in
            !truth.downbeats.contains { abs($0 - shift - time) < 0.05 } && time + shift < truth.end - 1
        }
    }

    func testDownbeats() throws {
        for (bpm, key) in [(100.0, 0), (120, 5), (128, 9)] {
            let (map, truth) = try analyse(SynthSong(bpm: bpm, key: key))
            XCTAssertEqual(offDownbeats(map, truth), [], "at \(bpm)")
            XCTAssertGreaterThanOrEqual(map.downbeatConfidence, 0.7, "at \(bpm)")
        }
    }

    func testSongShiftedByOneBeatKeepsItsDownbeats() throws {
        let song = SynthSong()
        let (map, truth) = try analyse(song, dropping: 0.5)
        XCTAssertEqual(offDownbeats(map, truth, shift: 0.5), [])
        XCTAssertEqual(map.downbeatConfidence, try analyse(song).0.downbeatConfidence, accuracy: 0.15)
    }

    func testConfidenceFormula() {
        XCTAssertEqual(DownbeatFinder.confidence([1, 1, 1, 1]), 0)
        XCTAssertEqual(DownbeatFinder.confidence([2, 1, 1, 1]), 1, accuracy: 0.001)
        XCTAssertLessThan(DownbeatFinder.confidence([1.02, 1, 1, 1]), 0.5)
    }

    func testPhrases() throws {
        var found = 0, wanted = 0
        for parts in [[(SynthSong.Part.intro, 4), (.verse, 8), (.chorus, 8), (.outro, 4)],
                      [(.intro, 8), (.chorus, 16), (.verse, 8), (.chorus, 8)],
                      [(.intro, 4), (.verse, 16), (.chorus, 8), (.outro, 8)]] {
            let (map, truth) = try analyse(SynthSong(parts: parts))
            let starts = Set(map.phraseStarts.map { map.bars[$0].start })
            for bar in truth.boundaries {
                wanted += 1
                if starts.contains(where: { abs($0 - truth.downbeats[bar]) < 0.05 }) { found += 1 }
            }
        }
        XCTAssertGreaterThanOrEqual(Double(found) / Double(wanted), 0.95, "\(found) of \(wanted)")
    }

    func testSections() throws {
        let parts: [(SynthSong.Part, Int)] = [(.intro, 4), (.verse, 8), (.chorus, 8), (.outro, 4)]
        let (map, _) = try analyse(SynthSong(parts: parts))
        let truth: [TrackMap.Section.Kind] = parts.flatMap { part, count -> [TrackMap.Section.Kind] in
            let kind: TrackMap.Section.Kind = part == .intro ? .intro : part == .chorus ? .chorus : part == .outro ? .outro : .body
            return Array(repeating: kind, count: count)
        }
        let labels = map.sections.flatMap { Array(repeating: $0.kind, count: $0.barCount) }
        let right = zip(labels, truth).filter { $0 == $1 }.count
        XCTAssertGreaterThanOrEqual(Double(right) / Double(truth.count), 0.9, "\(right) of \(truth.count): \(map.sections)")
    }

    func testKeyAtTheEndFollowsAModulation() throws {
        var song = SynthSong(parts: [(.verse, 32), (.chorus, 32)])
        song.lift = 1
        let (map, _) = try analyse(song)
        XCTAssertEqual(map.keyIn, song.key)
        XCTAssertEqual(map.keyOut, song.key + 1)
    }

    func testEndingsAndSilence() throws {
        var song = SynthSong()
        song.silenceAfter = 6
        let (map, truth) = try analyse(song)
        XCTAssertEqual(map.lastSound, truth.end, accuracy: 0.3)
        XCTAssertFalse(map.endsWithFade)
        song.silenceAfter = 0
        song.ending = .fade
        XCTAssertTrue(try analyse(song).0.endsWithFade)
    }

    func testLoudnessFollowsTheLevel() throws {
        let samples = SynthSong().make().samples
        let loud = try XCTUnwrap(TrackAnalyzer.map(.of(mono: samples))).loudness
        let quiet = try XCTUnwrap(TrackAnalyzer.map(.of(mono: samples.map { $0 / 2 }))).loudness
        XCTAssertEqual(loud - quiet, 6, accuracy: 0.3)
    }

    func testKeyAndWheel() throws {
        for key in [0, 6] { XCTAssertEqual(try analyse(SynthSong(key: key)).0.key, key) }
        XCTAssertTrue(Camelot.compatible(0, 7))       // C – G
        XCTAssertTrue(Camelot.compatible(0, 12 + 9))  // C – Am
        XCTAssertFalse(Camelot.compatible(0, 6))      // C – F#
    }
}
