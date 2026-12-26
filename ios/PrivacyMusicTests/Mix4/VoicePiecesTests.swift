import XCTest
@testable import PrivacyMusic

/// PLAN-ios-073-night-opt N5: a window split in pieces says what the whole window says.
final class VoicePiecesTests: XCTestCase {
    private let rate = 44100.0

    private var map: TrackMap {
        let bars = (0..<10).map { TrackMap.Bar(start: Double($0) * 2, energy: -12, bass: -18, vocal: -1) }
        return TrackMap(duration: 20, firstSound: 0, lastSound: 19.9, beats: (0..<40).map { Double($0) * 0.5 },
                        downbeatPhase: 0, bpm: 120, beatConfidence: 0.9, downbeatConfidence: 0.8, phraseStarts: [0],
                        sections: [.init(firstBar: 0, barCount: 10, kind: .body)], bars: bars, loudness: -11,
                        key: nil, vocalsKnown: false, endsWithFade: false)
    }

    /// Voice and music whose loudness changes from second to second.
    private var stems: Stems {
        let frames = Int(20 * rate)
        var voice = [Float](repeating: 0, count: frames * 2), music = voice
        for i in 0..<frames {
            let second = i / Int(rate)
            let sung = Float(sin(Double(i) * 2 * Double.pi * 440 / rate)) * (second % 3 == 0 ? 0.001 : 0.2)
            let played = Float(sin(Double(i) * 2 * Double.pi * 220 / rate)) * (0.1 + 0.02 * Float(second % 5))
            voice[i * 2] = sung
            voice[i * 2 + 1] = sung
            music[i * 2] = played
            music[i * 2 + 1] = played
        }
        return Stems(voice: voice, music: music, start: 0)
    }

    func testPiecesCutOnBarLinesAndCoverTheWindow() {
        var long = map
        long.bars = (0..<60).map { TrackMap.Bar(start: Double($0) * 1.9 + 0.3, energy: -12, bass: -18, vocal: -1) }
        let pieces = TrackAnalyzer.voicePieces(long, (from: 0.3, length: 100))
        XCTAssertEqual(pieces.first?.from, 0.3)
        XCTAssertEqual(pieces.last?.to ?? 0, 100.3, accuracy: 0.001)
        for (piece, next) in zip(pieces, pieces.dropFirst()) {
            XCTAssertEqual(piece.to, next.from)
            XCTAssertTrue(long.barTimes.contains(piece.to))
        }
        for piece in pieces { XCTAssertLessThanOrEqual(piece.to - piece.from, TrackAnalyzer.pieceSeconds + 0.001) }
    }

    func testTwoHalvesSayWhatTheWholeSays() {
        let whole = TrackAnalyzer.part(map, stems, head: true, tail: true)
        let halves = [stems.trimmed(from: 0, to: 10), stems.trimmed(from: 10, to: 20)]
        let merged = TrackAnalyzer.merge(halves.map { TrackAnalyzer.part(map, $0, head: true, tail: true) })
        XCTAssertEqual(merged.start, whole.start)
        XCTAssertEqual(merged.samples, whole.samples)
        XCTAssertEqual(merged.energy, whole.energy, accuracy: whole.energy * 1e-9)
        XCTAssertEqual(merged.head, whole.head)
        XCTAssertEqual(merged.tail, whole.tail)
        // The pitch classes are summed out of a dictionary, in no fixed order: the last bit may differ.
        for (pieces, one) in [(merged.chromaHead, whole.chromaHead), (merged.chromaTail, whole.chromaTail)] {
            XCTAssertEqual(pieces.map(\.count), one.map(\.count))
            for (a, b) in zip(pieces.flatMap { $0 }, one.flatMap { $0 }) {
                XCTAssertEqual(a, b, accuracy: max(1e-4, abs(b) * 1e-5))
            }
        }
        XCTAssertEqual(merged.musicLowTail, whole.musicLowTail)
        let levels = halves.map(StemMeasures.halfLevels)
        XCTAssertEqual(StemMeasures.bleed(voice: levels.flatMap(\.voice), music: levels.flatMap(\.music)),
                       StemMeasures.bleed(stems))
    }
}
