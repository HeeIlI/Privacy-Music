import Accelerate
import Foundation

/// PLAN-ios-mix4 step 9: what the planner needs to know of the separated sound (as in plans/mix4-sim/mash.py).
enum StemMeasures {
    private static let size = 8192, step = 4096

    /// Interleaved stereo to mono between two times of the file.
    private static func mono(_ values: [Float], start: Double, from: Double, to: Double) -> [Float] {
        let frames = values.count / 2
        let first = max(0, min(frames, Int(((from - start) * VocalSplitter.rate).rounded())))
        let last = max(first, min(frames, Int(((to - start) * VocalSplitter.rate).rounded())))
        return (first..<last).map { (values[$0 * 2] + values[$0 * 2 + 1]) / 2 }
    }

    /// The pitch classes of the music in each stretch `[edges[i], edges[i+1])`: the mean magnitude of each semitone
    /// from 105 to 2100 Hz (summed over frames), its square root, folded to C…B. Not normalised.
    static func chroma(_ stems: Stems, edges: [Double]) -> [[Float]] {
        guard edges.count > 1 else { return [] }
        let half = size / 2
        var notes = [Int](repeating: -1, count: half)
        var bins = [Int: Int]()
        for k in 1..<half {
            let frequency = Double(k) * VocalSplitter.rate / Double(size)
            guard frequency > 105, frequency < 2100 else { continue }
            let note = Int((12 * log2(frequency / 440)).rounded()) + 69
            notes[k] = note
            bins[note, default: 0] += 1
        }
        guard let setup = vDSP_create_fftsetup(13, FFTRadix(kFFTRadix2)) else { return [] }
        defer { vDSP_destroy_fftsetup(setup) }
        var window = [Float](repeating: 0, count: size)
        for n in 0..<size { window[n] = Float(0.5 - 0.5 * cos(2 * Double.pi * Double(n) / Double(size - 1))) }
        var windowed = [Float](repeating: 0, count: size)
        var real = [Float](repeating: 0, count: half), imaginary = real, magnitude = real

        return (0..<edges.count - 1).map { i in
            let samples = mono(stems.music, start: stems.start, from: edges[i], to: edges[i + 1])
            var per = [Int: Double]()
            var at = 0
            while at + size < samples.count {
                samples.withUnsafeBufferPointer { source in
                    vDSP_vmul(source.baseAddress! + at, 1, window, 1, &windowed, 1, vDSP_Length(size))
                }
                real.withUnsafeMutableBufferPointer { r in
                    imaginary.withUnsafeMutableBufferPointer { im in
                        var split = DSPSplitComplex(realp: r.baseAddress!, imagp: im.baseAddress!)
                        windowed.withUnsafeBufferPointer { w in
                            w.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                                vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                            }
                        }
                        vDSP_fft_zrip(setup, &split, 1, 13, FFTDirection(FFT_FORWARD))
                        magnitude.withUnsafeMutableBufferPointer { m in
                            vDSP_zvabs(&split, 1, m.baseAddress!, 1, vDSP_Length(half))
                        }
                    }
                }
                for k in 1..<half where notes[k] >= 0 {
                    per[notes[k], default: 0] += Double(magnitude[k]) / 2 / Double(bins[notes[k]] ?? 1)
                }
                at += step
            }
            var result = [Float](repeating: 0, count: 12)
            for (note, value) in per { result[note % 12] += Float(value.squareRoot()) }
            return result
        }
    }

    /// The quietest half second of the music in each stretch, dB.
    static func quietest(_ stems: Stems, edges: [Double]) -> [Float] {
        guard edges.count > 1 else { return [] }
        let half = Int(VocalSplitter.rate / 2)
        return (0..<edges.count - 1).map { i in
            let samples = mono(stems.music, start: stems.start, from: edges[i], to: edges[i + 1])
            guard samples.count >= half else { return VocalSplitter.level(samples[...]) }
            return stride(from: 0, to: samples.count - half + 1, by: half)
                .map { VocalSplitter.level(samples[$0..<$0 + half]) }.min() ?? -99
        }
    }

    /// The voice heard where nobody sings but the music is loud, against the voice where someone sings.
    static func bleed(_ stems: Stems) -> Float {
        let levels = halfLevels(stems)
        return bleed(voice: levels.voice, music: levels.music)
    }

    /// The level of each whole half second of the voice and of the music.
    static func halfLevels(_ stems: Stems) -> (voice: [Float], music: [Float]) {
        let half = Int(VocalSplitter.rate / 2) * 2
        let count = min(stems.voice.count, stems.music.count) / half
        return ((0..<count).map { VocalSplitter.level(stems.voice[$0 * half..<($0 + 1) * half]) },
                (0..<count).map { VocalSplitter.level(stems.music[$0 * half..<($0 + 1) * half]) })
    }

    /// The same figure from half-second levels, those of the first `headSeconds`.
    static func bleed(voice allVoice: [Float], music allMusic: [Float]) -> Float {
        let count = min(allVoice.count, allMusic.count, Int(TrackAnalyzer.headSeconds * 2))
        guard count > 0 else { return -60 }
        let voice = Array(allVoice.prefix(count)), music = Array(allMusic.prefix(count))
        let sorted = voice.sorted()
        let gate = sorted[min(count - 1, count * 4 / 5)] - 12
        let middle = music.sorted()[count / 2]
        let singing = voice.filter { $0 > gate }.sorted()
        let leaking = voice.indices.filter { voice[$0] <= gate && music[$0] > middle }.map { voice[$0] }.sorted()
        guard leaking.count >= 6, !singing.isEmpty else { return -60 }
        return leaking[leaking.count / 2] - singing[singing.count / 2]
    }
}
