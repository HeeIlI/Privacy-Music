import CoreML
import XCTest
@testable import PrivacyMusic

/// TEMPORARY (branch claude/ios-mix4-debug, never merged): why the models' outputs differ from the golden data.
final class Mix4DiagnosticsTests: XCTestCase {
    private struct Golden: Decodable { var umx_V_sum_per_frame: [[Double]] }

    private let units: [(String, MLComputeUnits)] = [("cpuOnly", .cpuOnly), ("all", .all), ("cpuAndNE", .cpuAndNeuralEngine)]

    private func models(_ name: String) throws -> [(String, URL)] {
        var found = [("fp16", try XCTUnwrap(Bundle.main.url(forResource: name, withExtension: "mlmodelc")))]
        let package = Bundle(for: Self.self).bundleURL.appendingPathComponent("Fixtures/mix4/fp32/\(name).mlpackage")
        if FileManager.default.fileExists(atPath: package.path) {
            found.append(("fp32", try MLModel.compileModel(at: package)))
        } else {
            print("MIXDIAG no fp32 \(name) at \(package.path)")
        }
        return found
    }

    private func describe(_ model: MLModel, _ name: String) {
        for (key, value) in model.modelDescription.inputDescriptionsByName {
            print("MIXDIAG \(name) input \(key): \(value)")
        }
        for (key, value) in model.modelDescription.outputDescriptionsByName {
            print("MIXDIAG \(name) output \(key): \(value)")
        }
    }

    private func layout(_ array: MLMultiArray) -> String {
        "type=\(array.dataType.rawValue) shape=\(array.shape) strides=\(array.strides) count=\(array.count)"
    }

    /// The values read one by one through their indices, which cannot mistake a padded layout.
    private func indexed(_ array: MLMultiArray) -> [Float] {
        let shape = array.shape.map(\.intValue)
        var index = [NSNumber](repeating: 0, count: shape.count)
        return (0..<array.count).map { flat in
            var rest = flat
            for axis in stride(from: shape.count - 1, through: 0, by: -1) {
                index[axis] = NSNumber(value: rest % shape[axis])
                rest /= shape[axis]
            }
            return array[index].floatValue
        }
    }

    private func summary(_ values: [Float]) -> String {
        let finite = values.filter(\.isFinite)
        return String(format: "nonFinite=%d min=%.4g max=%.4g mean=%.4g", values.count - finite.count,
                      finite.min() ?? 0, finite.max() ?? 0, finite.reduce(0, +) / Float(max(1, finite.count)))
    }

    func testBeatsModel() throws {
        let spect = try Mix4Fixtures.floats("beatthis_spect_1500x128_f32")
        let golden = try Mix4Fixtures.floats("beatthis_logits_2x1500_f32")
        for (precision, url) in try models("BeatThisSmall") {
            for (label, unit) in units {
                let configuration = MLModelConfiguration()
                configuration.computeUnits = unit
                let model = try MLModel(contentsOf: url, configuration: configuration)
                if label == "cpuOnly" { describe(model, "beats \(precision)") }
                let shaped = MLShapedArray<Float>(scalars: spect, shape: [1, 1500, 128])
                let array = MLMultiArray(shaped)
                if label == "cpuOnly" { print("MIXDIAG beats input \(layout(array)) \(summary(indexed(array)))") }
                let output = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: [
                    LearnedBeats.inputName: MLFeatureValue(multiArray: array)]))
                for (k, name) in [LearnedBeats.beatName, LearnedBeats.downbeatName].enumerated() {
                    let result = try XCTUnwrap(output.featureValue(for: name)?.multiArrayValue)
                    let one = indexed(result), two = MLShapedArray<Float>(converting: result).scalars
                    var worst: Float = 0, reading: Float = 0
                    for i in 0..<min(1500, one.count) {
                        worst = max(worst, abs(one[i] - golden[k * 1500 + i]))
                        reading = max(reading, abs(one[i] - two[i]))
                    }
                    print("MIXDIAG beats \(precision) \(label) \(name) \(layout(result)) \(summary(one)) "
                          + "worstVsGolden=\(worst) indexedVsShaped=\(reading)")
                }
            }
        }
    }

    func testVocalsModel() throws {
        let golden = try JSONDecoder().decode(Golden.self, from: Data(contentsOf: try Mix4Fixtures.url("golden", "json")))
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
        let transform = try VocalSplitter.Transform()
        let spectra = transform.spectra([transform.pad(pcm, channel: 0), transform.pad(pcm, channel: 1)], from: 0, count: 256)
        let bins = VocalSplitter.bins
        for (precision, url) in try models("VocalsUMXHQ") {
            for (label, unit) in units {
                let configuration = MLModelConfiguration()
                configuration.computeUnits = unit
                let model = try MLModel(contentsOf: url, configuration: configuration)
                if label == "cpuOnly" { describe(model, "vocals \(precision)") }
                let shaped = MLShapedArray<Float>(scalars: spectra.magnitudes, shape: [1, 2, bins, 256])
                let array = MLMultiArray(shaped)
                let output = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: [
                    VocalSplitter.inputName: MLFeatureValue(multiArray: array)]))
                let result = try XCTUnwrap(output.featureValue(for: VocalSplitter.outputName)?.multiArrayValue)
                let one = indexed(result), two = MLShapedArray<Float>(converting: result).scalars
                var reading: Float = 0, worst = 0.0
                for i in 0..<min(one.count, two.count) { reading = max(reading, abs(one[i] - two[i])) }
                for channel in 0..<2 {
                    for t in 0..<256 {
                        var total = 0.0
                        for bin in 0..<bins {
                            let at = (channel * bins + bin) * 256 + t
                            if at < one.count { total += Double(one[at]) }
                        }
                        let expected = golden.umx_V_sum_per_frame[channel][t]
                        worst = max(worst, abs(total - expected) / expected)
                    }
                }
                print("MIXDIAG vocals \(precision) \(label) in \(layout(array)) out \(layout(result)) "
                      + "\(summary(one)) worstFrameRatio=\(worst) indexedVsShaped=\(reading)")
            }
        }
    }
}
