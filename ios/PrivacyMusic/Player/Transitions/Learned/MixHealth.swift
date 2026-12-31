import CoreML
import Foundation

/// Whether the app's fp16 models compute on this phone what the reference computes: each answers one known piece
/// once per build, on screen and without music. The answer is kept: running both models at every start warmed the phone. CI cannot tell (on its
/// Intel simulator fp16 Core ML returns zeros), so the phone checks itself.
/// Where it says no, the mixer only lays one song over the other, plainly.
enum MixHealth {
    private struct Golden: Decodable {
        var beat_frames: [Int]
        var umx_V_sum_per_frame: [[Double]]
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var verdict: Bool?
    /// The check itself; tests count its runs. It throws when a model could not answer at all, which says nothing
    /// about the numbers.
    nonisolated(unsafe) static var runner: () throws -> Bool = { try check() }
    /// The simulator's "no" is known to be wrong, so it is not kept there; tests of the keeping turn this on.
    nonisolated(unsafe) static var keepsFailures: Bool = {
        #if targetEnvironment(simulator)
        return false
        #else
        return true
        #endif
    }()

    private static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "" }

    /// Where the good verdict of this build is kept.
    static var key: String { "mix.health." + build }
    /// A "no" from the numbers, kept by the models it was said about. The earlier key (`mix.health.failed.build`)
    /// was also written for a check cut short, so it is not read any more.
    static let failedKey = "mix.health.v2.failed"
    /// A "yes", kept by the models too: a new build with the same ones does not wait to hear it again.
    static let goodKey = "mix.health.v2.good"
    static var goodForTheseModels: Bool { UserDefaults.standard.string(forKey: goodKey) == MixModels.modelsKey }
    /// How many times in this build the check could not be run to an answer.
    static var errorsKey: String { "mix.health.errors." + build }
    static let mostErrors = 2
    static var gaveUp: Bool { UserDefaults.standard.integer(forKey: errorsKey) >= mostErrors }

    /// Tests: as after a new start.
    static func forget() {
        lock.lock()
        defer { lock.unlock() }
        verdict = nil
    }

    /// A "no" is kept for the models it was said about: an update with the same ones does not load them again.
    static func failedBefore(_ defaults: UserDefaults = .standard, build: String? = nil) -> Bool {
        defaults.string(forKey: failedKey) == (build ?? MixModels.modelsKey)
    }

    /// The verdict already reached; nil: none yet.
    static var known: Bool? {
        lock.lock()
        let reached = verdict
        lock.unlock()
        if let reached { return reached }
        return UserDefaults.standard.bool(forKey: key) || goodForTheseModels ? true : failedBefore() ? false : nil
    }

    /// Whether the models may be used. Only reads: nothing here starts the check.
    static func healthy() -> Bool { known == true }

    /// Why the models are not used, as the pair's reason.
    static var refusal: MixWhy { known == false || gaveUp ? .modelsUnhealthy : .modelsWaiting }

    /// The stop order of the warm-up that is running the check; one runs at a time.
    nonisolated(unsafe) private static var token: MixModels.WarmToken?
    private struct Stopped: Error {}
    private static func goOn() throws {
        if token?.goOn == false { throw Stopped() }
    }

    /// Runs the check, off the main thread. Only the warm-up calls it (`MixModels.prewarmIfIdle`).
    /// nil: no answer (a model threw, or it was stopped), nothing kept.
    @discardableResult
    static func verify(_ stopOrder: MixModels.WarmToken? = nil) -> Bool? {
        if let known { return known }
        guard !gaveUp else { return nil }
        token = stopOrder
        defer { token = nil }
        do {
            let result = try runner()
            lock.lock()
            verdict = result
            lock.unlock()
            // The defaults are written outside the lock: a write wakes observers that may wait for the main thread.
            if result {
                UserDefaults.standard.set(true, forKey: key)
                UserDefaults.standard.set(MixModels.modelsKey, forKey: goodKey)
            } else if keepsFailures {
                UserDefaults.standard.set(MixModels.modelsKey, forKey: failedKey)
            }
            return result
        } catch is Stopped {
            // Cut short by music or heat: nothing was learnt about the models, and no error is counted.
            return nil
        } catch {
            UserDefaults.standard.set(UserDefaults.standard.integer(forKey: errorsKey) + 1, forKey: errorsKey)
            return nil
        }
    }

    /// The same check once more, for what its steps cost on this build. nil: cut short, or no answer. The verdict on
    /// the models is left as it is.
    static func again(_ stopOrder: MixModels.WarmToken) -> Bool? {
        token = stopOrder
        defer { token = nil }
        return try? runner()
    }

    private static func check() throws -> Bool {
        #if targetEnvironment(simulator)
        // Known to be wrong there (fp16 gives zeros on an Intel Mac), and running both models takes minutes.
        Diag.log("mixCheck", ["result": "simulator"])
        return false
        #else
        return try run()
        #endif
    }

    private static func run() throws -> Bool {
        try goOn()
        let loadedBeats = MixModels.beats()
        MixModels.advance()
        try goOn()
        let loadedVocals = MixModels.vocals()
        MixModels.advance()
        try goOn()
        guard let beats = loadedBeats, let vocals = loadedVocals,
              let goldenURL = Bundle.main.url(forResource: "check_golden", withExtension: "json"),
              let spectURL = Bundle.main.url(forResource: "check_spect_1500x128_f32", withExtension: "bin"),
              let golden = try? JSONDecoder().decode(Golden.self, from: Data(contentsOf: goldenURL)),
              let data = try? Data(contentsOf: spectURL), data.count == 1500 * 128 * 4 else {
            Diag.log("mixCheck", ["result": "missing"])
            throw CocoaError(.fileReadCorruptFile)
        }
        let whole = Date()
        defer { Diag.model(since: whole) }
        let spect = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        var fields: [String: String] = [:]
        var beatsGood = false, vocalsGood = false
        var failure: Error?
        var began = Date()
        do {
            let logits = try ModelCost.step("BeatThisSmall.run") {
                try LearnedBeats.logits(spect: spect, frames: 1500, model: beats)
            }
            let found = LearnedBeats.peaks(logits.beat)
            beatsGood = beatsAgree(found, golden.beat_frames)
            fields["beats"] = "\(found.count)/\(golden.beat_frames.count)"
            fields["near"] = "\(near(found, golden.beat_frames))"
        } catch {
            failure = error
            fields["beats"] = "\(type(of: error))"
        }
        fields["beatsMs"] = "\(Int(Date().timeIntervalSince(began) * 1000))"
        MixModels.advance()
        try goOn()
        began = Date()
        do {
            let sums = try ModelCost.step("VocalsUMXHQ.run") { try voiceSums(vocals) }
            let apart = vocalsApart(sums, golden.umx_V_sum_per_frame)
            vocalsGood = apart <= 0.15
            if vocalsGood {
                // The first run also sets the model up: a slow one is timed again.
                var spent = Date().timeIntervalSince(began)
                if spent > MixModels.pieceLimit {
                    try goOn()
                    let once = Date()
                    _ = try ModelCost.step("VocalsUMXHQ.run") { try voiceSums(vocals) }
                    spent = Date().timeIntervalSince(once)
                }
                fields["pieceMs"] = "\(Int(spent * 1000))"
                MixModels.noteProcessor(seconds: spent)
            }
            fields["vocals"] = String(format: "%.3f", apart)
        } catch let stopped as Stopped {
            throw stopped
        } catch {
            failure = error
            fields["vocals"] = "\(type(of: error))"
        }
        fields["vocalsMs"] = "\(Int(Date().timeIntervalSince(began) * 1000))"
        let good = beatsGood && vocalsGood
        fields["result"] = failure != nil ? "error" : good ? "ok" : "failed"
        Diag.log("mixCheck", fields)
        if let failure { throw failure }
        return good
    }

    /// How many of the known beats have a found one within two frames (40 ms).
    static func near(_ found: [Int], _ golden: [Int]) -> Int {
        golden.filter { frame in found.contains { abs($0 - frame) <= 2 } }.count
    }

    /// Nine of ten known beats found within two frames (40 ms), and not many more than there are.
    static func beatsAgree(_ found: [Int], _ golden: [Int]) -> Bool {
        guard !golden.isEmpty, found.count * 10 <= golden.count * 11 else { return false }
        return near(found, golden) * 10 >= golden.count * 9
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
