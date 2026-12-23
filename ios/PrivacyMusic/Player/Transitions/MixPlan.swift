import Foundation

enum MixStyle: String, Sendable { case soft, beatMix, cut, rise, echo, filterDown }

/// One decided transition. Times of `a` are seconds of the leaving song, of `b` of the coming one.
struct MixPlan: Equatable, Sendable {
    let style: MixStyle
    /// Where in the leaving song the first curve begins, and where the coming song starts to sound.
    let begin: Double
    let start: Double
    /// Where in the coming song it starts.
    let bEntry: Double
    /// How long the leaving song plays on after `start`.
    let tail: Double
    let a: MixAutomation
    let b: MixAutomation

    /// The plain equal-power overlap at the end of the song: the answer whenever anything is in doubt.
    static func soft(length: Double, seconds: Double) -> MixPlan {
        let exit = length - seconds
        let curves = MixCurves.soft(aExit: exit, length: seconds)
        return MixPlan(style: .soft, begin: exit, start: exit, bEntry: 0, tail: seconds, a: curves.a, b: curves.b)
    }
}

/// Picks a style for a pair from what both songs sound like. An effect that might not fit is never chosen.
enum MixChooser {
    /// `length`: where the leaving song ends; `seconds`: the chosen overlap; `recent`: the last styles used.
    static func choose(a: MixZone, b: MixZone, length: Double, seconds: Double, recent: [MixStyle]) -> MixPlan {
        let end = min(length, a.lastSound)
        // A file that goes quiet long before its end is left to the ordinary overlap at the end.
        guard end > length - 15, b.firstSound < 15 else { return .soft(length: length, seconds: seconds) }
        let entry = max(0, b.firstSound - 0.02)
        let difference = b.level - a.level
        // Two twice in a row is enough: then the plain one.
        func fresh(_ style: MixStyle) -> Bool { !(recent.count >= 2 && recent.suffix(2).allSatisfy { $0 == style }) }
        let beat = a.confidence >= 0.5 ? a.period : 0

        if let plan = beatMix(a: a, b: b, end: end), fresh(.beatMix) { return plan }

        if a.abruptEnd, b.abruptStart, a.confidence >= 0.8, b.confidence >= 0.8, a.voice != nil, fresh(.cut) {
            let out = MixAutomation(points: [.init(time: end - 0.015, params: .neutral),
                                             .init(time: end, params: MixParams(gain: 0))])
            let into = MixAutomation(points: [.init(time: entry, params: MixParams(gain: 0)),
                                              .init(time: entry + 0.015, params: .neutral)])
            return MixPlan(style: .cut, begin: end - 0.015, start: end, bEntry: entry, tail: 0.1, a: out, b: into)
        }

        if difference >= 4, beat > 0, fresh(.rise) {
            let size = min(8, max(3, beat * 8))
            let stop = a.onBeat(end - 0.05)
            let from = stop - size
            if from > 0, stop <= end, !a.sings(from...stop) {
                // Untouched up to the sweep: its first cutoff must not be held over the whole song before it.
                var points = [MixAutomation.Point(time: from - 0.001, params: .neutral)]
                points += MixAutomation.sampled(from: from, length: size - 0.02) {
                    MixParams(gain: 1 + 0.12 * $0, highPass: 20 * pow(60, $0))
                }
                points.append(.init(time: stop, params: MixParams(gain: 0, highPass: 1200)))
                let into = MixAutomation(points: [.init(time: entry, params: MixParams(gain: 0)),
                                                  .init(time: entry + 0.02, params: .neutral)])
                return MixPlan(style: .rise, begin: from, start: stop, bEntry: entry, tail: 0.1,
                               a: MixAutomation(points: points), b: into)
            }
        }

        if difference <= -4, beat > 0, fresh(.echo) {
            let size = min(5, max(2, beat * 8))
            let cut = a.onBeat(end - size)
            let delay = beat < 0.43 ? beat * 2 : beat
            if cut - beat > 0, cut < end - 1, !a.sings((cut - beat)...end) {
                var out = MixAutomation(points: [
                    .init(time: cut - beat - 0.01, params: .neutral),
                    .init(time: cut - beat, params: MixParams(echo: 1)),
                    .init(time: cut - 0.02, params: MixParams(echo: 1)),
                    .init(time: cut, params: MixParams(echo: 0, dry: 0)),
                    .init(time: end, params: MixParams(gain: 0, echo: 0, dry: 0)),
                ])
                out.echoDelay = delay
                let into = MixAutomation(points: MixCurves.fade(from: entry, length: end - cut, rising: true))
                return MixPlan(style: .echo, begin: cut - beat, start: cut, bEntry: entry, tail: end - cut,
                               a: out, b: into)
            }
        }

        if a.fade == 0, fresh(.filterDown) {
            let size = min(8, max(4, beat > 0 ? beat * 16 : seconds))
            let from = a.onBeat(end - size)
            if from > 0, from < end - 3, !a.sings(from...end) {
                let actual = end - from
                // A cutoff of 0 means "off": the sweep must start from the top, never slide up from zero.
                var sweep = [MixAutomation.Point(time: from - 0.001, params: .neutral)]
                sweep += MixAutomation.sampled(from: from, length: actual) { x in
                    MixParams(gain: x < 0.75 ? 1 : (1 - x) * 4, lowPass: 20000 * pow(0.015, x))
                }
                let out = MixAutomation(points: sweep)
                let into = MixAutomation(points: MixCurves.fade(from: entry, length: actual / 2, rising: true))
                return MixPlan(style: .filterDown, begin: from, start: from + actual / 2, bEntry: entry,
                               tail: actual / 2, a: out, b: into)
            }
        }

        // A song that fades out by itself is overlapped for as long as it fades.
        let size = a.fade >= 2 ? min(12, max(3, a.fade)) : seconds
        let exit = max(0, end - size)
        let curves = MixCurves.soft(aExit: exit, length: end - exit, bEntry: entry)
        return MixPlan(style: .soft, begin: exit, start: exit, bEntry: entry, tail: end - exit,
                       a: curves.a, b: curves.b)
    }

    /// Both beats together for sixteen beats, the bass handed over in the middle. Only when both songs keep a
    /// steady beat of the same speed and nobody sings in either stretch.
    private static func beatMix(a: MixZone, b: MixZone, end: Double) -> MixPlan? {
        guard a.confidence >= 0.8, b.confidence >= 0.8, a.period > 0, b.period > 0,
              abs(a.period - b.period) / a.period <= 0.005 else { return nil }
        let size = a.period * 16
        let from = a.onBeat(end - size - 0.05)
        let entry = b.beat + max(0, ((b.firstSound - b.beat) / b.period).rounded(.up)) * b.period
        guard size >= 6, size <= 16, from > 0, from + size <= end + 0.02, entry >= 0,
              !a.sings(from...(from + size)), !b.sings(entry...(entry + size)) else { return nil }
        let swap = size / 2, one = a.period
        var out = MixAutomation.sampled(from: from, length: swap) { _ in MixParams() }
        out.append(.init(time: from + swap + one, params: MixParams(gain: 0.75, bass: -24)))
        out.append(.init(time: from + size, params: MixParams(gain: 0, bass: -24)))
        var into = MixAutomation.sampled(from: entry, length: size / 4) {
            MixParams(gain: 0.7 * sin($0 * .pi / 2), bass: -24)
        }
        into.append(.init(time: entry + swap, params: MixParams(gain: 0.7, bass: -24)))
        into.append(.init(time: entry + swap + one, params: MixParams(gain: 0.85)))
        into.append(.init(time: entry + size, params: .neutral))
        return MixPlan(style: .beatMix, begin: from, start: from, bEntry: entry, tail: size,
                       a: MixAutomation(points: out), b: MixAutomation(points: into))
    }
}
