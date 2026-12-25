import CoreML
import XCTest
@testable import PrivacyMusic

/// The fixtures of PLAN-ios-mix4 (made by the reference PyTorch models).
enum Mix4Fixtures {
    /// The reference beat model in fp32, for the tests only: the app's fp16 copy returns zeros on CI's Intel
    /// simulator. The phone checks its own copy (`MixHealth`).
    static func beats() throws -> MLModel {
        let package = Bundle(for: MelSpectrogramTests.self).bundleURL
            .appendingPathComponent("Fixtures/mix4/fp32/BeatThisSmall.mlpackage")
        return try MLModel(contentsOf: MLModel.compileModel(at: package))
    }

    static func url(_ name: String, _ ext: String) throws -> URL {
        try XCTUnwrap(Bundle(for: MelSpectrogramTests.self).url(forResource: name, withExtension: ext,
                                                                  subdirectory: "Fixtures/mix4"),
                      "missing Fixtures/mix4/\(name).\(ext) in the test bundle")
    }

    static func floats(_ name: String) throws -> [Float] {
        let data = try Data(contentsOf: url(name, "bin"))
        return data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }

    /// `bt_wave()` of plans/mix4-sim/golden.py: 30 s at 22 050 Hz, 120 BPM clicks with an accent and a bass on one.
    static func beatWave() -> [Float] {
        let rate = 22050.0
        let count = Int(30 * rate)
        var x = (0..<count).map { 0.05 * sin(2 * Double.pi * 440 * Double($0) / rate) }
        for k in 0..<60 {
            let start = Int((Double(k) * 0.5 * rate).rounded(.toNearestOrEven))
            let amplitude = k % 4 == 0 ? 0.8 : 0.4
            for i in 0..<Int(0.06 * rate) where start + i < count {
                let u = Double(i) / rate
                x[start + i] += amplitude * exp(-u * 60) * sin(2 * Double.pi * 1000 * u)
            }
            guard k % 4 == 0 else { continue }
            for i in 0..<Int(0.25 * rate) where start + i < count {
                let u = Double(i) / rate
                x[start + i] += 0.5 * exp(-u * 12) * sin(2 * Double.pi * 55 * u)
            }
        }
        return x.map { Float($0) }
    }
}

final class MelSpectrogramTests: XCTestCase {
    func testMatchesTorchaudio() throws {
        let spect = MelSpectrogram.compute(Mix4Fixtures.beatWave())
        XCTAssertEqual(spect.frames, 1501)
        let golden = try Mix4Fixtures.floats("beatthis_spect_1500x128_f32")
        XCTAssertEqual(golden.count, 1500 * 128)
        guard spect.values.count >= golden.count, !golden.isEmpty else { return XCTFail("short spectrogram") }
        var worst: Float = 0, sum: Float = 0
        for i in golden.indices {
            let difference = abs(spect.values[i] - golden[i])
            worst = max(worst, difference)
            sum += difference
        }
        XCTAssertLessThanOrEqual(worst, 0.02)
        XCTAssertLessThanOrEqual(sum / Float(golden.count), 0.002)
    }
}
