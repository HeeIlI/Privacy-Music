import Foundation

/// The sound settings of one song at one moment of a transition. Neutral = untouched.
struct MixParams: Equatable, Sendable {
    var gain: Float = 1
    static let neutral = MixParams()
}

/// Curves over the SONG's own time (seconds of the item), so they stay exact whatever the main thread does.
struct MixAutomation: Equatable, Sendable {
    struct Point: Equatable, Sendable {
        let time: Double
        let params: MixParams
    }
    /// Sorted by time; linear between neighbours, held before the first and after the last.
    let points: [Point]

    /// Called on the audio thread: no allocation.
    func params(at time: Double) -> MixParams {
        guard let first = points.first, let last = points.last else { return .neutral }
        if time <= first.time { return first.params }
        if time >= last.time { return last.params }
        var i = 1
        while i < points.count - 1 && points[i].time < time { i += 1 }
        let a = points[i - 1], b = points[i]
        let x = b.time > a.time ? Float((time - a.time) / (b.time - a.time)) : 1
        return MixParams(gain: a.params.gain + (b.params.gain - a.params.gain) * x)
    }
}

enum MixCurves {
    /// Both songs step back a little in the middle, so that their sum does not clip.
    static let headroom: Float = 0.2
    private static let steps = 24

    /// Equal-power overlap: the leaving song from `aExit`, the coming one from its own start.
    static func soft(aExit: Double, length: Double) -> (a: MixAutomation, b: MixAutomation) {
        func curve(from start: Double, rising: Bool) -> MixAutomation {
            MixAutomation(points: (0...steps).map { step in
                let x = Float(step) / Float(steps)
                let power = rising ? sin(x * .pi / 2) : cos(x * .pi / 2)
                // The room for the other song is taken only while both are heard: the coming song ends at full level.
                let room = 1 - headroom * sin(x * .pi)
                let gain = step == steps ? (rising ? 1 : 0) : power * room
                return .init(time: start + length * Double(step) / Double(steps), params: MixParams(gain: gain))
            })
        }
        return (curve(from: aExit, rising: false), curve(from: 0, rising: true))
    }
}
