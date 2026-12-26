import CoreML
import Foundation

/// Whether the app's fp16 models compute on this phone what the reference computes: each answers one known piece
/// once per build. The answer is kept: running both models at every start warmed the phone. CI cannot tell (on its
/// Intel simulator fp16 Core ML returns zeros), so the phone checks itself.
/// Where it says no, the mixer only lays one song over the other, plainly.
enum MixHealth {
    private struct Golden: Decodable {
        var beat_frames: [Int]
        var umx_V_sum_per_frame: [[Double]]
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var verdict: Bool?
    /// The check itself; tests count its runs.
    nonisolated(unsafe) static var runner: () -> Bool = { check() }

    /// Where the good verdict of this build is kept.
    static var key: String { "mix.health." + (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") }

    /// Tests: as after a new start.
    static func forget() {
        lock.lock()
        defer { lock.unlock() }
        verdict = nil
    }

    static let failedKey = "mix.health.failed.build"

    private static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "" }

    /// A "no" is kept for the build it was said in: the models and the phone are the same until an update.
    static func failedBefore(_ defaults: UserDefaults = .standard, build: String? = nil) -> Bool {
        defaults.string(forKey: failedKey) == (build ?? Self.build)
    }

    /// The verdict already reached, without waiting; nil: none yet, or the check is running right now.
    static var known: Bool? {
        guard lock.try() else { return nil }
        defer { lock.unlock() }
        return verdict ?? (UserDefaults.standard.bool(forKey: key) ? true : failedBefore() ? false : nil)
    }

    /// Off the main thread: the first call runs both models.
    static func healthy() -> Bool {
        // The defaults are written after the lock: a write wakes observers that may wait for the main thread.
        var keep: Bool?
        defer {
            if keep == true { UserDefaults.standard.set(true, forKey: key) }
            if keep == false { keepFailed() }
        }
        lock.lock()
        defer { lock.unlock() }
        if let verdict { return verdict }
        if UserDefaults.standard.bool(forKey: key) {
            verdict = true
            return true
        }
        if failedBefore() {
            verdict = false
            return false
        }
        let result = runner()
        verdict = result
        keep = result
        return result
    }

    /// Only a "no" from the models themselves is kept: the simulator's is known to be wrong.
    private static func keepFailed() {
        #if !targetEnvironment(simulator)
        UserDefaults.standard.set(build, forKey: failedKey)
        #endif
    }

    private static func check() -> Bool {
        #if targetEnvironment(simulator)
        // Known to be wrong there (fp16 gives zeros on an Intel Mac), and running both models takes minutes.
        Diag.log("mixCheck", ["result": "simulator"])
        return false
        #else
        return run()
        #endif
    }

    private static func run() -> Bool {
        guard let beats = MixModels.beats(), let vocals = MixModels.vocals(),
              let goldenURL = Bundle.main.url(forResource: "check_golden", withExtension: "json"),
              let spectURL = Bundle.main.url(forResource: "check_spect_1500x128_f32", withExtension: "bin"),
              let golden = try? JSONDecoder().decode(Golden.self, from: Data(contentsOf: goldenURL)),
              let data = try? Data(contentsOf: spectURL) else {
            Diag.log("mixCheck", ["result": "missing"])
            return false
        }
        let began = Date()
        defer { Diag.model(since: began) }
        let spect = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        var fields: [String: String] = [:]
        var beatsGood = false, vocalsGood = false
        if spect.count == 1500 * 128, let logits = try? LearnedBeats.logits(spect: spect, frames: 1500, model: beats) {
            let found = LearnedBeats.peaks(logits.beat)
            beatsGood = beatsAgree(found, golden.beat_frames)
            fields["beats"] = "\(found.count)/\(golden.beat_frames.count)"
        }
        if let sums = try? voiceSums(vocals) {
            let apart = vocalsApart(sums, golden.umx_V_sum_per_frame)
            vocalsGood = apart <= 0.15
            fields["vocals"] = String(format: "%.3f", apart)
        }
        let good = beatsGood && vocalsGood
        fields["result"] = good ? "ok" : "failed"
        Diag.log("mixCheck", fields)
        return good
    }

    /// Nine of ten known beats found within two frames (40 ms), and not many more than there are.
    static func beatsAgree(_ found: [Int], _ golden: [Int]) -> Bool {
        guard !golden.isEmpty, found.count * 10 <= golden.count * 11 else { return false }
        let near = golden.filter { frame in found.contains { abs($0 - frame) <= 2 } }
        return near.count * 10 >= golden.count * 9
    }

    /// The mean share by which the voice of a frame is off.
    static func vocalsApart(_ sums: [[Double]], _ golden: [[Double]]) -> Double {
        var total = 0.0, count = 0
        for (one, two) in zip(sums, golden) {
            for (value, expected) in zip(one, two) where expected > 0 {
                total += abs(value - expected) / expected
                count += 1
            }
        }
        return count > 0 && total.isFinite ? total / Double(count) : .infinity
    }

    /// The model's voice estimate summed per channel and frame, for the signal of `umx_wave()` in
    /// plans/mix4-sim/golden.py.
    private static func voiceSums(_ model: MLModel) throws -> [[Double]] {
        let transform = try VocalSplitter.Transform()
        let pcm = wave()
        let spectra = transform.spectra(pcm, from: 0,
                                        count: VocalSplitter.chunk)
        let estimate = try VocalSplitter.estimate(spectra.magnitudes, model: model)
        let bins = VocalSplitter.bins, frames = VocalSplitter.chunk
        guard estimate.count == 2 * bins * frames else { return [] }
        return (0..<2).map { channel in
            var sums = [Double](repeating: 0, count: frames)
            for bin in 0..<bins {
                for t in 0..<frames { sums[t] += Double(estimate[(channel * bins + bin) * frames + t]) }
            }
            return sums
        }
    }

    /// Six seconds of a made-up voice and clicks (`umx_wave()`).
    static func wave() -> [Float] {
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
}
