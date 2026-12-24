import Accelerate
import XCTest
@testable import PrivacyMusic

/// The extractor was made cheaper; its numbers must be those of the straightforward one kept here.
final class FeatureExtractorTests: XCTestCase {
    private struct Plain {
        var features = AudioFeatures()
        var pending: [Float]
        var previous = [Float](repeating: 0, count: AudioFeatures.window / 2)
        let setup = vDSP_create_fftsetup(10, FFTRadix(kFFTRadix2))
        var window = [Float](repeating: 0, count: AudioFeatures.window)

        init(_ samples: [Float]) {
            pending = samples
            vDSP_hann_window(&window, vDSP_Length(AudioFeatures.window), Int32(vDSP_HANN_DENORM))
            var start = 0
            while pending.count - start >= AudioFeatures.window {
                frame(from: start)
                start += AudioFeatures.hop
            }
            if let setup { vDSP_destroy_fftsetup(setup) }
        }

        mutating func frame(from start: Int) {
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
            previous = magnitude
            features.flux.append(flux)
            features.low.append(low.squareRoot())
            features.rms.append((energy / Float(size)).squareRoot())
            features.band.append(bands.map { log(1 + 100 * $0.squareRoot()) })
            if wantsChroma { features.chroma.append(chroma) }
        }
    }

    func testExtractorIsUnchanged() {
        let samples = SynthSong(parts: [(.intro, 4), (.verse, 8), (.chorus, 4)]).make().samples
        let new = AudioFeatures.of(mono: samples), old = Plain(samples).features
        func same(_ a: [Float], _ b: [Float], _ what: String) {
            XCTAssertEqual(a.count, b.count, what)
            let worst = zip(a, b).map { abs($0 - $1) / max(1, abs($1)) }.max() ?? 0
            XCTAssertLessThanOrEqual(worst, 1e-5, what)
        }
        same(new.flux, old.flux, "flux")
        same(new.low, old.low, "low")
        same(new.rms, old.rms, "rms")
        same(new.band.flatMap { $0 }, old.band.flatMap { $0 }, "band")
        same(new.chroma.flatMap { $0 }, old.chroma.flatMap { $0 }, "chroma")
    }
}
