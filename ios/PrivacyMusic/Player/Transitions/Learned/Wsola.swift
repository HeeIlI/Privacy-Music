import Accelerate
import Foundation

/// PLAN-ios-mix4: tempo change without pitch change along a time map (a port of `wsola` in plans/mix4-sim/mix.py):
/// frames of 2048 every 512, each taken where it best continues the one before, within ±384 samples.
enum Wsola {
    static let rate = 44100.0, frame = 2048, hop = 512, search = 384

    /// `map(outputSeconds) -> inputSeconds`. Interleaved, 44 100 Hz.
    static func stretch(_ input: [Float], channels: Int, outputFrames: Int, map: (Double) -> Double) -> [Float] {
        stretch([input], channels: channels, outputFrames: outputFrames, map: map)[0]
    }

    /// `stretch` onto `map`, then the pitch moved by `semitones`: stretched r times longer, read back r times
    /// faster.
    static func pitched(_ input: [Float], channels: Int, outputFrames: Int, semitones: Int,
                        map: (Double) -> Double) -> [Float] {
        guard semitones != 0 else { return stretch(input, channels: channels, outputFrames: outputFrames, map: map) }
        let r = pow(2, Double(semitones) / 12)
        let long = stretch(input, channels: channels, outputFrames: Int(Double(outputFrames) * r) + 2) { u in map(u / r) }
        let frames = long.count / channels
        var out = [Float](repeating: 0, count: outputFrames * channels)
        for n in 0..<outputFrames {
            let pos = Double(n) * r, i = Int(pos), f = Float(pos - Double(i))
            guard i + 1 < frames else { break }
            for c in 0..<channels {
                out[n * channels + c] = long[i * channels + c] * (1 - f) + long[(i + 1) * channels + c] * f
            }
        }
        return out
    }

    /// Several tracks of one sound (the mix, its voice, its music) cut at the same places, which are chosen on the
    /// first one, so that voice and music still add up to the mix.
    static func stretch(_ inputs: [[Float]], channels: Int, outputFrames: Int, map: (Double) -> Double) -> [[Float]] {
        let empty = inputs.map { _ in [Float](repeating: 0, count: max(0, outputFrames) * channels) }
        guard let guide = inputs.first, outputFrames > 0, channels > 0 else { return empty }
        let count = guide.count / channels
        let base = search + frame
        // The guide in mono, padded with silence at both sides.
        var mono = [Float](repeating: 0, count: count + 2 * base)
        for i in 0..<count {
            var sum: Float = 0
            for c in 0..<channels { sum += guide[i * channels + c] }
            mono[base + i] = sum / Float(channels)
        }
        var window = [Float](repeating: 0, count: frame)
        for n in 0..<frame { window[n] = Float(0.5 - 0.5 * cos(2 * Double.pi * Double(n) / Double(frame - 1))) }

        var outputs = inputs.map { _ in [Float](repeating: 0, count: (outputFrames + frame) * channels) }
        var norm = [Float](repeating: 0, count: outputFrames + frame)
        var correlation = [Float](repeating: 0, count: 2 * search + 1)
        var previous: Int?
        var o = 0
        while o < outputFrames {
            let centre = Int((map(Double(o) / rate) * rate).rounded())
            var best = centre
            if let previous {
                let natural = base + previous
                let low = base + centre - search
                if natural >= 0, natural + frame <= mono.count, low >= 0, low + frame + 2 * search <= mono.count {
                    var energy: Float = 0
                    mono.withUnsafeBufferPointer { m in
                        vDSP_svesq(m.baseAddress! + natural, 1, &energy, vDSP_Length(frame))
                        if energy > 0 {
                            vDSP_conv(m.baseAddress! + low, 1, m.baseAddress! + natural, 1, &correlation, 1,
                                      vDSP_Length(correlation.count), vDSP_Length(frame))
                        }
                    }
                    if energy > 0 {
                        // Against each place's own loudness: a louder neighbour must not win over the continuation.
                        var square: Float = 0
                        for n in low..<(low + frame) { square += mono[n] * mono[n] }
                        var power = Double(square)
                        for lag in 0..<correlation.count {
                            correlation[lag] /= Float(max(power, 1e-9).squareRoot())
                            if lag + 1 < correlation.count {
                                let gone = Double(mono[low + lag]), come = Double(mono[low + lag + frame])
                                power += come * come - gone * gone
                            }
                        }
                        var top: Float = 0
                        var index: vDSP_Length = 0
                        vDSP_maxvi(correlation, 1, &top, &index, vDSP_Length(correlation.count))
                        best = centre - search + Int(index)
                    }
                }
            }
            guard base + best >= 0, base + best + frame <= mono.count else { break }
            for (k, input) in inputs.enumerated() {
                let length = input.count / channels
                for n in 0..<frame {
                    let at = best + n
                    guard at >= 0, at < length else { continue }
                    for c in 0..<channels { outputs[k][(o + n) * channels + c] += input[at * channels + c] * window[n] }
                }
            }
            for n in 0..<frame { norm[o + n] += window[n] }
            previous = best + hop
            o += hop
        }
        return outputs.map { output in
            var result = [Float](repeating: 0, count: outputFrames * channels)
            for i in 0..<outputFrames {
                let weight = norm[i] < 1e-3 ? 1 : norm[i]
                for c in 0..<channels { result[i * channels + c] = output[i * channels + c] / weight }
            }
            return result
        }
    }
}
