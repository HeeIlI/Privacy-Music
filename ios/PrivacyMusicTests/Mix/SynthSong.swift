import Foundation
@testable import PrivacyMusic

/// A song made of known parts, so that the analysis can be held against the truth.
struct SynthSong {
    static let rate = AudioFeatures.rate

    enum Part { case intro, verse, chorus, outro }
    enum Ending { case hard, fade, ring }

    var bpm = 120.0
    var parts: [(Part, Int)] = [(.intro, 4), (.verse, 8), (.chorus, 8), (.outro, 4)]
    /// 0…11: C…B.
    var key = 0
    var ending = Ending.hard
    /// Share of a half beat by which the off-beat hat is late.
    var swing = 0.0
    var noise: Float = 0
    var drums = true
    var silenceAfter = 0.0
    var gain: Float = 1
    /// The tempo grows evenly by this share over the song (a live take that speeds up).
    var ramp = 0.0
    /// Each beat lands up to this many seconds early or late.
    var jitter = 0.0
    /// Kick on one and three, snare on two and four, instead of a kick on every beat.
    var backbeat = false
    /// Semitones the last 32 bars are lifted by.
    var lift = 0

    struct Truth {
        var beats: [Double] = []
        var downbeats: [Double] = []
        /// Bar indices where a part begins.
        var boundaries: [Int] = []
        var voicedBars: Set<Int> = []
        var end = 0.0
    }

    func make() -> (samples: [Float], truth: Truth) {
        var truth = Truth()
        let beat = 60 / bpm
        var bars: [Part] = []
        for (part, count) in parts {
            truth.boundaries.append(bars.count)
            bars += Array(repeating: part, count: count)
        }
        let nominal = Double(bars.count) * 4 * beat
        /// Where a moment of the even song falls once the tempo ramps.
        func at(_ u: Double) -> Double { ramp == 0 ? u : nominal / ramp * log(1 + ramp * u / nominal) }
        let length = at(nominal)
        var shaky: UInt32 = 999
        func late() -> Double {
            guard jitter > 0 else { return 0 }
            shaky = shaky &* 1664525 &+ 1013904223
            return jitter * (Double(shaky >> 8) / Double(1 << 24) * 2 - 1)
        }
        let ringing = ending == .ring ? 2.0 : 0
        var samples = [Float](repeating: 0, count: Int((length + ringing + silenceAfter) * Self.rate))
        var random: UInt32 = 12345
        func chance() -> Float {
            random = random &* 1664525 &+ 1013904223
            return Float(random >> 8) / Float(1 << 24) * 2 - 1
        }
        func add(_ from: Double, _ seconds: Double, _ value: (Double) -> Float) {
            let first = Int(from * Self.rate)
            let count = Int(seconds * Self.rate)
            for i in 0..<count where first + i >= 0 && first + i < samples.count {
                samples[first + i] += value(Double(i) / Self.rate)
            }
        }
        func tone(_ frequency: Double, _ t: Double) -> Float { Float(sin(2 * Double.pi * frequency * t)) }
        // I – V – vi – IV, a chord a bar, so that bars can be told apart.
        let steps = [(0, false), (7, false), (9, true), (5, false)]
        for (index, part) in bars.enumerated() {
            let start = at(Double(index) * 4 * beat)
            let barSeconds = at(Double(index + 1) * 4 * beat) - start
            let (step, minor) = steps[index % 4]
            let root = 261.63 * pow(2, Double((key + step + (index >= bars.count - 32 ? lift : 0)) % 12) / 12)
            let loud: Float = part == .chorus ? 1.5 : part == .verse ? 1 : 0.6
            for note in [0, minor ? 3 : 4, 7] {
                let frequency = root * pow(2, Double(note) / 12)
                add(start, barSeconds) { t in 0.05 * loud * tone(frequency, t) * Float(min(1, t / 0.02)) }
            }
            if part == .verse || part == .chorus {
                truth.voicedBars.insert(index)
                add(start, barSeconds) { t in
                    let vibrato = 12 * sin(2 * Double.pi * 5.5 * t)
                    let envelope = Float(min(1, t / 0.05) * min(1, (barSeconds - t) / 0.05))
                    return 0.04 * loud * envelope * (tone(420 + vibrato / 10, t) + 0.6 * tone(1100, t) + 0.3 * tone(2400, t))
                }
            }
            for b in 0..<4 {
                let time = max(0, at(Double(index * 4 + b) * beat) + late())
                truth.beats.append(time)
                if b == 0 { truth.downbeats.append(time) }
                guard drums else { continue }
                let accent: Float = b == 0 ? 1.15 : 1
                if backbeat && b % 2 == 1 {
                    add(time, 0.12) { t in 0.3 * loud * chance() * Float(exp(-t / 0.04)) }
                } else {
                    add(time, 0.08) { t in 0.45 * loud * accent * tone(60, t) * Float(exp(-t / 0.03)) }
                }
                let bass = root / 4
                add(time, beat * 0.8) { t in
                    0.15 * loud * tone(bass, t) * Float(min(1, t / 0.005) * max(0, 1 - t / (beat * 0.8)))
                }
                add(time + beat / 2 * (1 + swing), 0.03) { t in 0.08 * chance() * Float(exp(-t / 0.008)) }
            }
        }
        if ending == .ring {
            let root = 261.63 * pow(2, Double(key % 12) / 12)
            add(length, 2) { t in 0.15 * tone(root, t) * Float(exp(-t / 0.6)) }
        }
        if ending == .fade {
            let first = Int(max(0, length - 8) * Self.rate), last = Int(length * Self.rate)
            for i in first..<min(last, samples.count) {
                samples[i] *= pow(10, -2 * Float(i - first) / Float(last - first))
            }
        }
        if noise > 0 {
            for i in 0..<Int(length * Self.rate) where i < samples.count { samples[i] += noise * chance() }
        }
        // Peaks at −1 dB, as a mastered record's do; `gain` then makes one record louder or quieter than another.
        let peak = samples.reduce(0) { max($0, abs($1)) }
        if peak > 0 { for i in samples.indices { samples[i] *= 0.89 / peak * gain } }
        truth.end = length + ringing
        return (samples, truth)
    }
}
