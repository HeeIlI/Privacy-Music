import AVFoundation
@testable import PrivacyMusic

/// A transition rendered as the phone would play it: each song through its own `MixProcessor` over its own time,
/// then both laid on the leaving song's clock. A changed tempo is plain resampling here (the pitch moves with it,
/// which the measurements do not mind).
struct MixRender {
    var a: [Float]
    var b: [Float]
    var mix: [Float]

    static let rate = SynthSong.rate

    static func make(a: [Float], b: [Float], plan: MixPlan2) -> MixRender {
        let rate = Self.rate
        let outA = through(plan.a, a)
        let outB = through(plan.b, b)
        let length = max(a.count, Int((plan.aEnd + 12) * rate))
        var left = [Float](repeating: 0, count: length), right = left
        for i in 0..<length {
            let t = Double(i) / rate
            // Where each song is at clock time t.
            let itemA = t < plan.aStart ? t : plan.aStart + (t - plan.aStart) * plan.aRate
            left[i] = sample(outA, itemA * rate)
            if t >= plan.bStart { right[i] = sample(outB, (plan.bEntry + (t - plan.bStart) * plan.bRate) * rate) }
        }
        return MixRender(a: left, b: right, mix: zip(left, right).map(+))
    }

    private static func sample(_ values: [Float], _ at: Double) -> Float {
        let i = Int(at)
        guard i >= 0, i + 1 < values.count else { return 0 }
        let f = Float(at - Double(i))
        return values[i] * (1 - f) + values[i + 1] * f
    }

    private static func through(_ automation: MixAutomation, _ samples: [Float]) -> [Float] {
        let processor = MixProcessor()
        processor.prepare(rate: rate)
        processor.arm(automation)
        var result = samples + [Float](repeating: 0, count: Int(rate * 8))
        let total = result.count, block = 1024
        result.withUnsafeMutableBufferPointer { data in
            var start = 0
            while start < total {
                let count = min(block, total - start)
                var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                    mNumberChannels: 1, mDataByteSize: UInt32(count * MemoryLayout<Float>.size),
                    mData: UnsafeMutableRawPointer(data.baseAddress! + start)))
                withUnsafeMutablePointer(to: &list) {
                    processor.process(UnsafeMutableAudioBufferListPointer($0), frames: count, rate: rate,
                                      itemTime: Double(start) / rate)
                }
                start += count
            }
        }
        return result
    }
}

/// PLAN-ios-mix2 T4.
enum MixMetrics {
    static let step = 0.05

    /// Levels of 50 ms blocks, decibels.
    static func levels(_ samples: [Float]) -> [Float] {
        let size = Int(MixRender.rate * step)
        return stride(from: 0, to: samples.count - size, by: size).map { start in
            let energy = samples[start..<(start + size)].reduce(0) { $0 + $1 * $1 } / Float(size)
            return 10 * log10(max(energy, 1e-10))
        }
    }

    static func typical(_ levels: [Float]) -> Float {
        let heard = levels.filter { $0 > -60 }.sorted()
        return heard.isEmpty ? -100 : heard[heard.count / 2]
    }

    static func index(_ time: Double, _ count: Int) -> Int { max(0, min(count, Int(time / step))) }

    /// M1: seconds in which both songs are within 20 dB of their own usual level.
    static func overlap(_ render: MixRender, from: Double, to: Double, usualA: Float, usualB: Float) -> Double {
        let a = levels(render.a), b = levels(render.b)
        let range = index(from, a.count)..<index(to, a.count)
        return Double(range.filter { a[$0] > usualA - 20 && b[$0] > usualB - 20 }.count) * step
    }

    /// M1 for a cut or an echo: the longest moment with A gone and B not yet there.
    static func hole(_ render: MixRender, from: Double, to: Double, usualA: Float, usualB: Float) -> Double {
        let a = levels(render.a), b = levels(render.b)
        var longest = 0, run = 0
        for i in index(from, a.count)..<index(to, a.count) {
            run = a[i] < usualA - 30 && b[i] <= usualB - 20 ? run + 1 : 0
            longest = max(longest, run)
        }
        return Double(longest) * step
    }

    /// M2: how far the quietest moment of the transition lies under the usual level around it.
    static func dip(_ render: MixRender, from: Double, to: Double) -> Float {
        let mix = levels(render.mix)
        let around = typical(Array(mix[index(from - 10, mix.count)..<index(to + 10, mix.count)]))
        // A tenth of a second, so that the gap between two drum hits is not a hole.
        let inside = index(from, mix.count)..<max(index(from, mix.count), index(to, mix.count) - 10)
        let quietest = inside.map { i in mix[i..<(i + 10)].max() ?? -100 }.min() ?? -100
        return around - quietest
    }

    static func peak(_ samples: [Float]) -> Float { 20 * log10(max(samples.map(abs).max() ?? 0, 1e-6)) }

    /// M5: the longest stretch, seconds, in which both songs have their low end.
    static func twoBasses(_ render: MixRender, from: Double, to: Double) -> Double {
        // Four poles at 150 Hz: what is left is the low end (one pole alone lets too much of the top through).
        func low(_ samples: [Float]) -> [Float] {
            var state: [Float] = [0, 0, 0, 0]
            return levels(samples.map { x -> Float in
                var value = x
                for i in 0..<4 {
                    state[i] += 0.082 * (value - state[i])
                    value = state[i]
                }
                return value
            })
        }
        let a = low(render.a), b = low(render.b)
        let usualA = typical(a), usualB = typical(b)
        var longest = 0, run = 0
        for i in index(from, a.count)..<index(to, a.count) {
            run = a[i] > usualA - 12 && b[i] > usualB - 12 ? run + 1 : 0
            longest = max(longest, run)
        }
        return Double(longest) * step
    }
}
