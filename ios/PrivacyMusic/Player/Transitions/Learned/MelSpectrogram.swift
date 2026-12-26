import Accelerate
import Foundation

/// PLAN-ios-mix4: the input of Beat This, exactly as torchaudio makes it: 22 050 Hz, FFT 1024, hop 441, 128 Slaney
/// mel bands from 30 Hz to 11 kHz, magnitude over √1024, then log1p(1000 x).
struct MelSpectrogram {
    static let rate = 22050.0, fft = 1024, hop = 441, bins = 513, mels = 128

    /// The mel filters, 513 bins × 128 bands, row-major.
    private static let filters: [Float] = {
        guard let url = Bundle.main.url(forResource: "beatthis_melfb_513x128_f32", withExtension: "bin"),
              let data = try? Data(contentsOf: url), data.count == bins * mels * MemoryLayout<Float>.size else { return [] }
        return data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }()

    /// Frames × 128, row-major. Empty when the sound is shorter than the padding or the filters are missing.
    static func compute(_ samples: [Float]) -> (values: [Float], frames: Int) {
        let pad = fft / 2, half = fft / 2
        let count = samples.count
        guard count > pad, filters.count == bins * mels,
              let setup = vDSP_create_fftsetup(10, FFTRadix(kFFTRadix2)) else { return ([], 0) }
        defer { vDSP_destroy_fftsetup(setup) }
        // Reflected edges, without repeating the outer sample: read by index, not from a padded copy of the song.
        func at(_ i: Int) -> Float { samples[i < 0 ? -i : (i < count ? i : 2 * count - 2 - i)] }

        var window = [Float](repeating: 0, count: fft)
        for n in 0..<fft { window[n] = Float(0.5 - 0.5 * cos(2 * Double.pi * Double(n) / Double(fft))) }

        let frames = 1 + count / hop
        var result = [Float](repeating: 0, count: frames * mels)
        var windowed = [Float](repeating: 0, count: fft)
        var real = [Float](repeating: 0, count: half), imaginary = [Float](repeating: 0, count: half)
        var magnitude = [Float](repeating: 0, count: bins)
        var band = [Float](repeating: 0, count: mels)
        // zrip gives twice the transform; the frame-length normalisation divides by √1024 = 32.
        var scale: Float = 0.5 / 32
        for t in 0..<frames {
            let start = t * hop - pad
            guard start + fft <= count + pad else { break }
            if start >= 0, start + fft <= count {
                samples.withUnsafeBufferPointer { source in
                    vDSP_vmul(source.baseAddress! + start, 1, window, 1, &windowed, 1, vDSP_Length(fft))
                }
            } else {
                for n in 0..<fft { windowed[n] = at(start + n) * window[n] }
            }
            real.withUnsafeMutableBufferPointer { r in
                imaginary.withUnsafeMutableBufferPointer { i in
                    var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                    windowed.withUnsafeBufferPointer { w in
                        w.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                            vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                        }
                    }
                    vDSP_fft_zrip(setup, &split, 1, 10, FFTDirection(FFT_FORWARD))
                    magnitude.withUnsafeMutableBufferPointer { m in
                        vDSP_zvabs(&split, 1, m.baseAddress!, 1, vDSP_Length(half))
                    }
                    // The first pair holds the constant part and the Nyquist bin, both real.
                    magnitude[0] = abs(r[0])
                    magnitude[half] = abs(i[0])
                }
            }
            magnitude.withUnsafeMutableBufferPointer { m in
                vDSP_vsmul(m.baseAddress!, 1, &scale, m.baseAddress!, 1, vDSP_Length(bins))
            }
            vDSP_mmul(magnitude, 1, filters, 1, &band, 1, 1, vDSP_Length(mels), vDSP_Length(bins))
            for m in 0..<mels { result[t * mels + m] = log1pf(1000 * band[m]) }
        }
        return (result, frames)
    }
}
