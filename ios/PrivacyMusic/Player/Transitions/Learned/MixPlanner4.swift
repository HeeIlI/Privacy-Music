import Foundation

enum MixStyle4: String, Sendable { case beatMix, voiceOverBeat, acapella, echo }

struct MixPlan4: Equatable, Sendable {
    var style: MixStyle4
    /// Seconds of the files: A's window, and where B is entered.
    var aStart: Double
    var aEnd: Double
    var bEntry: Double
    /// B against A, −9…+2.
    var gainDb: Float
    /// The length of a bar of A and of B.
    var bar: Double
    var barB: Double
    /// Beat maps. For beatMix and voiceOverBeat A's beats (out) against B's (in); for acapella B's beats (out)
    /// against A's (in). Empty for echo.
    var mapOut: [Double]
    var mapIn: [Double]
    var voiceA: Float
    var voiceB: Float
    var score: Float
    var diff: Double
    var reason: String
}

/// PLAN-ios-mix4: where, how long and how, from the learned maps (a port of `after` in plans/mix4-sim/mix.py).
enum MixPlanner4 {
    /// A bar "sings" when its voice is within this of the song's voice level.
    static let sing: Float = -12

    /// What both ways of laying beats need to know of the pair.
    private struct Pair {
        var a: TrackMap
        var b: TrackMap
        /// A's bars of its end and B's of its start, with their voice.
        var tail: [Double]
        var va: [Float]
        var head: [Double]
        var vb: [Float]
        var loud: [Bool]
        var plain: Double
        var ratio: Double
        var diff: Double
        var bar: Double
        var barB: Double
        var gain: Float
        var keysAgree: Bool
    }

    /// nil: this pair goes the old way.
    static func plan(a: TrackMap, b: TrackMap, context: MixContext = MixContext()) -> MixPlan4? {
        guard a.source == "model", b.source == "model", !context.sameAlbum, !context.repeatOne, !context.airPlay,
              a.beats.count >= 2, b.beats.count >= 2, !a.voiceTail.isEmpty, !b.voiceHead.isEmpty,
              b.levelHead.count == b.voiceHead.count, a.tailFirstBar + a.voiceTail.count <= a.bars.count,
              b.voiceHead.count <= b.bars.count else { return nil }
        let exit = Array(a.beats.suffix(33))
        let entry = b.beats.count >= 49 ? Array(b.beats[16..<49]) : Array(b.beats.prefix(33))
        let slopeA = BeatLine.slope(exit), slopeB = BeatLine.slope(entry)
        guard slopeA > 0, slopeB > 0 else { return nil }
        let ta = 60 / slopeA, tb = 60 / slopeB
        let plain = ta / tb
        let ratio = [plain, plain * 2, plain / 2].min { abs(log($0)) < abs(log($1)) } ?? plain
        let diff = exp(abs(log(ratio))) - 1
        let sure = min(BeatLine.steady(exit), BeatLine.steady(entry))

        var tail: [Double] = [], va: [Float] = []
        for (k, level) in a.voiceTail.enumerated() {
            let start = a.bars[a.tailFirstBar + k].start
            guard start <= a.lastSound + 0.1 else { break }
            tail.append(start)
            va.append(level)
        }
        var head: [Double] = [], vb: [Float] = [], loud: [Bool] = []
        for (j, level) in b.voiceHead.enumerated() {
            let start = b.bars[j].start
            guard start >= b.firstSound - 0.05 else { continue }
            guard start <= b.firstSound + 60 else { break }
            head.append(start)
            vb.append(level)
            loud.append(b.levelHead[j] >= b.bodyLevel - 6)
        }
        guard !tail.isEmpty, !head.isEmpty else { return nil }
        var keysAgree = true
        if let leaving = a.keyOut ?? a.key, let coming = b.keyIn ?? b.key { keysAgree = Camelot.compatible(leaving, coming) }
        let pair = Pair(a: a, b: b, tail: tail, va: va, head: head, vb: vb, loud: loud, plain: plain, ratio: ratio,
                        diff: diff, bar: 240 / ta, barB: 240 / tb, gain: max(-9, min(2, a.loudness - b.loudness)),
                        keysAgree: keysAgree)
        if diff <= 0.08 && sure >= 0.8 && tail.count >= 10 && head.count >= 10 {
            return beatLaid(pair) ?? echo(pair, reason: "beatsApart")
        }
        if diff <= 0.15 && sure >= 0.8 && tail.count >= 6 && head.count >= 6, let found = acapella(pair) { return found }
        return echo(pair, reason: diff > 0.15 ? "tempo" : "other")
    }

    /// 8 bars of A over B's beat, B's beats pulled onto A's.
    private static func beatLaid(_ p: Pair) -> MixPlan4? {
        var best: (score: Double, i: Int, j: Int, voiceA: Double, voiceB: Double)?
        for i in 8..<p.tail.count {
            let window = Array(p.va[(i - 8)..<i])
            for j in 0..<max(0, min(p.head.count - 9, 16)) where p.loud[j] {
                let coming = p.vb[j..<(j + 8)]
                let late = share(window[4...])
                let voiceB = share(coming)
                var score = 2 * late - 3 * voiceB
                score += j + 8 < p.vb.count && p.vb[j + 8] > sing ? 1 : 0
                score += 0.5 * Double(i - 8) / Double(max(1, p.tail.count - 8))
                score -= 0.1 * Double(j)
                if best == nil || score > best!.score { best = (score, i, j, late, voiceB) }
            }
        }
        let found = best ?? (0, p.tail.count - 1, 0, 0, 1)
        var style: MixStyle4 = found.voiceA >= 0.5 && found.voiceB == 0 ? .voiceOverBeat : .beatMix
        if style == .voiceOverBeat && !p.keysAgree { style = .beatMix }
        let aStart = p.tail[found.i - 8], aEnd = p.tail[found.i], bEntry = p.head[found.j]
        let out = p.a.beats.filter { $0 >= aStart - 0.02 && $0 <= aEnd + 0.02 }
        var into = p.b.beats.filter { $0 >= bEntry - 0.02 }
        if p.ratio > p.plain * 1.5 { into = doubled(into) }
        if p.ratio < p.plain / 1.5 { into = halved(into) }
        let count = min(out.count, into.count)
        guard count >= 8, even(Array(out.prefix(count)), Array(into.prefix(count))) else { return nil }
        return MixPlan4(style: style, aStart: aStart, aEnd: aEnd, bEntry: bEntry, gainDb: p.gain, bar: p.bar,
                        barB: p.barB, mapOut: Array(out.prefix(count)), mapIn: Array(into.prefix(count)),
                        voiceA: Float(found.voiceA), voiceB: Float(found.voiceB), score: Float(found.score),
                        diff: p.diff, reason: "bars8")
    }

    /// 8…15 %: A's last sung phrase, stretched onto B's own beat, over B's music; B plays at its own tempo.
    private static func acapella(_ p: Pair) -> MixPlan4? {
        guard p.keysAgree else { return nil }
        var best: (score: Double, i: Int, j: Int, voiceA: Double, voiceB: Double)?
        for i in 4..<p.tail.count {
            let window = p.va[(i - 4)..<i]
            let ends = i < p.va.count ? p.va[i] <= sing : true
            for j in 0..<max(0, min(p.head.count - 5, 16)) where p.loud[j] {
                let coming = p.vb[j..<(j + 4)]
                var score = 2 * share(window) - 3 * share(coming) + (ends ? 0.7 : 0)
                score += 0.5 * Double(i - 4) / Double(max(1, p.tail.count - 4))
                score -= 0.1 * Double(j)
                if best == nil || score > best!.score { best = (score, i, j, share(window), share(coming)) }
            }
        }
        guard let found = best, found.voiceA >= 0.5, found.voiceB == 0 else { return nil }
        let aStart = p.tail[found.i - 4], aEnd = p.tail[found.i], bEntry = p.head[found.j]
        var leaving = p.a.beats.filter { $0 >= aStart - 0.02 && $0 <= aEnd + 0.02 }
        let coming = p.b.beats.filter { $0 >= bEntry - 0.02 }
        if p.ratio > p.plain * 1.5 { leaving = doubled(leaving) }
        if p.ratio < p.plain / 1.5 { leaving = halved(leaving) }
        let count = min(leaving.count, coming.count)
        guard count >= 8, even(Array(coming.prefix(count)), Array(leaving.prefix(count))) else { return nil }
        return MixPlan4(style: .acapella, aStart: aStart, aEnd: aEnd, bEntry: bEntry, gainDb: p.gain, bar: p.bar,
                        barB: p.barB, mapOut: Array(coming.prefix(count)), mapIn: Array(leaving.prefix(count)),
                        voiceA: Float(found.voiceA), voiceB: Float(found.voiceB), score: Float(found.score),
                        diff: p.diff, reason: "bars4")
    }

    /// The tempos are too far apart: A echoes out at the end of a phrase, B comes in on its "one".
    private static func echo(_ p: Pair, reason: String) -> MixPlan4? {
        let beat = p.bar / 4
        var aEnd = p.a.barTimes.last { $0 <= p.a.lastSound + beat } ?? p.a.lastSound
        // Where A's voice has stopped, within its last 8 bars.
        let candidates = p.tail.indices.filter { p.tail[$0] <= aEnd }
        if let x = candidates.suffix(8).last(where: { $0 >= 1 && p.va[$0 - 1] <= sing }) { aEnd = p.tail[x] }
        let bEntry = (0..<min(p.loud.count, 18)).first { p.loud[$0] }.map { p.head[$0] } ?? p.head[0]
        guard aEnd - beat > 0 else { return nil }
        return MixPlan4(style: .echo, aStart: aEnd - beat, aEnd: aEnd, bEntry: bEntry, gainDb: p.gain, bar: p.bar,
                        barB: p.barB, mapOut: [], mapIn: [], voiceA: 0, voiceB: 0, score: 0, diff: p.diff, reason: reason)
    }

    private static func share(_ levels: ArraySlice<Float>) -> Double {
        levels.isEmpty ? 0 : Double(levels.filter { $0 > sing }.count) / Double(levels.count)
    }

    private static func doubled(_ beats: [Double]) -> [Double] {
        (beats + zip(beats, beats.dropFirst()).map { ($0 + $1) / 2 }).sorted()
    }

    private static func halved(_ beats: [Double]) -> [Double] {
        stride(from: 0, to: beats.count, by: 2).map { beats[$0] }
    }

    /// Whether the two grids are one tempo apart from each other: what is left of B's beats after the best constant
    /// stretch onto A's, in seconds of A, is small. A skipped or doubled beat on one side shows here.
    static func even(_ out: [Double], _ into: [Double]) -> Bool {
        let count = min(out.count, into.count)
        guard count >= 4 else { return false }
        let meanOut = out.prefix(count).reduce(0, +) / Double(count)
        let meanIn = into.prefix(count).reduce(0, +) / Double(count)
        var over = 0.0, under = 0.0
        for k in 0..<count {
            over += (out[k] - meanOut) * (into[k] - meanIn)
            under += (out[k] - meanOut) * (out[k] - meanOut)
        }
        guard under > 0, over > 0 else { return false }
        let rate = over / under
        let apart = (0..<count).map { abs(into[$0] - meanIn - rate * (out[$0] - meanOut)) / rate }.sorted()
        return apart[count / 2] <= 0.012 && apart[count - 1] <= 0.045
    }
}
