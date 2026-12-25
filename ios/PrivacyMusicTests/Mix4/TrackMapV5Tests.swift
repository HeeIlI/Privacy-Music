import XCTest
@testable import PrivacyMusic

final class TrackMapV5Tests: XCTestCase {
    /// 60 s at 120 BPM: a beat every half second, a downbeat every two.
    private func learned() -> LearnedBeatsResult {
        let beats = (0..<118).map { Double($0) * 0.5 }
        return LearnedBeatsResult(beats: beats, downbeats: stride(from: 0, to: 118, by: 4).map { beats[$0] })
    }

    private func features() -> AudioFeatures {
        AudioFeatures.of(mono: SynthSong(bpm: 120, parts: [(.verse, 30)]).make().samples)
    }

    func testModelBeatsMakeTheMap() throws {
        let map = try XCTUnwrap(TrackAnalyzer.map(features(), learned: learned()))
        XCTAssertEqual(map.source, "model")
        XCTAssertEqual(map.bpm, 120, accuracy: 0.1)
        XCTAssertEqual(map.tempoIn, 120, accuracy: 0.1)
        XCTAssertEqual(map.tempoOut, 120, accuracy: 0.1)
        XCTAssertEqual(map.downbeatConfidence, 1)
        XCTAssertEqual(map.beatConfidence, 1)
        let downs = learned().downbeats.filter { $0 <= map.lastSound }
        XCTAssertEqual(map.bars.count, downs.count)
    }

    func testWithoutTheModelTheOldAnalysisStands() throws {
        let heard = features()
        let old = try XCTUnwrap(TrackAnalyzer.map(heard))
        XCTAssertEqual(old.source, "dsp")
        let few = LearnedBeatsResult(beats: [1, 2, 3], downbeats: [1])
        XCTAssertEqual(try XCTUnwrap(TrackAnalyzer.map(heard, learned: few)), old)
    }

    func testVoiceLevelsOfTheBars() throws {
        let map = try XCTUnwrap(TrackAnalyzer.map(features(), learned: learned()))
        // A "voice" only in bars 8…16 (16 s to 32 s) and in the last four bars.
        let lastBars = map.bars[map.bars.count - 4].start
        var voice = [Float](repeating: 0, count: Int(62 * 44100) * 2)
        for frame in 0..<voice.count / 2 {
            let time = Double(frame) / 44100
            guard (time >= 16 && time < 32) || time >= lastBars else { continue }
            let value = Float(0.2 * sin(2 * Double.pi * 440 * time))
            voice[frame * 2] = value
            voice[frame * 2 + 1] = value
        }
        let stems = Stems(voice: voice, music: voice, start: 0)
        let voiced = TrackAnalyzer.voiced(map, head: stems, tail: stems)
        XCTAssertTrue(voiced.vocalsKnown)
        XCTAssertEqual(voiced.voiceHead.count, voiced.bars.filter { $0.start < map.firstSound + 120 }.count)
        XCTAssertEqual(voiced.chromaHead.count, voiced.voiceHead.count)
        XCTAssertEqual(voiced.chromaTail.count, voiced.voiceTail.count)
        XCTAssertEqual(voiced.musicLowTail.count, voiced.voiceTail.count)
        XCTAssertEqual(voiced.levelHead.count, voiced.voiceHead.count)
        for i in 8..<16 { XCTAssertGreaterThan(voiced.voiceHead[i], -12) }
        for i in 0..<8 { XCTAssertLessThan(voiced.voiceHead[i], -20) }
        XCTAssertEqual(voiced.bars[8].vocal, 1)
        XCTAssertEqual(voiced.bars[0].vocal, 0)
        XCTAssertGreaterThan(try XCTUnwrap(voiced.voiceTail.last), -12)
    }
}
