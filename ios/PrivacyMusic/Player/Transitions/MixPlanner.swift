import Foundation

enum MixStyle: String, Sendable { case soft, beatMix, cut, rise, echo, filterDown }

/// One decided transition between two analysed songs. `a…` are seconds of the leaving song, `bEntry` of the coming one.
struct MixPlan2: Equatable, Sendable {
    var style: MixStyle
    /// 0 (cut), 1, 2, 4, 8, 16.
    var bars: Int
    var aStart: Double
    var aEnd: Double
    /// When, on the leaving song's clock, the coming one starts to play.
    var bStart: Double
    var bEntry: Double
    var aRate: Double
    var bRate: Double
    var bassSwapAt: Double?
    var bGainDb: Float
    /// Seconds of a beat of the leaving song.
    var beat: Double
    var a: MixAutomation
    var b: MixAutomation
    var confidence: Float
    var reason: String
    /// The four confidences the plan was made from, for the diagnostics.
    var parts: [String: String] = [:]
    /// The plain overlap: where the leaving song's words end (`MixShape.hold`).
    var hold: Double? = nil
}

extension MixStyle {
    var title: String {
        switch self {
        case .soft: return T("Плавно")
        case .beatMix: return T("Біт-мікс")
        case .rise: return T("Наростання")
        case .echo: return T("Луна")
        case .filterDown: return T("Спад")
        case .cut: return T("Різкий")
        }
    }
}

extension MixStyle4 {
    var title: String {
        switch self {
        case .mashupWords, .mashupMusic: return T("Мешап")
        case .voiceOverBeat: return T("Голос поверх біту")
        case .beatMix: return T("Біт-мікс")
        case .acapella: return T("Акапела")
        case .soft: return T("Плавно")
        }
    }
}

/// What the screens show of a planned mix.
struct MixSummary: Equatable, Identifiable {
    var id: String { pair }
    var plan: MixPlan2
    var from: Double
    var to: Double
    var next: Track
    /// What the editor draws and plays from: the automatic plan, the two maps and the two files.
    var automatic: MixPlan2
    var a: TrackMap
    var b: TrackMap
    var aFile: URL
    var bFile: URL
    var pair: String
    /// The playlist the pair was heard from; a change made in the editor is kept for it.
    var playlist: String? = nil
    /// The style of the rendered transition, when one is what will be heard.
    var learned: MixStyle4? = nil
    /// Where that rendered transition starts on the leaving song's clock; the old plan's `aStart` is another place.
    var aFrom: Double? = nil

    var line: String {
        if let learned { return learned.title }
        return plan.bars > 0 ? "\(plan.style.title) · \(T("Тактів: {0}", plan.bars))" : plan.style.title
    }
}

struct MixContext: Equatable, Sendable {
    /// Neighbours of one record: they are joined, never mixed.
    var sameAlbum = false
    var repeatOne = false
    var airPlay = false
}

/// PLAN-ios-mix2 B2; the P numbers are the rules of RESEARCH-dj-transitions §4.
enum MixPlanner {
    static let safeSeconds = 8.0

    /// nil: no mix (the songs are joined as they are).
    static func plan(a: TrackMap, b: TrackMap, style forced: MixStyle? = nil, recent: [MixStyle] = [],
                     context: MixContext = MixContext()) -> MixPlan2? {
        guard !context.sameAlbum, !context.repeatOne else { return nil }
        let beats = min(a.beatConfidence, b.beatConfidence)
        let downs = min(a.downbeatConfidence, b.downbeatConfidence)
        let confidence = min(beats, downs)
        let parts = ["bA": String(format: "%.2f", a.beatConfidence), "bB": String(format: "%.2f", b.beatConfidence),
                     "dA": String(format: "%.2f", a.downbeatConfidence), "dB": String(format: "%.2f", b.downbeatConfidence)]
        func safe() -> MixPlan2 {
            var plan = safeSoft(a: a, b: b, confidence: confidence)
            plan.parts = parts
            return plan
        }
        // P12: no beat to hold on to, or AirPlay: the safe overlap.
        if context.airPlay || beats < 0.5 || downs < 0.2 || a.bpm <= 0 || b.bpm <= 0 || a.bars.count < 4
            || b.bars.count < 4 {
            return safe()
        }
        // The beat is sure but not where the bar begins (a backbeat): short, and nothing that bets on the "one".
        let unsureOfOne = downs < 0.5
        // A is left at the tempo of its end, B taken at the tempo of its start.
        let barLength = 4 * 60 / a.exitTempo
        let beat = barLength / 4
        // A tempo that moves that much is not one tempo: two such beats are not laid over each other.
        let drifting = abs(a.exitTempo / a.bpm - 1) > 0.015 || abs(b.entryTempo / b.bpm - 1) > 0.015

        // P3: never earlier than the end of the last chorus.
        let ends = a.barTimes.dropFirst() + [a.barTimes[a.barTimes.count - 1] + barLength]
        // The last beat of a hard ending may already be quiet: its bar still counts.
        let audible = ends.filter { $0 <= a.lastSound + beat }
        let exitTo = audible.last ?? a.lastSound
        let exitFrom: Double
        if let chorus = a.sections.last(where: { $0.kind == .chorus }) {
            exitFrom = time(ofBar: chorus.firstBar + chorus.barCount, in: a, barLength: barLength)
        } else if let outro = a.sections.first(where: { $0.kind == .outro }) {
            exitFrom = time(ofBar: outro.firstBar, in: a, barLength: barLength)
        } else {
            exitFrom = a.bars[max(0, a.bars.count - 16)].start
        }
        // P3 where the labels are unsure: a song with no tail that is loud to the end is left at its very end.
        let levels = a.bars.map(\.energy)
        let loudToTheEnd = !a.sections.contains { $0.kind == .outro }
            && levels.suffix(4).reduce(0, +) / 4 >= levels.sorted()[levels.count / 2] - 1

        // P5: B comes in on its first downbeat that sounds.
        guard let entryBar = b.bars.firstIndex(where: { $0.start >= b.firstSound - 0.05 }) else {
            return safe()
        }
        let median = b.bars.map(\.energy).sorted()[b.bars.count / 2]
        let body = b.bars.indices.first { $0 >= entryBar && (b.bars[$0].vocal >= 0.5 || b.bars[$0].energy >= median) }
        let introBars = (body ?? entryBar) - entryBar

        // P6: the tempos, also against half and double.
        let ratio = tempoRatio(a, b)
        let difference = tempoDifference(a, b)
        let rhythmic = beats >= 0.7 && difference <= 0.10 && !drifting
        var candidates: [MixStyle]
        if rhythmic && difference <= 0.06 { candidates = [.beatMix, .rise, .echo] }
        else if rhythmic { candidates = [.beatMix, .echo] }
        else if difference > 0.10 { candidates = [.echo, .filterDown, .soft] }
        else { candidates = [.echo, .filterDown, .soft] }
        if unsureOfOne && rhythmic { candidates = [.beatMix, .echo, .filterDown] }

        // P1: the length in bars.
        let outroBars = a.sections.filter { $0.kind == .outro }.reduce(0) { $0 + $1.barCount }
        var bars = min(8, outroBars > 0 ? outroBars : 8, max(4, introBars))
        if a.bpm >= 118 && b.bpm >= 118 && introBars + outroBars >= 16 { bars = 16 }
        bars = bars >= 16 ? 16 : bars >= 8 ? 8 : 4
        // P10: clashing keys are kept short.
        // The keys where the songs meet: a last chorus is often a step higher than the song.
        let leaving = a.keyOut ?? a.key, coming = b.keyIn ?? b.key
        let clash = leaving != nil && coming != nil && !Camelot.compatible(leaving ?? 0, coming ?? 0)
        if clash { bars = min(bars, 4) }
        if difference > 0.06 || unsureOfOne { bars = min(bars, 4) }
        if !(a.vocalsKnown && b.vocalsKnown) { bars = min(bars, 8) }
        // It has to fit after the last chorus.
        let floor = loudToTheEnd ? exitTo : exitFrom
        while bars >= 2 && exitTo - Double(bars) * barLength < floor - 0.05 { bars /= 2 }
        // P8: two voices for one bar at most.
        while bars >= 2 && voicesTogether(a, b, aStart: exitTo - Double(bars) * barLength, entryBar: entryBar, bars: bars) > 1 {
            bars /= 2
        }
        let overlaps = bars >= 2
        // Never an instant switch on its own: a cut is only the editor's choice.
        if !overlaps { candidates = [.echo] }
        func score(_ style: MixStyle) -> Double {
            var value: Double
            switch style {
            case .beatMix: value = 1
            case .rise:
                let drop = b.sections.contains { $0.kind == .chorus && $0.firstBar == entryBar + bars }
                value = drop ? 1.1 : 0
            case .echo: value = 0.7
            case .cut: value = 0.6
            case .filterDown: value = 0.5
            case .soft: value = 0.4
            }
            // P11: not the same one over and over.
            if recent.count >= 2 && recent.suffix(2).allSatisfy({ $0 == style }) { value -= 0.5 }
            if style == .rise && recent.suffix(2).contains(.rise) { value = 0 }
            return value
        }
        var style = forced ?? candidates.max(by: { score($0) < score($1) }) ?? .echo
        // A chosen style cannot lay two beats that will not be matched over each other.
        if (style == .beatMix || style == .rise) && (difference > 0.10 || (drifting && forced == nil)) { style = overlaps ? .filterDown : .echo }

        switch style {
        case .cut: bars = 0
        case .echo: bars = 1
        case .rise: bars = max(4, min(8, bars))
        default: bars = max(2, bars)
        }

        // P2, P4: the end falls on a phrase boundary where there is one in the window.
        let length = Double(bars) * barLength
        var aEnd = exitTo
        let phrases = a.phraseStarts.map { time(ofBar: $0, in: a, barLength: barLength) }
        // (A song loud to its very end has no earlier phrase to leave on: the last bar always counts as one.)
        if !loudToTheEnd,
           let phrase = phrases.last(where: { $0 <= exitTo + 0.05 && $0 >= exitFrom + length - 0.05 }),
           exitTo - phrase < 4 * barLength,
           // The plain overlap lets the song sing to its last word, whatever the phrases are.
           style != .soft || !a.bars.contains(where: { $0.vocal >= 0.5 && $0.start >= phrase - 0.05 }) { aEnd = phrase }
        // Counted in A's own bars, not in seconds: the start sits on a downbeat whatever the tempo does.
        let endBar = bar(startingAt: aEnd, in: a, barLength: barLength)
        func downbeat(_ back: Int, otherwise: Double) -> Double {
            let index = endBar - back
            return index >= 0 && index < a.bars.count ? a.bars[index].start : max(0, otherwise)
        }
        var aStart = bars > 0 ? downbeat(bars, otherwise: aEnd - length) : aEnd

        let rhythmicStyle = style == .beatMix || style == .rise
        var aRate = 1.0, bRate = 1.0
        if rhythmicStyle && difference <= 0.06 { bRate = ratio }
        else if rhythmicStyle && difference <= 0.10 { bRate = ratio.squareRoot(); aRate = 1 / ratio.squareRoot() }

        // The coming voice or drop lands where A ends its phrase.
        var entering = entryBar
        if bars >= 2, let voice = b.bars.indices.first(where: { $0 >= entryBar && b.bars[$0].vocal >= 0.5 }),
           voice - entryBar - bars > 1 {
            entering = voice - bars
        }
        let bEntry = b.bars[entering].start
        if b.entersTooLate(bEntry) { return safe() }
        let overlapping = style != .echo && style != .cut
        let gain = max(-9, min(2, a.loudness - b.loudness))
        var swap = bars >= 2 ? downbeat(bars - bars / 2, otherwise: aStart + Double(bars / 2) * barLength) : nil
        var hold: Double?
        if style == .soft {
            let words = wordsOverlap(a: a, b: b, aStart: aStart, aEnd: aEnd, bEntry: bEntry)
            let planned = aStart
            // Moved for the words, it still starts on a downbeat.
            let moved = words.aStart > aStart + 0.05
                ? a.barTimes.first { $0 >= words.aStart - 0.05 && $0 <= aEnd - 3 }
                    ?? a.barTimes.last { $0 <= words.aStart && $0 >= aStart } : nil
            aStart = moved ?? words.aStart
            hold = words.hold.flatMap { $0 > aStart + 0.1 ? $0 : nil }
            if hold != nil { swap = hold } else if words.aStart > planned { swap = aStart + (aEnd - aStart) / 2 }
        }
        let shape = MixShape(style: style, aStart: aStart, aEnd: aEnd, bEntry: bEntry, aRate: aRate, bRate: bRate,
                             beat: beat, swap: swap, bGainDb: gain, hold: hold)
        let curves = MixCurves2.make(shape)
        var result = MixPlan2(style: style, bars: bars, aStart: aStart, aEnd: aEnd, bStart: overlapping ? aStart : aEnd,
                        bEntry: bEntry, aRate: aRate, bRate: bRate, bassSwapAt: overlapping ? swap : nil,
                        bGainDb: gain, beat: beat, a: curves.a, b: curves.b, confidence: confidence,
                        reason: "bars\(bars),intro\(introBars),outro\(outroBars),d\(String(format: "%.1f", difference * 100))")
        result.parts = parts
        result.hold = hold
        // The last word before two beats are laid over each other: the beats that were found, placed where this
        // plan puts them, have to fall together. If they do not, the plain overlap is the better sound.
        if rhythmicStyle && forced == nil {
            let apart = beatsApart(a: a, b: b, plan: result)
            result.parts["apart"] = apart.map { String(format: "%.0f/%.0f", $0.median * 1000, $0.worst * 1000) } ?? "-"
            guard let found = apart, found.median <= 0.012, found.worst <= 0.045 else {
                var fallback = safe()
                fallback.parts = result.parts
                fallback.reason = "beatsApart"
                return fallback
            }
        }
        return result
    }

    /// How far the two songs' beats lie from each other in the overlap, on the leaving song's clock; nil when there
    /// are too few to judge. The song with fewer beats there is held against the other, so that a half tempo passes.
    static func beatsApart(a: TrackMap, b: TrackMap, plan: MixPlan2) -> (median: Double, worst: Double)? {
        func within(_ times: [Double]) -> [Double] {
            times.filter { $0 >= plan.aStart - 0.03 && $0 <= plan.aEnd - 0.05 }
        }
        let leaving = within(a.beats.map { plan.aStart + ($0 - plan.aStart) / plan.aRate })
        let coming = within(b.beats.map { plan.aStart + ($0 - plan.bEntry) / plan.bRate })
        let few = leaving.count <= coming.count ? leaving : coming
        let many = leaving.count <= coming.count ? coming : leaving
        // At least half of the beats the overlap should hold at the slowest reading of the tempo.
        guard few.count >= max(4, plan.bars) else { return nil }
        let apart = few.map { beat in many.map { abs($0 - beat) }.min() ?? 1 }.sorted()
        return (apart[apart.count / 2], apart[apart.count - 1])
    }

    /// Before the songs' maps are there: eight seconds up to where the sound ends.
    static func fallback(lastSound: Double, bEntry: Double = 0) -> MixPlan2 {
        let aStart = max(0, lastSound - safeSeconds)
        // Whether anyone sings there is not known: the first half is kept whole.
        let hold = aStart + (lastSound - aStart) / 2
        let shape = MixShape(style: .soft, aStart: aStart, aEnd: lastSound, bEntry: bEntry, aRate: 1, bRate: 1,
                             beat: 0.5, swap: hold, bGainDb: 0, hold: hold)
        let curves = MixCurves2.make(shape)
        return MixPlan2(style: .soft, bars: 0, aStart: aStart, aEnd: lastSound, bStart: aStart, bEntry: bEntry,
                        aRate: 1, bRate: 1, bassSwapAt: nil, bGainDb: 0, beat: 0.5, a: curves.a, b: curves.b,
                        confidence: 0, reason: "noMap", hold: hold)
    }

    /// B5: eight seconds from where A really sounds, the coming song audible from the start.
    /// The leaving song's closing tempo over the coming one's opening tempo, also read at half and double.
    static func tempoRatio(_ a: TrackMap, _ b: TrackMap) -> Double {
        let plain = a.exitTempo / b.entryTempo
        return [plain, plain * 2, plain / 2].min { abs(log($0)) < abs(log($1)) } ?? plain
    }

    static func tempoDifference(_ a: TrackMap, _ b: TrackMap) -> Double { exp(abs(log(tempoRatio(a, b)))) - 1 }

    static func safeSoft(a: TrackMap, b: TrackMap, confidence: Float) -> MixPlan2 {
        var aEnd = a.lastSound
        // A song that fades by itself is left where it is 20 dB down, so that B does not come into silence.
        if a.endsWithFade, !a.bars.isEmpty {
            let median = a.bars.map(\.energy).sorted()[a.bars.count / 2]
            if let i = a.bars.lastIndex(where: { $0.energy >= median - 20 }) {
                aEnd = min(a.lastSound, i + 1 < a.bars.count ? a.bars[i + 1].start : a.lastSound)
            }
        }
        let bar = a.bpm > 0 ? 4 * 60 / a.bpm : 0
        let seconds = confidence >= 0.5 && confidence < 0.7 && bar > 0 ? 4 * bar : safeSeconds
        let words = wordsOverlap(a: a, b: b, aStart: max(0, aEnd - seconds), aEnd: aEnd, bEntry: b.firstSound)
        // Where the bars are not sure, on a beat at least.
        let near = a.beatConfidence >= 0.5 ? a.beats.min { abs($0 - words.aStart) < abs($1 - words.aStart) } : nil
        let aStart = near.flatMap { abs($0 - words.aStart) < 0.5 ? $0 : nil } ?? words.aStart
        let hold = words.hold.flatMap { $0 > aStart + 0.1 ? $0 : nil }
        let gain = max(-9, min(2, a.loudness - b.loudness))
        let shape = MixShape(style: .soft, aStart: aStart, aEnd: aEnd, bEntry: b.firstSound, aRate: 1, bRate: 1,
                             beat: bar > 0 ? bar / 4 : 0.5, swap: hold ?? aStart + (aEnd - aStart) / 2,
                             bGainDb: gain, hold: hold)
        let curves = MixCurves2.make(shape)
        return MixPlan2(style: .soft, bars: 0, aStart: aStart, aEnd: aEnd, bStart: aStart, bEntry: b.firstSound,
                        aRate: 1, bRate: 1, bassSwapAt: nil, bGainDb: gain, beat: shape.beat, a: curves.a,
                        b: curves.b, confidence: confidence, reason: "safe", hold: hold)
    }

    /// The shortest overlap left when the coming song waits for the leaving one's words, and the least time in
    /// which a song that sings to its very end is let go.
    static let shortestWords = 4.0, release = 1.5

    /// Where a plain overlap starts and until when the leaving song is kept whole, so that no word is faded away
    /// and the coming voice does not begin over it. `hold` nil: nobody sings in the overlap.
    static func wordsOverlap(a: TrackMap, b: TrackMap, aStart: Double, aEnd: Double, bEntry: Double)
        -> (aStart: Double, hold: Double?) {
        guard aEnd - aStart > release else { return (aStart, nil) }
        guard a.vocalsKnown, !a.bars.isEmpty else { return (aStart, aStart + (aEnd - aStart) / 2) }
        guard let last = a.bars.lastIndex(where: { $0.vocal >= 0.5 && $0.start < aEnd }) else { return (aStart, nil) }
        let sungTo = min(last + 1 < a.bars.count ? a.bars[last + 1].start : aEnd, aEnd - release)
        guard sungTo > aStart + 0.1 else { return (aStart, nil) }
        var start = aStart
        if b.vocalsKnown, let voice = b.bars.first(where: { $0.vocal >= 0.5 && $0.start >= bEntry - 0.05 }) {
            start = max(aStart, min(sungTo - (voice.start - bEntry), aEnd - shortestWords))
        }
        return (start, sungTo > start + 0.1 ? sungTo : nil)
    }

    private static func time(ofBar index: Int, in map: TrackMap, barLength: Double) -> Double {
        if index < map.bars.count { return map.bars[max(0, index)].start }
        return (map.bars.last?.start ?? 0) + Double(index - map.bars.count + 1) * barLength
    }

    /// The number of the bar that starts at `time`; `bars.count` for the one after the last.
    private static func bar(startingAt time: Double, in map: TrackMap, barLength: Double) -> Int {
        guard let last = map.bars.lastIndex(where: { $0.start <= time + 0.05 }) else { return 0 }
        return time - map.bars[last].start > barLength / 2 ? last + 1 : last
    }

    private static func voicesTogether(_ a: TrackMap, _ b: TrackMap, aStart: Double, entryBar: Int, bars: Int) -> Int {
        guard a.vocalsKnown, b.vocalsKnown, let first = a.bars.firstIndex(where: { $0.start >= aStart - 0.05 }) else { return 0 }
        return (0..<bars).filter {
            first + $0 < a.bars.count && entryBar + $0 < b.bars.count
                && a.bars[first + $0].vocal >= 0.5 && b.bars[entryBar + $0].vocal >= 0.5
        }.count
    }
}
