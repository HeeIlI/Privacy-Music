import Accelerate
import AVFoundation
import Foundation

/// What the analysis keeps of a song: a few numbers every 11.6 ms. The sound itself is never held whole.
struct AudioFeatures: Sendable {
    static let rate = 11025.0
    static let hop = 128
    static let window = 1024
    /// Every fourth frame carries a chroma.
    static let chromaStep = 4
    /// The fine loudness, for placing an attack to a few milliseconds.
    static let fineHop = 32
    static var framesPerSecond: Double { rate / Double(hop) }

    var duration = 0.0
    var flux: [Float] = []
    var low: [Float] = []
    var rms: [Float] = []
    var band: [[Float]] = []
    var chroma: [[Float]] = []
    var fine: [Float] = []
    /// K-weighted mean square of each hop, for the loudness.
    var weighted: [Float] = []
    /// Where the classifier heard a voice; nil when it did not run.
    var voice: [VoiceWindow]?

    /// The time a frame's onset stands for: an attack is strongest late in the window.
    static func time(ofFrame n: Int) -> Double { (Double(n * hop) + 0.75 * Double(window)) / rate }
    static func frame(at time: Double) -> Int { Int(((time * rate - 0.75 * Double(window)) / Double(hop)).rounded()) }
}

struct Biquad: Sendable {
    private var b0: Float, b1: Float, b2: Float, a1: Float, a2: Float
    private var z1: Float = 0, z2: Float = 0

    private init(_ b: (Double, Double, Double), _ a: (Double, Double, Double)) {
        b0 = Float(b.0 / a.0); b1 = Float(b.1 / a.0); b2 = Float(b.2 / a.0)
        a1 = Float(a.1 / a.0); a2 = Float(a.2 / a.0)
    }

    static func highShelf(frequency: Double, gain: Double, q: Double, rate: Double) -> Biquad {
        let w = 2 * Double.pi * frequency / rate, c = cos(w), alpha = sin(w) / (2 * q)
        let a = pow(10, gain / 40), root = 2 * a.squareRoot() * alpha
        return Biquad((a * ((a + 1) + (a - 1) * c + root), -2 * a * ((a - 1) + (a + 1) * c),
                       a * ((a + 1) + (a - 1) * c - root)),
                      ((a + 1) - (a - 1) * c + root, 2 * ((a - 1) - (a + 1) * c), (a + 1) - (a - 1) * c - root))
    }

    static func highPass(frequency: Double, q: Double, rate: Double) -> Biquad {
        let w = 2 * Double.pi * frequency / rate, c = cos(w), alpha = sin(w) / (2 * q)
        return Biquad(((1 + c) / 2, -(1 + c), (1 + c) / 2), (1 + alpha, -2 * c, 1 - alpha))
    }

    mutating func process(_ x: Float) -> Float {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }
}

/// Turns samples into features as they come.
struct FeatureExtractor {
    private var features = AudioFeatures()
    private var pending: [Float] = []
    private var total = 0
    /// log(1 + 100 x) of the last frame's bins, so that it is not computed twice.
    private var previousLog = [Float](repeating: 0, count: AudioFeatures.window / 2)
    /// Work space, taken once.
    private var windowed = [Float](repeating: 0, count: AudioFeatures.window)
    private var real = [Float](repeating: 0, count: AudioFeatures.window / 2)
    private var imaginary = [Float](repeating: 0, count: AudioFeatures.window / 2)
    private var magnitude = [Float](repeating: 0, count: AudioFeatures.window / 2)
    /// What each bin belongs to, worked out once: its octave band (-1: none) and whether it counts for flux and low.
    private var bandIndex = [Int](repeating: -1, count: AudioFeatures.window / 2)
    private var inFlux = [Bool](repeating: false, count: AudioFeatures.window / 2)
    private var inLow = [Bool](repeating: false, count: AudioFeatures.window / 2)
    private var fineSum: Float = 0
    /// BS.1770's two filters: the head's high shelf, then the low cut.
    private var shelf = Biquad.highShelf(frequency: 1500, gain: 4, q: 0.7071, rate: AudioFeatures.rate)
    private var cut = Biquad.highPass(frequency: 38, q: 0.5, rate: AudioFeatures.rate)
    private var weightedSum: Float = 0
    private var weightedFilled = 0
    private var fineFilled = 0
    private let setup = vDSP_create_fftsetup(10, FFTRadix(kFFTRadix2))
    private var window = [Float](repeating: 0, count: AudioFeatures.window)

    init() {
        vDSP_hann_window(&window, vDSP_Length(AudioFeatures.window), Int32(vDSP_HANN_DENORM))
        let bin = AudioFeatures.rate / Double(AudioFeatures.window)
        for k in 1..<AudioFeatures.window / 2 {
            let frequency = Double(k) * bin
            inFlux[k] = frequency >= 30 && frequency <= 5000
            inLow[k] = frequency < 150
            // Eight bands, evenly spaced by octaves from 40 Hz to the top.
            if frequency >= 40 {
                bandIndex[k] = min(7, Int(log2(frequency / 40) * 8 / log2(AudioFeatures.rate / 80)))
            }
        }
    }

    /// Mono samples at `AudioFeatures.rate`.
    mutating func add(_ samples: [Float]) {
        total += samples.count
        for sample in samples {
            let heard = cut.process(shelf.process(sample))
            weightedSum += heard * heard
            weightedFilled += 1
            if weightedFilled == AudioFeatures.hop {
                features.weighted.append(weightedSum / Float(weightedFilled))
                weightedSum = 0
                weightedFilled = 0
            }
            fineSum += sample * sample
            fineFilled += 1
            if fineFilled == AudioFeatures.fineHop {
                features.fine.append((fineSum / Float(fineFilled)).squareRoot())
                fineSum = 0
                fineFilled = 0
            }
        }
        pending.append(contentsOf: samples)
        var start = 0
        while pending.count - start >= AudioFeatures.window {
            frame(from: start)
            start += AudioFeatures.hop
        }
        pending.removeFirst(start)
    }

    mutating func finish() -> AudioFeatures {
        features.duration = Double(total) / AudioFeatures.rate // length-ok: counted samples
        if let setup { vDSP_destroy_fftsetup(setup) }
        return features
    }

    private mutating func frame(from start: Int) {
        let size = AudioFeatures.window, half = size / 2
        var energy: Float = 0
        for i in 0..<size {
            let sample = pending[start + i]
            energy += sample * sample
            windowed[i] = sample * window[i]
        }
        guard let setup else { return }
        transform(setup, half: half)
        // A full-scale sine reads about 1.
        let scale = 2 / Float(size)
        for k in 0..<half { magnitude[k] *= scale }
        magnitude[0] = 0

        let bin = AudioFeatures.rate / Double(size)
        var flux: Float = 0, low: Float = 0
        var bands = [Float](repeating: 0, count: 8)
        var chroma = [Float](repeating: 0, count: 12)
        let wantsChroma = features.flux.count % AudioFeatures.chromaStep == 0
        for k in 1..<half {
            let size = magnitude[k]
            if inFlux[k] {
                let now = log(1 + 100 * size)
                flux += max(0, now - previousLog[k])
                previousLog[k] = now
            }
            if inLow[k] { low += size * size }
            if bandIndex[k] >= 0 { bands[bandIndex[k]] += size * size }
            // Peaks only, each at its own pitch: a bin is wider than a semitone's step down here, and every
            // bin counted gave neighbouring notes their share.
            if wantsChroma && k + 1 < half && size > magnitude[k - 1] && size >= magnitude[k + 1] {
                let before = magnitude[k - 1], after = magnitude[k + 1]
                let bend = before - 2 * size + after
                let shift = bend < 0 ? Double(0.5 * (before - after) / bend) : 0
                let pitch = (Double(k) + shift) * bin
                if pitch >= 80 && pitch <= 2000 {
                    let note = Int((12 * log2(pitch / 440) + 69).rounded())
                    chroma[((note % 12) + 12) % 12] += size
                }
            }
        }
        features.flux.append(flux)
        features.low.append(low.squareRoot())
        features.rms.append((energy / Float(size)).squareRoot())
        features.band.append(bands.map { log(1 + 100 * $0.squareRoot()) })
        if wantsChroma { features.chroma.append(chroma) }
    }

    /// The spectrum of `windowed` into `magnitude`. The buffers are lent out as locals: Swift does not let one
    /// struct's arrays be borrowed inside each other.
    private mutating func transform(_ setup: FFTSetup, half: Int) {
        var r: [Float] = [], i: [Float] = [], m: [Float] = []
        swap(&r, &real)
        swap(&i, &imaginary)
        swap(&m, &magnitude)
        r.withUnsafeMutableBufferPointer { r in
            i.withUnsafeMutableBufferPointer { i in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                windowed.withUnsafeBufferPointer { w in
                    w.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, 10, FFTDirection(FFT_FORWARD))
                vDSP_zvabs(&split, 1, &m, 1, vDSP_Length(half))
            }
        }
        swap(&r, &real)
        swap(&i, &imaginary)
        swap(&m, &magnitude)
    }
}

extension AudioFeatures {
    /// Features of samples already in memory (tests, previews).
    static func of(mono samples: [Float]) -> AudioFeatures {
        var extractor = FeatureExtractor()
        var start = 0
        while start < samples.count {
            let end = min(samples.count, start + 8192)
            extractor.add(Array(samples[start..<end]))
            start = end
        }
        return extractor.finish()
    }

    /// nil when the file has no readable sound, or the work was cancelled.
    /// `listening`: whether to look for voices with the system's classifier (not needed when the models run).
    static func read(_ url: URL, listening wanted: Bool = true) async -> AudioFeatures? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else { return nil }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        var extractor = FeatureExtractor()
        var voices = VocalEnds()
        // The voice search is the dearest part: a phone that is already warm goes without it.
        let listening = wanted && PhonePolicy.voiceAllowed(.now)
        while let buffer = output.copyNextSampleBuffer() {
            if Task.isCancelled { reader.cancelReading(); _ = extractor.finish(); return nil }
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            guard length >= MemoryLayout<Float>.size else { continue }
            var samples = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
            let status = samples.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
            }
            if status == kCMBlockBufferNoErr {
                extractor.add(samples)
                if listening { voices.add(samples) }
            }
        }
        var features = extractor.finish()
        features.voice = listening ? voices.finish() : nil
        return reader.status == .completed && !features.flux.isEmpty ? features : nil
    }
}
