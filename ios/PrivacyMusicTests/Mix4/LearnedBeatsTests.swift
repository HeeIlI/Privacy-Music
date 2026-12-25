import CoreML
import XCTest
@testable import PrivacyMusic

final class LearnedBeatsTests: XCTestCase {
    private struct Golden: Decodable { var beat_frames: [Int] }

    func testGoldenLogits() throws {
        let model = try XCTUnwrap(MixModels.beats())
        let spect = try Mix4Fixtures.floats("beatthis_spect_1500x128_f32")
        let golden = try Mix4Fixtures.floats("beatthis_logits_2x1500_f32")
        XCTAssertEqual(golden.count, 3000)
        // One piece only, as the golden data was made: the model itself, without the song's chunking.
        let shaped = MLShapedArray<Float>(scalars: spect, shape: [1, 1500, 128])
        let input = try MLDictionaryFeatureProvider(dictionary: [
            LearnedBeats.inputName: MLFeatureValue(multiArray: MLMultiArray(shaped))])
        let output = try model.prediction(from: input)
        let beat = MLShapedArray<Float>(converting: try XCTUnwrap(
            output.featureValue(for: LearnedBeats.beatName)?.multiArrayValue)).scalars
        let down = MLShapedArray<Float>(converting: try XCTUnwrap(
            output.featureValue(for: LearnedBeats.downbeatName)?.multiArrayValue)).scalars
        XCTAssertEqual(beat.count, 1500)
        XCTAssertEqual(down.count, 1500)
        guard beat.count == 1500, down.count == 1500, golden.count == 3000 else { return }
        var worst: Float = 0
        for i in 0..<1500 { worst = max(worst, abs(beat[i] - golden[i]), abs(down[i] - golden[1500 + i])) }
        XCTAssertLessThanOrEqual(worst, 0.25)
        let info = try JSONDecoder().decode(Golden.self, from: Data(contentsOf: Mix4Fixtures.url("golden", "json")))
        XCTAssertEqual(LearnedBeats.peaks(beat), info.beat_frames)
    }

    func testSyntheticSong() throws {
        let model = try XCTUnwrap(MixModels.beats())
        let spect = MelSpectrogram.compute(Mix4Fixtures.beatWave())
        let result = try LearnedBeats.analyse(spect: spect.values, frames: spect.frames, model: model)
        XCTAssertGreaterThanOrEqual(result.beats.count, 58)
        for beat in result.beats { XCTAssertEqual(beat, (beat / 0.5).rounded() * 0.5, accuracy: 0.015) }
        XCTAssertGreaterThanOrEqual(result.downbeats.count, 14)
        for down in result.downbeats { XCTAssertEqual(down, (down / 2).rounded() * 2, accuracy: 0.015) }
    }

    func testSynthSongTempo() throws {
        let model = try XCTUnwrap(MixModels.beats())
        for bpm in [120.0, 126] {
            // 60 s of bars, brought from the synthetic 11 025 Hz to the model's 22 050 Hz.
            let bars = Int((60 / (240 / bpm)).rounded())
            let (samples, _) = SynthSong(bpm: bpm, parts: [(.verse, bars)]).make()
            var doubled: [Float] = []
            doubled.reserveCapacity(samples.count * 2)
            for i in samples.indices {
                doubled.append(samples[i])
                doubled.append((samples[i] + samples[min(samples.count - 1, i + 1)]) / 2)
            }
            let spect = MelSpectrogram.compute(doubled)
            let result = try LearnedBeats.analyse(spect: spect.values, frames: spect.frames, model: model)
            XCTAssertGreaterThan(result.beats.count, 30)
            guard result.beats.count > 30 else { continue }
            let slope = BeatLine.slope(result.beats)
            XCTAssertEqual(60 / slope, bpm, accuracy: bpm * 0.003)
        }
    }
}
