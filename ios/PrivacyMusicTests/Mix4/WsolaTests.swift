import XCTest
@testable import PrivacyMusic

final class WsolaTests: XCTestCase {
    func testPitchedMovesASineUpASemitone() {
        let rate = 44100.0, n = 44100
        let sine = (0..<n).flatMap { i -> [Float] in
            let v = Float(sin(2 * .pi * 440 * Double(i) / rate))
            return [v, v]
        }
        let out = Wsola.pitched(sine, channels: 2, outputFrames: n / 2, semitones: 1) { $0 }
        XCTAssertEqual(out.count, n)   // n/2 frames × 2 channels
        let left = stride(from: 0, to: out.count, by: 2).map { out[$0] }
        let mid = left[4410..<(left.count - 4410)]
        let ups = zip(mid, mid.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
        XCTAssertEqual(Double(ups) / (Double(mid.count) / rate), 466.2, accuracy: 4)
    }

    func testTheSameClockGivesTheSameSound() {
        let (samples, _) = SynthSong(bpm: 120, parts: [(.verse, 8)]).make()
        // Ten seconds of synthetic music, both channels alike, read as 44 100 Hz.
        var stereo: [Float] = []
        for i in 0..<Int(10 * AudioFeatures.rate) {
            stereo.append(samples[i])
            stereo.append(samples[i])
        }
        let frames = stereo.count / 2
        let out = Wsola.stretch(stereo, channels: 2, outputFrames: frames, map: { $0 })
        var error = 0.0, signal = 0.0
        for i in 4096..<(stereo.count - 4096) {
            error += Double(out[i] - stereo[i]) * Double(out[i] - stereo[i])
            signal += Double(stereo[i]) * Double(stereo[i])
        }
        XCTAssertGreaterThanOrEqual(10 * log10(signal / max(error, 1e-20)), 40)
    }

    func testClicksFollowTheMap() {
        let rate = 44100.0
        var input = [Float](repeating: 0, count: Int(12 * rate) * 2)
        for k in 1..<23 {
            let start = Int(Double(k) * 0.5 * rate)
            for i in 0..<Int(0.01 * rate) {
                let value = Float(0.8 * exp(-Double(i) / rate * 400) * sin(2 * Double.pi * 2000 * Double(i) / rate))
                input[(start + i) * 2] = value
                input[(start + i) * 2 + 1] = value
            }
        }
        let out = Wsola.stretch(input, channels: 2, outputFrames: Int(10 * rate), map: { $0 * 1.04 })
        var clicks: [Double] = []
        var i = 0
        while i < out.count / 2 {
            if abs(out[i * 2]) > 0.2 {
                clicks.append(Double(i) / rate)
                i += Int(0.2 * rate)
            } else {
                i += 1
            }
        }
        XCTAssertGreaterThan(clicks.count, 15)
        for (a, b) in zip(clicks, clicks.dropFirst()) { XCTAssertEqual(b - a, 0.5 / 1.04, accuracy: 0.003) }
    }
}
