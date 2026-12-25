import CoreML
import XCTest
@testable import PrivacyMusic

final class VocalSplitterTests: XCTestCase {
    private struct Golden: Decodable {
        var umx_X_sum_per_frame_ch0: [Double]
        var umx_V_sum_per_frame: [[Double]]
        var umx_mask_mean: Double
    }

    /// `umx_wave()` of plans/mix4-sim/golden.py: a vibrato sawtooth "voice" in both channels, clicks in the right.
    private func wave() -> [Float] {
        let rate = 44100.0, count = 262_144
        var pcm = [Float](repeating: 0, count: count * 2)
        var sum = 0.0
        for n in 0..<count {
            let t = Double(n) / rate
            sum += 220 * (1 + 0.01 * sin(2 * Double.pi * 5 * t))
            let phase = 2 * Double.pi * sum / rate
            var saw = 0.0
            for k in 1..<12 { saw += sin(Double(k) * phase) / Double(k) }
            let swell = sin(2 * Double.pi * 0.5 * t)
            let voice = 0.2 * saw * (0.5 + 0.5 * swell * swell)
            pcm[n * 2] = Float(voice)
            pcm[n * 2 + 1] = Float(voice)
        }
        for k in 0..<Int(Double(count) / rate / 0.5) {
            let start = Int(Double(k) * 0.5 * rate)
            for i in 0..<Int(0.03 * rate) where start + i < count {
                let u = Double(i) / rate
                pcm[(start + i) * 2 + 1] += Float(0.6 * exp(-u * 120) * sin(2 * Double.pi * 3000 * u))
            }
        }
        return pcm
    }

    func testSumIsTheMix() throws {
        let model = try XCTUnwrap(MixModels.vocals())
        var random: UInt32 = 7
        let pcm = (0..<Int(2 * 44100) * 2).map { i -> Float in
            random = random &* 1664525 &+ 1013904223
            return 0.1 * (Float(random >> 8) / Float(1 << 24) * 2 - 1) + 0.3 * Float(sin(Double(i / 2) * 0.05))
        }
        let parts = try VocalSplitter.split(pcm, model: model)
        XCTAssertEqual(parts.voice.count, pcm.count)
        XCTAssertEqual(parts.music.count, pcm.count)
        var error = 0.0, signal = 0.0
        for i in pcm.indices {
            let difference = Double(parts.voice[i] + parts.music[i] - pcm[i])
            error += difference * difference
            signal += Double(pcm[i]) * Double(pcm[i])
        }
        XCTAssertLessThanOrEqual(10 * log10(max(error, 1e-20) / signal), -60)
    }

    func testGolden() throws {
        let model = try XCTUnwrap(MixModels.vocals())
        let golden = try JSONDecoder().decode(Golden.self, from: Data(contentsOf: Mix4Fixtures.url("golden", "json")))
        let pcm = wave()
        let transform = try VocalSplitter.Transform()
        let spectra = transform.spectra([transform.pad(pcm, channel: 0), transform.pad(pcm, channel: 1)], from: 0, count: 256)
        let estimate = try VocalSplitter.estimate(spectra.magnitudes, model: model)
        let bins = VocalSplitter.bins
        XCTAssertEqual(estimate.count, spectra.magnitudes.count)
        guard estimate.count == spectra.magnitudes.count else { return }
        var mask = 0.0
        for t in 0..<256 {
            var mixture = 0.0, voice = [0.0, 0.0]
            for channel in 0..<2 {
                for bin in 0..<bins {
                    let at = (channel * bins + bin) * 256 + t
                    if channel == 0 { mixture += Double(spectra.magnitudes[at]) }
                    voice[channel] += Double(estimate[at])
                    mask += Double(min(1, max(0, estimate[at] / (spectra.magnitudes[at] + 1e-8))))
                }
            }
            XCTAssertEqual(mixture, golden.umx_X_sum_per_frame_ch0[t], accuracy: golden.umx_X_sum_per_frame_ch0[t] * 0.01)
            for channel in 0..<2 {
                XCTAssertEqual(voice[channel], golden.umx_V_sum_per_frame[channel][t],
                               accuracy: golden.umx_V_sum_per_frame[channel][t] * 0.05)
            }
        }
        XCTAssertEqual(mask / Double(estimate.count), golden.umx_mask_mean, accuracy: 0.02)
    }

    func testBarLevels() {
        // One second silent, one second at a constant 0.1 (−20 dB).
        let pcm = [Float](repeating: 0, count: 88200) + [Float](repeating: 0.1, count: 88200)
        let levels = VocalSplitter.barLevels(pcm, start: 10, bars: [10, 11, 12], reference: -20)
        XCTAssertEqual(levels.count, 2)
        XCTAssertLessThan(levels[0], -60)
        XCTAssertEqual(levels[1], 0, accuracy: 0.01)
    }
}
