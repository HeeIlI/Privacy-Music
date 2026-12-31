import Foundation

enum MixStyle4: String, Sendable { case mashupWords, mashupMusic, voiceOverBeat, beatMix, acapella, soft }

struct MixPlan4: Equatable, Sendable {
    var style: MixStyle4
    /// Seconds of the files: A's window, and where B is entered.
    var aStart: Double
    var aEnd: Double
    var bEntry: Double
    /// B against A, −9…+4.
    var gainDb: Float
    /// The length of a bar of A and of B.
    var bar: Double
    var barB: Double
    /// Beat maps. For beatMix, voiceOverBeat and mashupWords A's beats (out) against B's (in); for acapella and
    /// mashupMusic B's beats (out) against A's (in). Empty for soft.
    var mapOut: [Double]
    var mapIn: [Double]
    var voiceA: Float
    var voiceB: Float
    var score: Float
    var diff: Double
    var reason: String
    /// The mashups: B's window that ends in its drop. Elsewhere both are `bEntry`.
    var bFrom: Double
    var bDrop: Double
    var keyA = ""
    var keyB = ""
    /// Semitones B's words (mashupWords) or A's (mashupMusic) are moved, −2…2.
    var shift = 0
    /// The plain overlap: where A's words end; A is not faded before that. nil: nobody sings there.
    var hold: Double? = nil
}

/// PLAN-ios-mix4: where, how long and how, from the learned maps (a port of `after` in plans/mix4-sim/mix.py).
enum MixPlanner4 {
    /// A bar "sings" when its voice is within this of the song's voice level.
    static let sing: Float = -12

    /// A's voice leaking this much into its music makes its words unusable on another song.
    static let bleedLimit: Float = -20

    /// What the ways of laying beats need to know of the pair.
    private struct Pair {
        var a: TrackMap
        var b: TrackMap
        /// A's bars of its last 60 s and B's of its first 60 s, with their voice.
        var tail: [Double]
        var va: [Float]
        /// Where each of `tail` stands in A's `voiceTail`.
        var tailBars: [Int]
        var head: [Double]
        /// Which of B's bars each of `head` is.
        var headBars: [Int]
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

    /// nil: this pair goes the old way. The order: mashup, then voice over beat, beat mix or a cappella, then soft.
    /// With a `voice` chosen by hand only that voice over that beat will do: nil when the pair cannot carry it.
    static func plan(a: TrackMap, b: TrackMap, context: MixContext = MixContext(),
                     voice: MixOverride.Voice? = nil) -> MixPlan4? {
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

        var tail: [Double] = [], va: [Float] = [], tailBars: [Int] = []
        for (k, level) in a.voiceTail.enumerated() {
            let start = a.bars[a.tailFirstBar + k].start
            guard start <= a.lastSound + 0.1 else { break }
            guard start >= a.lastSound - 60 else { continue }
            tail.append(start)
            va.append(level)
            tailBars.append(k)
        }
        var head: [Double] = [], headBars: [Int] = [], vb: [Float] = [], loud: [Bool] = []
        for (j, level) in b.voiceHead.enumerated() {
            let start = b.bars[j].start
            guard start >= b.firstSound - 0.05 else { continue }
            guard start <= b.firstSound + 60 else { break }
            head.append(start)
            headBars.append(j)
            vb.append(level)
            loud.append(isLoud(b, from: j))
        }
        guard !tail.isEmpty, !head.isEmpty else { return nil }
        var keysAgree = true
        if let leaving = a.keyOut ?? a.key, let coming = b.keyIn ?? b.key { keysAgree = Camelot.compatible(leaving, coming) }
        let pair = Pair(a: a, b: b, tail: tail, va: va, tailBars: tailBars, head: head, headBars: headBars, vb: vb, loud: loud,
                        plain: plain, ratio: ratio,
                        diff: diff, bar: 240 / ta, barB: 240 / tb, gain: max(-9, min(4, a.loudness - b.loudness)),
                        keysAgree: keysAgree)
        // Half and double tempo are not for words: they would be sung at twice the speed.
        let forWords = diff <= 0.15 && abs(ratio - plain) < 1e-6
        let forBeats = diff <= 0.08 && sure >= 0.8 && tail.count >= 10 && head.count >= 10
        if let voice {
            switch voice {
            case .bOnA: return forWords ? mashup(pair, only: .mashupWords) : nil
            case .aOnB:
                if forWords, let found = mashup(pair, only: .mashupMusic) { return found }
                return forBeats ? beatLaid(pair, voiceOnly: true) : nil
            }
        }
        if forWords, let found = mashup(pair) { return found }
        if forBeats, let found = beatLaid(pair) { return found }
        if diff > 0.08 && diff <= 0.15 && sure >= 0.8 && tail.count >= 6 && head.count >= 6,
           let found = acapella(pair) { return found }
        return soft(pair, reason: diff > 0.15 ? "tempo" : "other")
    }

    /// Six bars from `j` that are loud and have no break.
    private static func isLoud(_ map: TrackMap, from j: Int) -> Bool {
        guard j >= 0, j + 6 <= map.levelHead.count else { return false }
        let six = map.levelHead[j..<(j + 6)]
        return six.reduce(0, +) / 6 >= map.bodyLevel - 3 && (six.min() ?? -99) >= map.bodyLevel - 6
    }

    /// B's words over A's music, or A's words over B's music before B's drop; then a hard switch on the drop.
    private static func mashup(_ p: Pair, only: MixStyle4? = nil) -> MixPlan4? {
        let a = p.a, b = p.b
        guard a.chromaTail.count == a.voiceTail.count, a.musicLowTail.count == a.voiceTail.count,
              b.chromaHead.count == b.voiceHead.count else { return nil }
        // B's drops: a downbeat where the next four bars jump up and are loud, with singing before it.
        let early = b.voiceHead.indices.filter { b.bars[$0].start <= b.firstSound + 118 }.count
        var drops: [(jump: Float, j: Int)] = []
        for j in stride(from: 8, to: early - 4, by: 1) {
            let after = b.levelHead[j..<(j + 4)].reduce(0, +) / 4
            let before = b.levelHead[(j - 4)..<j].reduce(0, +) / 4
            let sung = b.voiceHead[(j - 8)..<j].filter { $0 > sing }.count
            if after - before >= 2.5 && after >= b.bodyLevel - 3 && sung >= 4 { drops.append((after - before, j)) }
        }
        var chorus = false
        if drops.isEmpty {
            // No drop: B's chorus. A little louder than the four bars before, near its body, sung before and after.
            for j in stride(from: 8, to: early - 4, by: 1) {
                let after = b.levelHead[j..<(j + 4)].reduce(0, +) / 4
                let before = b.levelHead[(j - 4)..<j].reduce(0, +) / 4
                let sung = b.voiceHead[(j - 8)..<j].filter { $0 > sing }.count
                let sungAfter = b.voiceHead[j..<(j + 4)].filter { $0 > sing }.count
                if after - before >= 1.0 && after >= b.bodyLevel - 1.5 && sung >= 4 && sungAfter >= 3 {
                    drops.append((after - before - 2, j))
                }
            }
            chorus = !drops.isEmpty
        }
        let alone = drops.count == 1
        drops.removeAll { b.entersTooLate(b.bars[$0.j].start, onlyDrop: alone) }
        guard !drops.isEmpty else { return nil }
        // A's bars of its last 88 s that end at least two seconds before its end.
        var tail: [(start: Double, k: Int)] = []
        for k in a.voiceTail.indices {
            let start = a.bars[a.tailFirstBar + k].start
            if start >= a.lastSound - 88 && start <= a.lastSound - 2 { tail.append((start, k)) }
        }
        guard tail.count >= 10 else { return nil }

        var best: (score: Float, words: Bool, i: Int, j: Int, keyA: String, keyB: String, shift: Int)?
        for drop in drops {
            let j = drop.j
            let coming = Harmony.sum(b.chromaHead[(j - 8)..<j])
            for i in 8..<tail.count {
                let window = (i - 8)..<i
                let levels = window.map { a.bars[a.tailFirstBar + tail[$0].k].energy }
                let voices = window.map { a.voiceTail[tail[$0].k] }
                let loud = levels.reduce(0, +) / 8 >= a.bodyLevel - 4
                    && window.allSatisfy { a.musicLowTail[tail[$0].k] >= a.bodyLevel - 10 }
                let sung = voices.filter { $0 > sing }.count
                let wordsB = only != .mashupMusic && loud && b.voiceBleed <= bleedLimit
                    && quietBefore(a, tail[i - 8].k)
                let wordsA = only != .mashupWords && sung >= 6 && a.voiceBleed <= bleedLimit
                guard wordsA || wordsB else { continue }
                let aFrom = tail[i - 8].start, aTo = tail[i].start
                let bFrom = b.bars[j - 8].start, bTo = b.bars[j].start
                let beatsA = a.beats.filter { $0 >= aFrom - 0.02 && $0 <= aTo + 0.02 }.count
                let beatsB = b.beats.filter { $0 >= bFrom - 0.02 && $0 <= bTo + 0.02 }.count
                // Eight bars of A must be eight bars of B: as many beats, and as long within what a voice can be
                // stretched.
                guard abs(beatsA - beatsB) <= 1, bTo > bFrom,
                      abs(log((aTo - aFrom) / (bTo - bFrom))) <= log(1.16) else { continue }
                let leaving = Harmony.sum(ArraySlice(window.map { a.chromaTail[tail[$0].k] }))
                // B's words moved to A's music, or A's to B's.
                let fitB = Harmony.fit(leaving, coming, shifts: [0, 1, -1, 2, -2])
                let fitA = Harmony.fit(coming, leaving, shifts: [0, 1, -1, 2, -2])
                // Both songs in step by whole phrases, not only by bars.
                let phrases = phraseWeight * a.phraseFit(a.tailFirstBar + tail[i - 8].k) + phraseWeight / 2 * b.phraseFit(j)
                let late = 0.3 * Float(i - 8) / Float(tail.count) + phrases
                if wordsB && fitB.ok {
                    let quiet: Float = 0.5 * Float(8 - sung) / 8
                    let moved: Float = 0.3 * Float(abs(fitB.shift))
                    let score: Float = 2 + 0.3 * drop.jump + fitB.cosine + quiet + late - moved
                    if best == nil || score > best!.score {
                        best = (score, true, i, j, fitB.keyA, fitB.keyB, fitB.shift)
                    }
                }
                if wordsA && fitA.ok {
                    let moved: Float = 0.3 * Float(abs(fitA.shift))
                    let score: Float = 1.8 + 0.3 * drop.jump + fitA.cosine + late - moved
                    if best == nil || score > best!.score {
                        best = (score, false, i, j, fitA.keyB, fitA.keyA, fitA.shift)
                    }
                }
            }
        }
        guard let found = best else { return nil }
        let aStart = tail[found.i - 8].start, aEnd = tail[found.i].start
        let bFrom = b.bars[found.j - 8].start, bDrop = b.bars[found.j].start
        let leaving = a.beats.filter { $0 >= aStart - 0.02 && $0 <= aEnd + 0.02 }
        let coming = b.beats.filter { $0 >= bFrom - 0.02 && $0 <= bDrop + 0.02 }
        let count = min(leaving.count, coming.count)
        guard count >= 8 else { return nil }
        let one = Array(leaving.prefix(count)), two = Array(coming.prefix(count))
        guard even(found.words ? one : two, found.words ? two : one) else { return nil }
        return MixPlan4(style: found.words ? .mashupWords : .mashupMusic, aStart: aStart, aEnd: aEnd, bEntry: bDrop,
                        gainDb: p.gain, bar: p.bar, barB: p.barB, mapOut: found.words ? one : two,
                        mapIn: found.words ? two : one, voiceA: found.words ? 0 : 1, voiceB: found.words ? 1 : 0,
                        score: found.score, diff: p.diff, reason: chorus ? "chorus" : "drop", bFrom: bFrom, bDrop: bDrop,
                        keyA: found.keyA, keyB: found.keyB, shift: found.shift)
    }

    /// 8 bars of A over B's beat, B's beats pulled onto A's.
    private static func beatLaid(_ p: Pair, voiceOnly: Bool = false) -> MixPlan4? {
        var best: (score: Double, i: Int, j: Int, voiceA: Double, voiceB: Double)?
        for i in 8..<p.tail.count {
            let window = Array(p.va[(i - 8)..<i])
            for j in 0..<max(0, min(p.head.count - 9, 16)) where p.loud[j] && !p.b.entersTooLate(p.head[j]) {
                let coming = p.vb[j..<(j + 8)]
                let late = share(window[4...])
                let voiceB = share(coming)
                var score = 2 * late - 3 * voiceB
                score += j + 8 < p.vb.count && p.vb[j + 8] > sing ? 1 : 0
                score += 0.5 * Double(i - 8) / Double(max(1, p.tail.count - 8))
                score -= 0.1 * Double(j)
                score += phrases(p, i - 8, j)
                // Clashing keys: where as little as possible of either song but its drums is heard.
                if !p.keysAgree { score -= 2 * melody(p.a.chromaTail, p.tailBars[i - 8], 8) * melody(p.b.chromaHead, p.headBars[j], 8) }
                if best == nil || score > best!.score { best = (score, i, j, late, voiceB) }
            }
        }
        guard let found = best else { return nil }
        var style: MixStyle4 = found.voiceA >= 0.5 && found.voiceB == 0 ? .voiceOverBeat : .beatMix
        if style == .voiceOverBeat && (!p.keysAgree || p.a.voiceBleed > bleedLimit) { style = .beatMix }
        if voiceOnly && style != .voiceOverBeat { return nil }
        let aStart = p.tail[found.i - 8], aEnd = p.tail[found.i], bEntry = p.head[found.j]
        let out = p.a.beats.filter { $0 >= aStart - 0.02 && $0 <= aEnd + 0.02 }
        var into = p.b.beats.filter { $0 >= bEntry - 0.02 }
        // A twice as slow as B takes every second beat of B, and the other way round (mix.py has these swapped).
        if p.ratio > p.plain * 1.5 { into = halved(into) }
        if p.ratio < p.plain / 1.5 { into = doubled(into) }
        let count = min(out.count, into.count)
        guard count >= 8, even(Array(out.prefix(count)), Array(into.prefix(count))) else { return nil }
        return MixPlan4(style: style, aStart: aStart, aEnd: aEnd, bEntry: bEntry, gainDb: p.gain, bar: p.bar,
                        barB: p.barB, mapOut: Array(out.prefix(count)), mapIn: Array(into.prefix(count)),
                        voiceA: Float(found.voiceA), voiceB: Float(found.voiceB), score: Float(found.score),
                        diff: p.diff, reason: "bars8", bFrom: bEntry, bDrop: bEntry)
    }

    /// 8…15 %: A's last sung phrase, stretched onto B's own beat, over B's music; B plays at its own tempo.
    private static func acapella(_ p: Pair) -> MixPlan4? {
        guard p.keysAgree, p.a.voiceBleed <= bleedLimit else { return nil }
        var best: (score: Double, i: Int, j: Int, voiceA: Double, voiceB: Double)?
        for i in 4..<p.tail.count where clear(p.a, at: p.tailBars[i - 4]) {
            let window = p.va[(i - 4)..<i]
            let ends = i < p.va.count ? p.va[i] <= sing : true
            for j in 0..<max(0, min(p.head.count - 5, 16)) where p.loud[j] && !p.b.entersTooLate(p.head[j]) {
                let coming = p.vb[j..<(j + 4)]
                var score = 2 * share(window) - 3 * share(coming) + (ends ? 0.7 : 0)
                score += 0.5 * Double(i - 4) / Double(max(1, p.tail.count - 4))
                score -= 0.1 * Double(j)
                score += phrases(p, i - 4, j)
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
                        diff: p.diff, reason: "bars4", bFrom: bEntry, bDrop: bEntry)
    }

    /// Nothing else fits: a six second equal-power overlap, before A's quiet outro and past B's quiet intro.
    private static func soft(_ p: Pair, reason: String) -> MixPlan4? {
        let a = p.a
        var aEnd = a.lastSound
        let ends = a.barTimes.dropFirst() + [(a.barTimes.last ?? 0) + p.bar]
        for (bar, end) in zip(a.bars, ends) where bar.start >= a.lastSound - 60 && bar.energy >= a.bodyLevel - 4 {
            aEnd = min(a.lastSound, end)
        }
        // A voice that goes on after the music has calmed down is part of the song: it is heard to its last word.
        var sungTo: Double?
        for (k, level) in a.voiceTail.enumerated() where level > sing {
            let next = a.tailFirstBar + k + 1
            sungTo = min(a.lastSound, next < a.bars.count ? a.bars[next].start : a.lastSound)
        }
        if let sungTo { aEnd = max(aEnd, sungTo) }
        let entry = p.loud.indices.first { p.loud[$0] && !p.b.entersTooLate(p.head[$0]) } ?? 0
        guard aEnd > 6 else { return nil }
        let words = sungTo.map { min($0, aEnd - MixPlanner.release) }
        // B's own words wait for A's to end.
        var about = aEnd - 6
        if let words, let voice = p.vb.indices.first(where: { $0 >= entry && p.vb[$0] > sing }) {
            about = max(about, min(words - (p.head[voice] - p.head[entry]), aEnd - MixPlanner.shortestWords))
        }
        // B's downbeat comes in on one of A's, on the first bar of a phrase where there is one near. Not sooner
        // where B's words wait.
        let waits = about > aEnd - 6 + 0.05
        let from = max(0, waits ? about - 0.05 : about - 2), to = aEnd - (waits ? 3 : MixPlanner.shortestWords) + 0.05
        let starts = a.bars.indices.filter { a.bars[$0].start >= from && a.bars[$0].start <= to }
        func far(_ bar: Int) -> Double { abs(a.bars[bar].start - about) - 1.5 * Double(a.phraseFit(bar)) }
        let aStart = starts.min { far($0) < far($1) }.map { a.bars[$0].start } ?? about
        let hold = words.flatMap { $0 > aStart + 0.1 ? $0 : nil }
        return MixPlan4(style: .soft, aStart: aStart, aEnd: aEnd, bEntry: p.head[entry], gainDb: p.gain, bar: p.bar,
                        barB: p.barB, mapOut: [], mapIn: [], voiceA: 0, voiceB: 0, score: 0, diff: p.diff,
                        reason: reason, bFrom: p.head[entry], bDrop: p.head[entry], hold: hold)
    }

    /// How much a window that starts with a phrase is worth against the other marks of a place.
    static let phraseWeight: Float = 0.8

    private static func phrases(_ p: Pair, _ i: Int, _ j: Int) -> Double {
        Double(phraseWeight * p.a.phraseFit(p.a.tailFirstBar + p.tailBars[i]) + phraseWeight / 2 * p.b.phraseFit(p.headBars[j]))
    }

    /// 0…1: how far the music of `count` bars stands on single notes. Drums alone sound on all of them alike.
    static func melody(_ chroma: [[Float]], _ from: Int, _ count: Int) -> Double {
        guard from >= 0, from < chroma.count else { return 0 }
        let sum = Harmony.sum(chroma[from..<min(chroma.count, from + count)])
        guard let top = sum.max(), top > 0 else { return 0 }
        return Double(1 - sum.reduce(0, +) / Float(sum.count) / top)
    }

    /// A's voice fades out over the bar before the window: that bar must be quiet, or the end of a line is cut.
    private static func quietBefore(_ a: TrackMap, _ k: Int) -> Bool {
        k > 0 && k <= a.voiceTail.count && a.voiceTail[k - 1] <= sing
    }

    /// Whether a window may start on bar `k` of `voiceTail` without falling into a sung line: A is quiet in that
    /// bar or in the one before it.
    private static func clear(_ a: TrackMap, at k: Int) -> Bool {
        guard a.voiceTail.indices.contains(k) else { return false }
        return a.voiceTail[k] <= sing || (k > 0 && a.voiceTail[k - 1] <= sing)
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

extension TrackMap {
    /// 1: a part of the song begins on this bar; 0.7: a phrase of four bars does; 0: the middle of one, or the
    /// phrases are not known.
    func phraseFit(_ bar: Int) -> Float {
        // The list also holds the first and the last bar, whatever they are: the grid is what most of it agrees on.
        guard phraseStarts.count >= 4 else { return 0 }
        var votes = [0, 0, 0, 0]
        for start in phraseStarts { votes[((start % 4) + 4) % 4] += 1 }
        guard let grid = votes.indices.max(by: { votes[$0] < votes[$1] }), bar >= 0, bar % 4 == grid else { return 0 }
        return sections.contains { $0.firstBar == bar } ? 1 : 0.7
    }

    /// Entered past four tenths of itself, a song is nearly over when it starts. The one drop of a song under two
    /// minutes is still allowed.
    func entersTooLate(_ time: Double, onlyDrop: Bool = false) -> Bool {
        time > 0.4 * duration && !(onlyDrop && duration < 120)
    }
}

/// Keys of two stretches of music, as `keys_fit` of plans/mix4-sim/mash.py.
enum Harmony {
    private static let major: [Float] = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
    private static let minor: [Float] = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]

    static func sum(_ bars: ArraySlice<[Float]>) -> [Float] {
        var result = [Float](repeating: 0, count: 12)
        for bar in bars { for k in 0..<min(12, bar.count) { result[k] += bar[k] } }
        return result
    }

    private static func centred(_ values: [Float]) -> [Float] {
        let mean = values.reduce(0, +) / Float(max(1, values.count))
        return values.map { $0 - mean }
    }

    /// 0…11 major C…B, 12…23 minor: the Krumhansl–Kessler profile that correlates best.
    static func key(_ chroma: [Float]) -> Int {
        let heard = centred(chroma)
        let scores = (0..<24).map { key -> Float in
            let profile = key < 12 ? major : minor
            return BeatFeatures.similarity(heard, centred((0..<12).map { profile[($0 - key % 12 + 12) % 12] }))
        }
        return scores.indices.max { scores[$0] < scores[$1] } ?? 0
    }

    private static func name(_ key: Int) -> String { "\(Camelot.number(key))\(key < 12 ? "B" : "A")" }

    /// `fit`, and if not, with `coming` moved up by each of `shifts` semitones in turn (the voice will be moved
    /// by as much).
    static func fit(_ a: [Float], _ b: [Float], shifts: [Int])
        -> (ok: Bool, cosine: Float, keyA: String, keyB: String, shift: Int) {
        // A tritone stays a tritone: a semitone or two would only bring it next door to the other key, which the
        // rule below lets pass.
        func tonic(_ key: Int) -> Int { key < 12 ? key : (key - 12 + 3) % 12 }
        if (tonic(key(a)) - tonic(key(b)) + 12) % 12 == 6 { return (false, 0, "", "", 0) }
        for s in shifts {
            let moved = (0..<12).map { b[(($0 - s) % 12 + 12) % 12] }
            let found = fit(a, moved)
            if found.ok { return (true, found.cosine, found.keyA, found.keyB, s) }
        }
        return (false, 0, "", "", 0)
    }

    /// Same, relative or neighbouring key on the wheel, and similar pitch content.
    static func fit(_ a: [Float], _ b: [Float]) -> (ok: Bool, cosine: Float, keyA: String, keyB: String) {
        let one = key(a), two = key(b)
        let cosine = BeatFeatures.similarity(a, b)
        return (Camelot.compatible(one, two) && cosine >= 0.8, cosine, name(one), name(two))
    }
}
