import Accelerate
import CoreML
import Foundation

/// Voice and everything else, interleaved stereo at 44 100 Hz; `start` is the file time of the first sample.
struct Stems: Sendable {
    var voice: [Float]
    var music: [Float]
    var start: Double
}

/// PLAN-ios-mix4: Open-Unmix UMX-HQ vocals. STFT 4096/1024, the model's estimate over the mixture as a mask, and
/// the music is what the voice leaves of the sound, so that the two always add up to it.
enum VocalSplitter {
    static let rate = 44100.0, fft = 4096, hop = 1024, bins = 2049
    /// Frames of the model's fixed input, and how many of them two pieces share.
    static let chunk = 256, overlap = 32
    static let inputName = "mag", outputName = "vocals"

    static func split(_ url: URL, from: Double, length: Double) async -> Stems? {
        let start = max(0, from)
        guard let model = MixModels.vocals(),
              let pcm = await MixSound.read(url, from: start, length: length, rate: rate, channels: 2),
              !Task.isCancelled else { return nil }
        let began = Date()
        guard let parts = try? split(pcm, model: model) else { return nil }
        Diag.model(since: began)
        Diag.log("mixSplit", ["ms": "\(Int(Date().timeIntervalSince(began) * 1000))",
                              "s": "\(Int(Double(pcm.count) / 2 / rate))",
                              "thermal": "\(ProcessInfo.processInfo.thermalState.rawValue)"])
        return Stems(voice: parts.voice, music: parts.music, start: start)
    }

    /// Interleaved stereo in, voice and music of the same length out. Only `chunk` frames of spectra are held.
    static func split(_ pcm: [Float], model: MLModel) throws -> (voice: [Float], music: [Float]) {
        let samples = pcm.count / 2
        guard samples > fft / 2 else { return ([Float](repeating: 0, count: pcm.count), pcm) }
        let transform = try Transform()
        var padded = [transform.pad(pcm, channel: 0), transform.pad(pcm, channel: 1)]
        let frames = 1 + samples / hop
        var out = [[Float]](repeating: [Float](repeating: 0, count: samples + fft), count: 2)
        var norm = [Float](repeating: 0, count: samples + fft)
        /// The last `overlap` estimates of the piece before.
        var carried: [Float] = []
        var start = 0
        while start < frames {
            try Task.checkCancellation()
            var spectra = transform.spectra(padded, from: start, count: min(chunk, frames - start))
            var estimate = try self.estimate(spectra.magnitudes, model: model)
            if !carried.isEmpty {
                for channel in 0..<2 {
                    for bin in 0..<bins {
                        for t in 0..<overlap {
                            let weight = (Float(t) + 0.5) / Float(overlap)
                            let at = (channel * bins + bin) * chunk + t
                            let old = carried[(channel * bins + bin) * overlap + t]
                            estimate[at] = old * (1 - weight) + estimate[at] * weight
                        }
                    }
                }
            }
            let isLast = start + chunk >= frames
            let done = isLast ? frames - start : chunk - overlap
            if !isLast {
                carried = [Float](repeating: 0, count: 2 * bins * overlap)
                for channel in 0..<2 {
                    for bin in 0..<bins {
                        for t in 0..<overlap {
                            carried[(channel * bins + bin) * overlap + t] =
                                estimate[(channel * bins + bin) * chunk + (chunk - overlap) + t]
                        }
                    }
                }
            }
            for t in 0..<done {
                for channel in 0..<2 {
                    for bin in 0..<bins {
                        let at = (channel * bins + bin) * chunk + t
                        let mask = min(1, max(0, estimate[at] / (spectra.magnitudes[at] + 1e-8)))
                        spectra.scale(channel: channel, frame: t, bin: bin, by: mask)
                    }
                    transform.add(spectra, channel: channel, frame: t, into: &out[channel], at: (start + t) * hop)
                }
                transform.addWindow(into: &norm, at: (start + t) * hop)
            }
            start += done
        }
        // Let go before the results are made: minutes of sound are tens of megabytes each.
        padded = []
        var voice = [Float](repeating: 0, count: pcm.count), music = voice
        for channel in 0..<2 {
            for i in 0..<samples {
                let weight = norm[i + fft / 2]
                let value = weight > 1e-6 ? out[channel][i + fft / 2] / weight : 0
                voice[i * 2 + channel] = value
                music[i * 2 + channel] = pcm[i * 2 + channel] - value
            }
            out[channel] = []
        }
        return (voice, music)
    }

    /// The model on one piece: magnitudes 2 × 2049 × 256 (channel, bin, frame), the same shape back.
    static func estimate(_ magnitudes: [Float], model: MLModel) throws -> [Float] {
        let shaped = MLShapedArray<Float>(scalars: magnitudes, shape: [1, 2, bins, chunk])
        let input = try MLDictionaryFeatureProvider(dictionary: [inputName: MLFeatureValue(multiArray: MLMultiArray(shaped))])
        let output = try model.prediction(from: input)
        guard let array = output.featureValue(for: outputName)?.multiArrayValue else { throw CocoaError(.featureUnsupported) }
        return MLShapedArray<Float>(converting: array).scalars
    }

    /// Decibels of each stretch `[edges[i], edges[i+1])` against `reference`.
    static func barLevels(_ voice: [Float], start: Double, bars edges: [Double], reference: Float) -> [Float] {
        guard edges.count > 1 else { return [] }
        return (0..<edges.count - 1).map { i in
            let from = max(0, min(voice.count / 2, Int(((edges[i] - start) * rate).rounded())))
            let to = max(from, min(voice.count / 2, Int(((edges[i + 1] - start) * rate).rounded())))
            guard to > from else { return -99 }
            return level(voice[from * 2..<to * 2]) - reference
        }
    }

    static func level(_ values: ArraySlice<Float>) -> Float {
        guard !values.isEmpty else { return -99 }
        let energy = values.reduce(Double(0)) { $0 + Double($1) * Double($1) } / Double(values.count)
        return Float(10 * log10(max(energy, 1e-12)))
    }

    /// The short-time transform and its inverse, as torch's with a periodic Hann window and reflected edges.
    final class Transform {
        private let setup: FFTSetup
        private var window = [Float](repeating: 0, count: VocalSplitter.fft)
        private let half = VocalSplitter.fft / 2

        init() throws {
            guard let setup = vDSP_create_fftsetup(12, FFTRadix(kFFTRadix2)) else { throw CocoaError(.featureUnsupported) }
            self.setup = setup
            for n in 0..<VocalSplitter.fft {
                window[n] = Float(0.5 - 0.5 * cos(2 * Double.pi * Double(n) / Double(VocalSplitter.fft)))
            }
        }

        deinit { vDSP_destroy_fftsetup(setup) }

        func pad(_ pcm: [Float], channel: Int) -> [Float] {
            let count = pcm.count / 2
            var result = [Float](repeating: 0, count: count + VocalSplitter.fft)
            for i in 0..<count { result[half + i] = pcm[i * 2 + channel] }
            for i in 0..<half {
                result[half - 1 - i] = pcm[min(count - 1, i + 1) * 2 + channel]
                result[half + count + i] = pcm[max(0, count - 2 - i) * 2 + channel]
            }
            return result
        }

        /// `count` frames from frame `from`. Magnitudes are laid out as the model wants them, unused frames zero.
        /// The packed spectra are vDSP's (twice the transform), ready for the inverse.
        struct Spectra {
            var real: [Float]
            var imaginary: [Float]
            var magnitudes: [Float]

            mutating func scale(channel: Int, frame: Int, bin: Int, by mask: Float) {
                let base = (channel * VocalSplitter.chunk + frame) * (VocalSplitter.fft / 2)
                if bin == 0 {
                    real[base] *= mask
                } else if bin == VocalSplitter.fft / 2 {
                    imaginary[base] *= mask
                } else {
                    real[base + bin] *= mask
                    imaginary[base + bin] *= mask
                }
            }
        }

        func spectra(_ padded: [[Float]], from: Int, count: Int) -> Spectra {
            let chunk = VocalSplitter.chunk, bins = VocalSplitter.bins, size = VocalSplitter.fft
            var result = Spectra(real: [Float](repeating: 0, count: 2 * chunk * half),
                                 imaginary: [Float](repeating: 0, count: 2 * chunk * half),
                                 magnitudes: [Float](repeating: 0, count: 2 * bins * chunk))
            var windowed = [Float](repeating: 0, count: size)
            for channel in 0..<2 {
                for t in 0..<count {
                    let start = (from + t) * VocalSplitter.hop
                    let have = max(0, min(size, padded[channel].count - start))
                    for n in 0..<size { windowed[n] = n < have ? padded[channel][start + n] * window[n] : 0 }
                    let base = (channel * chunk + t) * half
                    result.real.withUnsafeMutableBufferPointer { r in
                        result.imaginary.withUnsafeMutableBufferPointer { i in
                            var split = DSPSplitComplex(realp: r.baseAddress! + base, imagp: i.baseAddress! + base)
                            windowed.withUnsafeBufferPointer { w in
                                w.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                                    vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                                }
                            }
                            vDSP_fft_zrip(setup, &split, 1, 12, FFTDirection(FFT_FORWARD))
                        }
                    }
                    let row = channel * bins
                    result.magnitudes[row * chunk + t] = abs(result.real[base]) / 2
                    result.magnitudes[(row + half) * chunk + t] = abs(result.imaginary[base]) / 2
                    for bin in 1..<half {
                        let x = result.real[base + bin], y = result.imaginary[base + bin]
                        result.magnitudes[(row + bin) * chunk + t] = (x * x + y * y).squareRoot() / 2
                    }
                }
            }
            return result
        }

        /// The inverse of one frame, windowed, added at `at` of the padded output.
        func add(_ spectra: Spectra, channel: Int, frame: Int, into output: inout [Float], at: Int) {
            let base = (channel * VocalSplitter.chunk + frame) * half
            var real = Array(spectra.real[base..<base + half])
            var imaginary = Array(spectra.imaginary[base..<base + half])
            var samples = [Float](repeating: 0, count: VocalSplitter.fft)
            real.withUnsafeMutableBufferPointer { r in
                imaginary.withUnsafeMutableBufferPointer { i in
                    var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                    vDSP_fft_zrip(setup, &split, 1, 12, FFTDirection(FFT_INVERSE))
                    samples.withUnsafeMutableBufferPointer { s in
                        s.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                            vDSP_ztoc(&split, 1, $0, 2, vDSP_Length(half))
                        }
                    }
                }
            }
            let scale = 1 / Float(2 * VocalSplitter.fft)
            for n in 0..<VocalSplitter.fft where at + n < output.count { output[at + n] += samples[n] * scale * window[n] }
        }

        func addWindow(into norm: inout [Float], at: Int) {
            for n in 0..<VocalSplitter.fft where at + n < norm.count { norm[at + n] += window[n] * window[n] }
        }
    }
}
