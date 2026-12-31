import Foundation

/// What the curves of one transition are drawn from.
struct MixShape: Equatable, Sendable {
    var style: MixStyle
    var aStart: Double
    var aEnd: Double
    var bEntry: Double
    var aRate: Double
    var bRate: Double
    var beat: Double
    /// The downbeat of the bass exchange, on A's clock.
    var swap: Double?
    var bGainDb: Float
    /// `.soft`: where the leaving song's words end, on its clock; it is not faded before that. nil: no words there.
    var hold: Double? = nil
}

/// PLAN-ios-mix2 B3. Both songs' curves run over their own time.
enum MixCurves2 {
    static func make(_ shape: MixShape) -> (a: MixAutomation, b: MixAutomation) {
        let start = shape.aStart, end = shape.aEnd, beat = shape.beat
        let length = max(0.02, end - start)
        let bar = beat * 4
        let swap = shape.swap ?? start + length / 2
        let level = pow(10, shape.bGainDb / 20)
        func ramp(_ t: Double, _ from: Double, _ to: Double) -> Float {
            Float(max(0, min(1, (t - from) / max(1e-6, to - from))))
        }
        func lerp(_ x: Float, _ a: Float, _ b: Float) -> Float { a + (b - a) * x }
        /// A touch more room in the middle of the plain overlap: B leads there, and two full records clipped.
        func duck(_ x: Float) -> Float { 1 - 0.06 * sin(x * .pi) }
        /// Where the coming song is when the leaving one is at `t`.
        func coming(_ t: Double, from: Double) -> Double { shape.bEntry + (t - from) * shape.bRate / shape.aRate }
        /// Points on A's clock: an even grid plus the moments where a curve turns.
        func times(_ from: Double, _ to: Double, _ corners: [Double]) -> [Double] {
            let grid = (0...48).map { from + (to - from) * Double($0) / 48 }
            var all = (grid + corners.filter { $0 >= from && $0 <= to }).sorted()
            all = all.enumerated().filter { $0.offset == 0 || $0.element - all[$0.offset - 1] > 0.001 }.map(\.element)
            return all
        }
        func curve(_ from: Double, _ to: Double, corners: [Double], lead: Bool, _ value: (Double) -> MixParams)
            -> [MixAutomation.Point] {
            var points = times(from, to, corners).map { MixAutomation.Point(time: $0, params: value($0)) }
            // Untouched up to here: a filter's first cutoff must not be held over the whole song before it.
            if lead { points.insert(.init(time: from - 0.002, params: .neutral), at: 0) }
            return points
        }
        /// The coming song's curve, drawn on A's clock and moved to its own.
        func incoming(_ points: [MixAutomation.Point], from: Double) -> [MixAutomation.Point] {
            var moved = points.map { MixAutomation.Point(time: coming($0.time, from: from), params: $0.params) }
            // Before its entry the coming song is untouched: the first point would otherwise be held, silent.
            if let first = moved.first { moved.insert(.init(time: first.time - 0.002, params: .neutral), at: 0) }
            // Back to its own level over eight bars after the transition.
            if var last = moved.last, shape.bGainDb != 0 {
                last = .init(time: last.time + 8 * bar * shape.bRate, params: .neutral)
                moved.append(last)
            }
            return moved
        }
        let corners = [shape.hold ?? swap, swap, swap + beat, end - bar, end - 2 * bar, end - beat]

        switch shape.style {
        case .beatMix:
            let a = curve(start, end, corners: corners, lead: true) { t in
                let x = ramp(t, start + length / 2, end)
                return MixParams(gain: x >= 1 ? 0 : cos(x * .pi / 2), bass: -24 * ramp(t, swap, swap + beat))
            }
            let b = curve(start, end, corners: corners, lead: false) { t in
                let x = ramp(t, start, start + length / 2)
                return MixParams(gain: sin(x * .pi / 2) * level, bass: -24 * (1 - ramp(t, swap, swap + beat)))
            }
            return (MixAutomation(points: a), MixAutomation(points: incoming(b, from: start)))

        case .rise:
            let a = curve(start, end, corners: corners, lead: true) { t in
                let sweep = ramp(t, end - 2 * bar, end)
                return MixParams(gain: 1 - ramp(t, end - bar, end), highPass: sweep > 0 ? 20 * pow(20, sweep) : 0)
            }
            let b = curve(start, end, corners: corners + [end - 0.01], lead: false) { t in
                let x = ramp(t, start, end)
                let full = t >= end - 0.001
                return MixParams(gain: lerp(x, 0.5, 1) * level, highPass: full ? 0 : 800 * pow(0.025, x),
                                 bass: full ? 0 : -24)
            }
            return (MixAutomation(points: a), MixAutomation(points: incoming(b, from: start)))

        case .filterDown, .soft:
            let filtered = shape.style == .filterDown
            let hold = filtered ? 0 : shape.hold.map { ramp($0, start, end) } ?? 0
            let a = curve(start, end, corners: corners, lead: true) { t in
                let x = ramp(t, start, end)
                if !filtered {
                    // Two songs at nearly their own level: one bass at a time.
                    return MixParams(gain: MixCurves.level(x, rising: false, hold: hold) * duck(x),
                                     bass: hold > 0.05 ? -24 * ramp(t, swap, swap + beat) : 0)
                }
                return MixParams(gain: 1 - ramp(t, max(start, end - bar), end),
                                 lowPass: 18000 * pow(300.0 / 18000, x), bass: -24 * ramp(t, swap, swap + beat))
            }
            let b = curve(start, end, corners: corners, lead: false) { t in
                let x = ramp(t, start, end)
                let held: Float = filtered ? -24 : -12
                // A little ahead of the fade-out, so that B is at half its level 3 s into the safe 8.
                // Under words it waits for them instead.
                let rise = hold > 0.05 ? MixCurves.level(x, rising: true, hold: hold)
                    : MixCurves.level(min(1, x * 1.25), rising: true)
                return MixParams(gain: rise * level * (filtered ? 1 : duck(x)),
                                 bass: held * (1 - ramp(t, swap, swap + beat)))
            }
            return (MixAutomation(points: a), MixAutomation(points: incoming(b, from: start)))

        case .echo, .cut:
            let echoing = shape.style == .echo
            // The repeats sit under the coming song, not on top of it.
            let send: Float = 0.6
            let cut = echoing ? end - beat : end
            var a = [MixAutomation.Point(time: cut - 0.012, params: .neutral),
                     MixAutomation.Point(time: cut - 0.002, params: MixParams(echo: send))]
            if echoing {
                a += [.init(time: end - 0.002, params: MixParams(echo: send, dry: 0)),
                      .init(time: end, params: MixParams(echo: 0, dry: 0))]
            } else {
                a = [.init(time: end - beat, params: .neutral), .init(time: end - beat + 0.01, params: MixParams(echo: send)),
                     .init(time: end, params: MixParams(echo: send)), .init(time: end + 0.02, params: MixParams(echo: 0, dry: 0))]
            }
            var out = MixAutomation(points: a)
            // ⅜ of a bar for slow songs, a beat otherwise.
            out.echoDelay = 60 / beat < 90 ? beat * 1.5 : beat
            // B comes in a hair under its level and is there a bar later: the echo's tail is still sounding.
            let b = [MixAutomation.Point(time: end, params: MixParams(gain: 0)),
                     MixAutomation.Point(time: end + 0.01, params: MixParams(gain: 0.92 * level)),
                     MixAutomation.Point(time: end + bar, params: MixParams(gain: level))]
            return (out, MixAutomation(points: incoming(b, from: end)))
        }
    }
}
