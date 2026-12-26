import Foundation

/// Builds a song's map from its features. Pure, so that every step can be held against synthetic songs.
enum TrackAnalyzer {
    /// `learned`: the model's beats. With too few of them, or none, the DSP analysis stands.
    static func map(_ features: AudioFeatures, learned: LearnedBeatsResult? = nil) -> TrackMap? {
        let sound = soundRange(features.fine)
        guard let sound else { return nil }
        let grid = learned.flatMap { modelGrid($0, features: features, sound: sound) }
        let found = grid ?? dspGrid(features, sound: sound)
        let beats = found.beats, bars = found.bars
        let phrases = PhraseFinder.find(bars.map(\.vector))
        let plain = bars.map(\.bar)
        let sections = SectionLabeler.label(bars: plain, chroma: bars.map(\.chroma), peaks: phrases.peaks, grid: phrases.starts)
        func key(from: Double, to: Double) -> Int? {
            KeyFinder.find(features.chroma.enumerated().compactMap { i, frame in
                let time = AudioFeatures.time(ofFrame: i * AudioFeatures.chromaStep)
                return time >= from && time < to ? frame : nil
            })
        }
        let keyIn = key(from: sound.first, to: plain.count > 32 ? plain[32].start : sound.last)
        let keyOut = key(from: plain.count > 32 ? plain[plain.count - 32].start : sound.first, to: sound.last)
        return TrackMap(duration: features.duration, firstSound: sound.first, lastSound: sound.last, // length-ok: the analysed sound
                        beats: beats, downbeatPhase: found.phase, bpm: found.bpm,
                        beatConfidence: found.beatConfidence, downbeatConfidence: found.downbeatConfidence,
                        phraseStarts: phrases.starts, sections: sections, bars: plain,
                        loudness: Loudness.integrated(features.weighted), key: KeyFinder.find(features.chroma),
                        vocalsKnown: features.voice != nil, endsWithFade: fades(features.fine, sound.last),
                        tempoIn: found.tempoIn, tempoOut: found.tempoOut,
                        keyIn: keyIn, keyOut: keyOut, source: grid == nil ? "dsp" : "model")
    }

    /// The beats and the bars of a song, however they were found.
    private struct Grid {
        var beats: [Double]
        var bars: [BarData]
        var phase: Int
        var bpm: Double
        var tempoIn: Double
        var tempoOut: Double
        var beatConfidence: Float
        var downbeatConfidence: Float
    }

    private static func dspGrid(_ features: AudioFeatures, sound: (first: Double, last: Double)) -> Grid {
        let tempo = BeatTracker.track(features)
        let beats = tempo.beats.filter { $0 >= sound.first - 0.05 && $0 <= sound.last }
        let perBeat = BeatFeatures(features: features, beats: beats)
        let downbeat = DownbeatFinder.find(perBeat)
        let step = tempo.bpm > 0 ? 60 / tempo.bpm : 0
        func local(_ part: ArraySlice<Double>) -> Double {
            guard part.count >= 16, step > 0 else { return tempo.bpm }
            return 60 / BeatTracker.period(of: part, median: step)
        }
        return Grid(beats: beats, bars: makeBars(features: features, beats: beats, phase: downbeat.phase),
                    phase: downbeat.phase, bpm: tempo.bpm, tempoIn: local(beats.prefix(32)),
                    tempoOut: local(beats.suffix(32)), beatConfidence: tempo.confidence,
                    downbeatConfidence: downbeat.confidence)
    }

    /// nil with fewer than 16 beats or 4 downbeats inside the sound.
    private static func modelGrid(_ learned: LearnedBeatsResult, features: AudioFeatures,
                                  sound: (first: Double, last: Double)) -> Grid? {
        let inside = { (time: Double) in time >= sound.first - 0.05 && time <= sound.last }
        let beats = learned.beats.filter(inside), downs = learned.downbeats.filter(inside)
        guard beats.count >= 16, downs.count >= 4, let first = beats.firstIndex(of: downs[0]) else { return nil }
        let step = BeatLine.slope(beats)
        guard step > 0 else { return nil }
        var bars: [BarData] = []
        for (i, start) in downs.enumerated() {
            let end = i + 1 < downs.count ? downs[i + 1] : min(features.duration, start + 4 * step) // length-ok: a bar
            guard let next = measure(features, from: start, to: end) else { break }
            bars.append(next)
        }
        func tempo(_ part: ArraySlice<Double>) -> Double {
            let line = BeatLine.slope(Array(part))
            return line > 0 ? 60 / line : 60 / step
        }
        let places = downs.compactMap { beats.firstIndex(of: $0) }
        let fours = zip(places, places.dropFirst()).filter { $1 - $0 == 4 }.count
        return Grid(beats: beats, bars: bars, phase: first, bpm: 60 / step,
                    tempoIn: tempo(beats.count >= 49 ? beats[16..<49] : beats.prefix(33)),
                    tempoOut: tempo(beats.suffix(33)), beatConfidence: Float(BeatLine.steady(beats)),
                    downbeatConfidence: Float(fours) / Float(max(1, places.count - 1)))
    }

    static func decibels(_ value: Float) -> Float { 20 * log10(max(value, 1e-6)) }

    /// The first and last 50 ms blocks louder than −50 dB.
    static func soundRange(_ fine: [Float]) -> (first: Double, last: Double)? {
        let step = Double(AudioFeatures.fineHop) / AudioFeatures.rate
        let size = max(1, Int(0.05 / step))
        var first: Int?, last = 0
        var start = 0
        while start + size <= fine.count {
            let energy = fine[start..<(start + size)].reduce(0) { $0 + $1 * $1 } / Float(size)
            if energy.squareRoot() > 0.00316 {
                if first == nil { first = start }
                last = start + size
            }
            start += size
        }
        guard let first else { return nil }
        return (Double(first) * step, Double(last) * step)
    }

    /// The last eight seconds go down evenly by 9 dB or more.
    static func fades(_ fine: [Float], _ lastSound: Double) -> Bool {
        let step = Double(AudioFeatures.fineHop) / AudioFeatures.rate
        let second = Int(1 / step), end = min(fine.count, Int(lastSound / step))
        guard second > 0, end >= 8 * second else { return false }
        let levels = (0..<8).map { i -> Float in
            let from = end - (8 - i) * second
            let energy = fine[from..<(from + second)].reduce(0) { $0 + $1 * $1 } / Float(second)
            return decibels(energy.squareRoot())
        }
        let falls = zip(levels, levels.dropFirst()).allSatisfy { $1 <= $0 + 1.5 }
        return falls && levels[0] - levels[7] >= 9
    }

    struct BarData {
        var bar: TrackMap.Bar
        var chroma: [Float]
        /// Chroma, bands and loudness: what bars are compared by.
        var vector: [Float]
    }

    private static func makeBars(features: AudioFeatures, beats: [Double], phase: Int) -> [BarData] {
        var result: [BarData] = []
        var i = phase
        while i + 2 <= beats.count {
            let start = beats[i]
            let end = i + 4 < beats.count ? beats[i + 4] : min(features.duration, start + Double(4) * (beats[i + 1] - start)) // length-ok: a bar
            guard let next = measure(features, from: start, to: end) else { break }
            result.append(next)
            i += 4
        }
        return result
    }

    private static func measure(_ features: AudioFeatures, from start: Double, to end: Double) -> BarData? {
        let from = max(0, AudioFeatures.frame(at: start))
        let to = min(features.rms.count, AudioFeatures.frame(at: end))
        guard to > from else { return nil }
        let count = Float(to - from)
        let energy = (features.rms[from..<to].reduce(0) { $0 + $1 * $1 } / count).squareRoot()
        let bass = (features.low[from..<to].reduce(0) { $0 + $1 * $1 } / count).squareRoot()
        var band = [Float](repeating: 0, count: 8)
        for n in from..<to { for k in 0..<8 { band[k] += features.band[n][k] } }
        band = band.map { $0 / count }
        let chroma = BeatFeatures.chroma(features, from: start, to: end)
        var vocal: Float = -1
        if let voice = features.voice {
            vocal = voice.filter { ($0.start + $0.end) / 2 >= start && ($0.start + $0.end) / 2 < end }
                .map(\.confidence).max() ?? 0
        }
        let level = decibels(energy)
        return BarData(bar: .init(start: start, energy: level, bass: decibels(bass), vocal: vocal),
                       chroma: chroma, vector: chroma + band + [level])
    }

    /// The windows the splitter listens to: the first 120 s of sound and the last 90 s of it; one window for a
    /// song they would cover anyway. The end is counted from the last sound, so that a file that claims too long a
    /// length does not put the window into silence.
    static let headSeconds = 120.0, tailSeconds = 90.0

    static func voiceWindows(_ map: TrackMap) -> [(from: Double, length: Double)] {
        if map.lastSound - map.firstSound < headSeconds + tailSeconds {
            return [(map.firstSound, map.lastSound - map.firstSound + 0.5)]
        }
        return [(map.firstSound, headSeconds), (map.lastSound - tailSeconds, tailSeconds + 0.5)]
    }

    /// The splitter takes a window in pieces no longer than this: the whole of it at once was close to 190 MB.
    static let pieceSeconds = 30.0
    /// Sound read on both sides of a piece and cut off again, so that the splitter hears across the cut.
    static let pieceMargin = 3.0

    /// A window cut into pieces, each cut on a bar line where there is one.
    static func voicePieces(_ map: TrackMap, _ window: (from: Double, length: Double)) -> [(from: Double, to: Double)] {
        let end = window.from + window.length
        var cut = window.from
        var pieces: [(from: Double, to: Double)] = []
        while end - cut > pieceSeconds {
            let next = map.barTimes.last { $0 > cut + 1 && $0 <= cut + pieceSeconds } ?? cut + pieceSeconds
            pieces.append((cut, next))
            cut = next
        }
        pieces.append((cut, end))
        return pieces
    }

    /// The parts of one window's pieces as one. A bar is taken from the piece that holds it: every other piece
    /// marks it -99. `bleed` is left to the caller, which has the levels of the whole window.
    static func merge(_ parts: [VoicePart]) -> VoicePart {
        var result = VoicePart(start: parts.first?.start ?? 0, samples: parts.reduce(0) { $0 + $1.samples },
                               energy: parts.reduce(0) { $0 + $1.energy })
        func holder(_ i: Int, _ levels: KeyPath<VoicePart, [Float]>) -> VoicePart? {
            parts.first { i < $0[keyPath: levels].count && $0[keyPath: levels][i] != -99 }
        }
        for i in 0..<(parts.map(\.head.count).max() ?? 0) {
            let part = holder(i, \.head)
            result.head.append(part?.head[i] ?? -99)
            let chroma = part ?? parts.first { i < $0.chromaHead.count }
            result.chromaHead.append(chroma.flatMap { i < $0.chromaHead.count ? $0.chromaHead[i] : nil } ?? [])
        }
        for i in 0..<(parts.map(\.tail.count).max() ?? 0) {
            let part = holder(i, \.tail)
            result.tail.append(part?.tail[i] ?? -99)
            let other = part ?? parts.first { i < $0.chromaTail.count }
            result.chromaTail.append(other.flatMap { i < $0.chromaTail.count ? $0.chromaTail[i] : nil } ?? [])
            result.musicLowTail.append(other.flatMap { i < $0.musicLowTail.count ? $0.musicLowTail[i] : nil } ?? -99)
        }
        return result
    }

    /// What one split window says of its bars. The window's sound is let go as soon as this is taken: two windows
    /// of stems together were hundreds of megabytes.
    struct VoicePart {
        var start: Double
        var samples: Int
        var energy: Double
        /// Levels of the bars in decibels, not yet against the song's voice level.
        var head: [Float] = [], tail: [Float] = []
        var chromaHead: [[Float]] = [], chromaTail: [[Float]] = []
        var musicLowTail: [Float] = []
        var bleed: Float = 0
    }

    private static func voiceBars(_ map: TrackMap) -> (starts: [Double], headCount: Int, tailFirst: Int) {
        let starts = map.barTimes
        return (starts, starts.filter { $0 < map.firstSound + headSeconds }.count,
                starts.firstIndex { $0 >= map.lastSound - tailSeconds } ?? starts.count)
    }

    /// `head`, `tail`: which ends of the song this window holds.
    static func part(_ map: TrackMap, _ stems: Stems, head: Bool, tail: Bool) -> VoicePart {
        var result = VoicePart(start: stems.start, samples: stems.voice.count,
                               energy: stems.voice.reduce(Double(0)) { $0 + Double($1) * Double($1) })
        guard !map.bars.isEmpty else { return result }
        let (starts, headCount, tailFirst) = voiceBars(map)
        let lastEnd = starts[starts.count - 1] + 240 / max(1, map.bpm)
        func edges(_ range: Range<Int>) -> [Double] {
            range.map { starts[$0] } + [range.upperBound < starts.count ? starts[range.upperBound] : lastEnd]
        }
        if head {
            result.head = VocalSplitter.barLevels(stems.voice, start: stems.start, bars: edges(0..<headCount),
                                                  reference: 0)
            result.chromaHead = headCount > 0 ? StemMeasures.chroma(stems, edges: edges(0..<headCount)) : []
            result.bleed = StemMeasures.bleed(stems)
        }
        if tail, tailFirst < starts.count {
            result.tail = VocalSplitter.barLevels(stems.voice, start: stems.start, bars: edges(tailFirst..<starts.count),
                                                  reference: 0)
            result.chromaTail = StemMeasures.chroma(stems, edges: edges(tailFirst..<starts.count))
            result.musicLowTail = StemMeasures.quietest(stems, edges: edges(tailFirst..<starts.count))
        }
        return result
    }

    /// The map with the voice of its first and last bars. `head` and `tail` are the same for a short song.
    static func voiced(_ map: TrackMap, head: Stems, tail: Stems) -> TrackMap {
        voiced(map, head: part(map, head, head: true, tail: false), tail: part(map, tail, head: false, tail: true))
    }

    static func voiced(_ map: TrackMap, head: VoicePart, tail: VoicePart) -> TrackMap {
        var result = map
        guard !map.bars.isEmpty else { return result }
        let (_, headCount, tailFirst) = voiceBars(map)
        let whole = head.start == tail.start && head.samples == tail.samples
        let count = whole ? head.samples : head.samples + tail.samples
        let energy = whole ? head.energy : head.energy + tail.energy
        // The same figure `VocalSplitter.level` gives for both windows' voice laid end to end.
        let reference = count > 0 ? Float(10 * log10(max(energy / Double(count), 1e-12))) : -99
        /// -99 marks a bar outside the window.
        func against(_ level: Float) -> Float { level == -99 ? -99 : level - reference }
        result.voiceHead = head.head.map(against)
        result.voiceTail = tail.tail.map(against)
        result.tailFirstBar = tailFirst
        result.levelHead = map.bars.prefix(headCount).map(\.energy)
        let body = map.bars.filter { $0.start > 30 && $0.start < map.lastSound - 30 }.map(\.energy).sorted()
        result.bodyLevel = body.isEmpty ? (map.bars.map(\.energy).sorted()[map.bars.count / 2]) : body[body.count / 2]
        result.chromaHead = head.chromaHead
        result.chromaTail = tail.chromaTail
        result.musicLowTail = tail.musicLowTail
        result.voiceBleed = head.bleed
        for i in result.bars.indices { result.bars[i].vocal = -1 }
        for (i, level) in result.voiceHead.enumerated() { result.bars[i].vocal = level > -12 ? 1 : 0 }
        for (i, level) in result.voiceTail.enumerated() { result.bars[tailFirst + i].vocal = level > -12 ? 1 : 0 }
        result.vocalsKnown = true
        return result
    }
}

/// What happens on each beat.
struct BeatFeatures {
    var low: [Float] = []
    var flux: [Float] = []
    var chroma: [[Float]] = []

    init(low: [Float], flux: [Float], chroma: [[Float]]) {
        self.low = low
        self.flux = flux
        self.chroma = chroma
    }

    init(features: AudioFeatures, beats: [Double]) {
        for (i, beat) in beats.enumerated() {
            let frame = AudioFeatures.frame(at: beat)
            let near = max(0, frame - 3)..<max(0, min(features.flux.count, frame + 6))
            low.append(near.map { features.low[$0] }.max() ?? 0)
            flux.append(near.map { features.flux[$0] }.max() ?? 0)
            let end = i + 1 < beats.count ? beats[i + 1] : beat + 0.5
            chroma.append(Self.chroma(features, from: beat, to: end))
        }
    }

    /// The mean chroma of the frames whose window lies inside the stretch.
    static func chroma(_ features: AudioFeatures, from: Double, to: Double) -> [Float] {
        var sum = [Float](repeating: 0, count: 12)
        let perFrame = Double(AudioFeatures.hop * AudioFeatures.chromaStep) / AudioFeatures.rate
        let half = Double(AudioFeatures.window) / 2 / AudioFeatures.rate
        let first = max(0, Int((from / perFrame).rounded(.up)))
        let last = min(features.chroma.count, Int(max(0, to - 2 * half) / perFrame) + 1)
        guard last > first else { return sum }
        for n in first..<last { for k in 0..<12 { sum[k] += features.chroma[n][k] } }
        return sum.map { $0 / Float(last - first) }
    }

    static func distance(_ a: [Float], _ b: [Float]) -> Float { 1 - similarity(a, b) }

    static func similarity(_ a: [Float], _ b: [Float]) -> Float {
        var dot: Float = 0, one: Float = 0, two: Float = 0
        for i in 0..<min(a.count, b.count) {
            dot += a[i] * b[i]
            one += a[i] * a[i]
            two += b[i] * b[i]
        }
        let size = (one * two).squareRoot()
        return size > 1e-9 ? dot / size : 0
    }
}

/// Which of every four beats is the first of the bar: the loudest low end, attack and change of chord.
enum DownbeatFinder {
    static let gain: Float = 1

    static func find(_ beats: BeatFeatures) -> (phase: Int, confidence: Float) {
        let count = beats.low.count
        guard count >= 12 else { return (0, 0) }
        let meanLow = max(1e-6, beats.low.reduce(0, +) / Float(count))
        let meanFlux = max(1e-6, beats.flux.reduce(0, +) / Float(count))
        let scores = (0..<4).map { phase -> Float in
            var sum: Float = 0, bars: Float = 0
            // From the second bar on, so that every phase has a beat before its downbeat.
            for i in stride(from: phase + 4, to: count, by: 4) {
                sum += beats.low[i] / meanLow + 0.6 * beats.flux[i] / meanFlux
                    + 1.2 * BeatFeatures.distance(beats.chroma[i - 1], beats.chroma[i])
                bars += 1
            }
            return bars > 0 ? sum / bars : 0
        }
        return (scores.indices.max { scores[$0] < scores[$1] } ?? 0, confidence(scores))
    }

    /// PLAN-ios-mix2 A4: how far the winner stands out of the spread, damped when the four hardly differ.
    static func confidence(_ scores: [Float]) -> Float {
        let sorted = scores.sorted(by: >)
        guard sorted.count == 4 else { return 0 }
        let spread = sorted[0] - sorted[3]
        let mean = sorted.reduce(0, +) / 4
        guard spread > 1e-6, mean > 1e-6 else { return 0 }
        return max(0, min(1, gain * (sorted[0] - sorted[1]) / spread * min(1, spread / (0.15 * mean))))
    }
}

/// Where phrases begin: a checkerboard novelty over the bars' self-similarity, on a four-bar grid.
enum PhraseFinder {
    static func novelty(_ vectors: [[Float]]) -> [Float] {
        let count = vectors.count
        guard count > 2, let width = vectors.first?.count else { return [Float](repeating: 0, count: count) }
        var normal = vectors
        for k in 0..<width {
            let mean = vectors.reduce(0) { $0 + $1[k] } / Float(count)
            let deviation = (vectors.reduce(0) { $0 + ($1[k] - mean) * ($1[k] - mean) } / Float(count)).squareRoot()
            // A measure that hardly moves must not be blown up into a difference.
            for i in 0..<count { normal[i][k] = (vectors[i][k] - mean) / max(deviation, 0.5 * max(abs(mean), 0.1)) }
        }
        func apart(_ a: Int, _ b: Int) -> Float {
            var sum: Float = 0
            for k in 0..<width { sum += (normal[a][k] - normal[b][k]) * (normal[a][k] - normal[b][k]) }
            return (sum / Float(width)).squareRoot()
        }
        return (0..<count).map { bar in
            let past = max(0, bar - 4)..<bar, next = bar..<min(count, bar + 4)
            guard !past.isEmpty, next.count > 1 else { return 0 }
            var across: Float = 0, within: Float = 0, pairs: Float = 0
            for a in past { for b in next { across += apart(a, b) } }
            across /= Float(past.count * next.count)
            for side in [past, next] {
                for a in side { for b in side where a < b { within += apart(a, b); pairs += 1 } }
            }
            return max(0, across - (pairs > 0 ? within / pairs : 0))
        }
    }

    static func find(_ vectors: [[Float]]) -> (starts: [Int], peaks: [Int]) {
        let count = vectors.count
        guard count > 0 else { return ([], []) }
        let values = novelty(vectors)
        let top = values.max() ?? 0
        var peaks: [Int] = []
        if top > 0 {
            for i in 1..<max(1, count) where values[i] >= 0.3 * top {
                let around = max(0, i - 2)...min(count - 1, i + 2)
                if around.allSatisfy({ values[$0] < values[i] || ($0 >= i && values[$0] == values[i]) }) { peaks.append(i) }
            }
        }
        func onGrid(_ from: Int) -> Float { stride(from: from, to: count, by: 4).reduce(Float(0)) { $0 + values[$1] } }
        let offset = (0..<4).max { onGrid($0) < onGrid($1) } ?? 0
        let grid = Array(stride(from: offset, to: count, by: 4))
        let snapped = peaks.compactMap { peak -> Int? in
            guard let line = grid.min(by: { abs($0 - peak) < abs($1 - peak) }), abs(line - peak) <= 1 else { return nil }
            return line
        }
        let starts = Set(grid + snapped + [0, max(0, count - 1)]).sorted()
        return (starts, Array(Set(snapped)).sorted())
    }
}

enum SectionLabeler {
    static func label(bars: [TrackMap.Bar], chroma: [[Float]], peaks: [Int], grid: [Int] = []) -> [TrackMap.Section] {
        guard !bars.isEmpty else { return [] }
        // A chorus that only gets louder over the same chords is no peak of the novelty: a step of 2 dB between
        // four bars and the next four, on the phrase grid, is a boundary too.
        func mean(_ range: Range<Int>) -> Float { range.reduce(0) { $0 + bars[$1].energy } / Float(range.count) }
        let steps = grid.filter { line in
            line >= 4 && line + 4 <= bars.count && abs(mean(line..<line + 4) - mean(line - 4..<line)) >= 2
                && !peaks.contains { abs($0 - line) < 4 }
        }
        let edges = Set([0] + (peaks + steps).filter { $0 > 0 && $0 < bars.count } + [bars.count]).sorted()
        let ranges = zip(edges, edges.dropFirst()).map { $0..<$1 }
        let sorted = bars.map(\.energy).sorted()
        let median = sorted[sorted.count / 2]
        let energy = ranges.map { range in range.reduce(0) { $0 + bars[$1].energy } / Float(range.count) }
        let colour = ranges.map { range -> [Float] in
            var sum = [Float](repeating: 0, count: 12)
            for bar in range { for k in 0..<min(12, chroma[bar].count) { sum[k] += chroma[bar][k] } }
            return sum
        }
        var kinds = ranges.indices.map { i -> TrackMap.Section.Kind in
            let repeats = ranges.indices.contains { $0 != i && BeatFeatures.similarity(colour[i], colour[$0]) >= 0.85 }
            if energy[i] >= median + 2 && repeats { return .chorus }
            if i > 0 && i < ranges.count - 1 && energy[i] <= median - 6 { return .breakdown }
            return .body
        }
        let voiced = ranges[0].contains { bars[$0].vocal >= 0.5 }
        let known = bars[0].vocal >= 0
        if kinds[0] != .chorus && (energy[0] < median || (known && !voiced)) { kinds[0] = .intro }
        if let chorus = kinds.lastIndex(of: .chorus), chorus + 1 < ranges.count,
           ranges[(chorus + 1)...].reduce(0, { $0 + $1.count }) >= 2 {
            for i in (chorus + 1)..<ranges.count { kinds[i] = .outro }
        }
        return ranges.indices.map { .init(firstBar: ranges[$0].lowerBound, barCount: ranges[$0].count, kind: kinds[$0]) }
    }
}

/// A simplified BS.1770: K-weighted 400 ms blocks, gated at −70 and 10 dB under the mean.
enum Loudness {
    static func integrated(_ weighted: [Float]) -> Float {
        let block = max(1, Int(0.4 * AudioFeatures.framesPerSecond))
        var blocks: [Float] = []
        var start = 0
        while start + block <= weighted.count {
            blocks.append(weighted[start..<(start + block)].reduce(0, +) / Float(block))
            start += max(1, block / 4)
        }
        func level(_ power: Float) -> Float { -0.691 + 10 * log10(max(power, 1e-10)) }
        let audible = blocks.filter { level($0) > -70 }
        guard !audible.isEmpty else { return -70 }
        let mean = level(audible.reduce(0, +) / Float(audible.count))
        let loud = audible.filter { level($0) > mean - 10 }
        return level(loud.reduce(0, +) / Float(max(1, loud.count)))
    }
}

/// Krumhansl–Kessler profiles against the whole song's chroma.
enum KeyFinder {
    private static let major: [Float] = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
    private static let minor: [Float] = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]

    static func find(_ chroma: [[Float]]) -> Int? {
        var sum = [Float](repeating: 0, count: 12)
        for frame in chroma { for k in 0..<12 { sum[k] += frame[k] } }
        func centred(_ values: [Float]) -> [Float] {
            let mean = values.reduce(0, +) / Float(values.count)
            return values.map { $0 - mean }
        }
        let heard = centred(sum)
        let scores = (0..<24).map { key -> Float in
            let profile = key < 12 ? major : minor
            let turned = (0..<12).map { profile[($0 - key % 12 + 12) % 12] }
            return BeatFeatures.similarity(heard, centred(turned))
        }
        let order = scores.indices.sorted { scores[$0] > scores[$1] }
        // A key and its relative share their number on the wheel: which of the two it is changes nothing.
        let relatives = (order[0] < 12) != (order[1] < 12) && Camelot.number(order[0]) == Camelot.number(order[1])
        guard relatives || scores[order[0]] - scores[order[1]] >= 0.05 else { return nil }
        return order[0]
    }
}

/// Keys that sound well over each other, as DJs' Camelot wheel has it.
enum Camelot {
    /// 1…12 on the wheel: C major is 8, and a minor key shares its number with its relative major.
    static func number(_ key: Int) -> Int {
        let major = key < 12 ? key : (key - 12 + 3) % 12
        return (major * 7 + 7) % 12 + 1
    }

    static func compatible(_ a: Int, _ b: Int) -> Bool {
        let one = number(a), two = number(b)
        let steps = min((one - two + 12) % 12, (two - one + 12) % 12)
        return (a < 12) == (b < 12) ? steps <= 1 : steps == 0
    }
}
