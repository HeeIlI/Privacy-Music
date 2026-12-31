import Foundation

/// The sound settings of one song at one moment of a transition. Neutral = untouched.
struct MixParams: Equatable, Sendable {
    var gain: Float = 1
    /// 0 = the filter is off.
    var highPass: Float = 0
    var lowPass: Float = 0
    /// Low shelf at 150 Hz, decibels (0 … −24).
    var bass: Float = 0
    /// How much of the sound goes into the echo, and how much is still heard directly.
    var echo: Float = 0
    var dry: Float = 1
    /// A bell at 1 kHz and a shelf above 6 kHz, decibels (0 … −24). No automatic plan sets them.
    var mid: Float = 0
    var high: Float = 0
    static let neutral = MixParams()

    func mixed(with other: MixParams, _ x: Float) -> MixParams {
        func lerp(_ a: Float, _ b: Float) -> Float { a + (b - a) * x }
        return MixParams(gain: lerp(gain, other.gain), highPass: lerp(highPass, other.highPass),
                         lowPass: lerp(lowPass, other.lowPass), bass: lerp(bass, other.bass),
                         echo: lerp(echo, other.echo), dry: lerp(dry, other.dry), mid: lerp(mid, other.mid),
                         high: lerp(high, other.high))
    }
}

/// Curves over the SONG's own time (seconds of the item), so they stay exact whatever the main thread does.
struct MixAutomation: Equatable, Sendable {
    struct Point: Equatable, Sendable {
        let time: Double
        let params: MixParams
    }
    /// Sorted by time; linear between neighbours, held before the first and after the last.
    let points: [Point]
    /// Seconds between echoes; 0 = no echo.
    var echoDelay: Double = 0

    /// Called on the audio thread: no allocation.
    func params(at time: Double) -> MixParams {
        guard let first = points.first, let last = points.last else { return .neutral }
        if time <= first.time { return first.params }
        if time >= last.time { return last.params }
        var i = 1
        while i < points.count - 1 && points[i].time < time { i += 1 }
        let a = points[i - 1], b = points[i]
        let x = b.time > a.time ? Float((time - a.time) / (b.time - a.time)) : 1
        return a.params.mixed(with: b.params, x)
    }

    /// `steps` points from `start` to `start + length`, shaped by `shape(x)` for x in 0…1.
    static func sampled(from start: Double, length: Double, steps: Int = 24,
                        _ shape: (Float) -> MixParams) -> [Point] {
        (0...steps).map { step in
            Point(time: start + length * Double(step) / Double(steps), params: shape(Float(step) / Float(steps)))
        }
    }
}

enum MixCurves {
    /// Both songs step back a little in the middle, so that their sum does not clip.
    static let headroom: Float = 0.2

    /// The equal-power level of one side of an overlap; it ends at exactly silent or exactly full.
    static func level(_ x: Float, rising: Bool) -> Float {
        if x <= 0 { return rising ? 0 : 1 }
        if x >= 1 { return rising ? 1 : 0 }
        let power = rising ? sin(x * .pi / 2) : cos(x * .pi / 2)
        return power * (1 - headroom * sin(x * .pi))
    }

    /// How loud the leaving song stays while its words are still sung, and how loud the coming one is under them.
    static let keptUnderWords: Float = 0.86, underWords: Float = 0.28

    /// One side of an overlap whose leaving song still sings until `hold` (0…1): the words stay whole, the coming
    /// song waits low under them, and only then the two change places.
    static func level(_ x: Float, rising: Bool, hold: Float) -> Float {
        guard hold > 0.05 else { return level(x, rising: rising) }
        if x <= 0 { return rising ? 0 : 1 }
        if x >= 1 { return rising ? 1 : 0 }
        let hold = min(hold, 0.95)
        if x < hold {
            return rising ? underWords * sin(x / hold * .pi / 2)
                : 1 - (1 - keptUnderWords) * min(1, x / (hold * 0.3))
        }
        let y = (x - hold) / (1 - hold)
        let room = 1 - headroom * sin(y * .pi)
        return rising ? (underWords + (1 - underWords) * sin(y * .pi / 2)) * room : keptUnderWords * cos(y * .pi / 2) * room
    }

    static func fade(from start: Double, length: Double, rising: Bool) -> [MixAutomation.Point] {
        MixAutomation.sampled(from: start, length: length) { MixParams(gain: level($0, rising: rising)) }
    }

    /// Equal-power overlap: the leaving song from `aExit`, the coming one from `bEntry`.
    static func soft(aExit: Double, length: Double, bEntry: Double = 0) -> (a: MixAutomation, b: MixAutomation) {
        (MixAutomation(points: fade(from: aExit, length: length, rising: false)),
         MixAutomation(points: fade(from: bEntry, length: length, rising: true)))
    }
}
