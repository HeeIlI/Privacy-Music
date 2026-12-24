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

    /// The time a frame's onset stands for: an attack is strongest late in the window.
    static func time(ofFrame n: Int) -> Double { (Double(n * hop) + 0.75 * Double(window)) / rate }
    static func frame(at time: Double) -> Int { Int(((time * rate - 0.75 * Double(window)) / Double(hop)).rounded()) }
}

/// Turns samples into features as they come.
struct FeatureExtractor {
    private var features = AudioFeatures()
    private var pending: [Float] = []
    private var total = 0
    private var previous = [Float](repeating: 0, count: AudioFeatures.window / 2)
    private var fineSum: Float = 0
    private var fineFilled = 0
    private let setup = vDSP_create_fftsetup(10, FFTRadix(kFFTRadix2))
    private var window = [Float](repeating: 0, count: AudioFeatures.window)

    init() {
        vDSP_hann_window(&window, vDSP_Length(AudioFeatures.window), Int32(vDSP_HANN_DENORM))
    }

    /// Mono samples at `AudioFeatures.rate`.
    mutating func add(_ samples: [Float]) {
        total += samples.count
        for sample in samples {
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
        features.duration = Double(total) / AudioFeatures.rate
        if let setup { vDSP_destroy_fftsetup(setup) }
        return features
    }

    private mutating func frame(from start: Int) {
        let size = AudioFeatures.window, half = size / 2
        var windowed = [Float](repeating: 0, count: size)
        var energy: Float = 0
        for i in 0..<size {
            let sample = pending[start + i]
            energy += sample * sample
            windowed[i] = sample * window[i]
        }
        var real = [Float](repeating: 0, count: half), imaginary = [Float](repeating: 0, count: half)
        var magnitude = [Float](repeating: 0, count: half)
        guard let setup else { return }
        real.withUnsafeMutableBufferPointer { r in
            imaginary.withUnsafeMutableBufferPointer { i in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                windowed.withUnsafeBufferPointer { w in
                    w.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, 10, FFTDirection(FFT_FORWARD))
                vDSP_zvabs(&split, 1, &magnitude, 1, vDSP_Length(half))
            }
        }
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
            let frequency = Double(k) * bin
            let size = magnitude[k]
            if frequency >= 30 && frequency <= 5000 {
                flux += max(0, log(1 + 100 * size) - log(1 + 100 * previous[k]))
            }
            if frequency < 150 { low += size * size }
            // Eight bands, evenly spaced by octaves from 40 Hz to the top.
            if frequency >= 40 {
                let band = min(7, Int(log2(frequency / 40) * 8 / log2(AudioFeatures.rate / 80)))
                bands[band] += size * size
            }
            if wantsChroma && frequency >= 80 && frequency <= 2000 {
                let note = Int((12 * log2(frequency / 440) + 69).rounded())
                chroma[((note % 12) + 12) % 12] += size
            }
        }
        previous = magnitude
        features.flux.append(flux)
        features.low.append(low.squareRoot())
        features.rms.append((energy / Float(size)).squareRoot())
        features.band.append(bands.map { log(1 + 100 * $0.squareRoot()) })
        if wantsChroma { features.chroma.append(chroma) }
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
    static func read(_ url: URL) async -> AudioFeatures? {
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
        while let buffer = output.copyNextSampleBuffer() {
            if Task.isCancelled { reader.cancelReading(); _ = extractor.finish(); return nil }
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var samples = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
            let status = samples.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
            }
            if status == kCMBlockBufferNoErr { extractor.add(samples) }
        }
        let features = extractor.finish()
        return reader.status == .completed && !features.flux.isEmpty ? features : nil
    }
}
