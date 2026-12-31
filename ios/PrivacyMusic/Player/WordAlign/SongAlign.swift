// Word timing ported from desktop/src/align.rs of Privacy Music 3.5.0 (commit 13f3d70) by CEOofFameIndustry,
// licensed GPL-3.0-or-later like this repository. Swift port for iOS.
import Foundation

/// The arithmetic of finding words in a whole song, apart from the model: where the decoder looks while it is fed a
/// known word is where the word is sung. Constants are those of align.rs.
enum SongAlign {
    /// Whisper's looks come this much after the moment people mark as the beginning of a word (seconds).
    static let late = 0.100
    /// Columns of a look per second.
    static let looks = 50
    /// Seconds the encoder hears at once.
    static let window = 30.0
    /// The longest stretch of one piece in `path`: 5 s.
    static let longest = 260
    /// Tiny's KV cache holds 224 tokens: 4 prompt tokens, the pieces and a margin.
    static let maxPieces = 216
    /// A line with three or more pieces, fewer than this share of them sure, gets no word times.
    static let lineSure = 0.10

    struct Mat: Equatable {
        var rows: Int
        var cols: Int
        var v: [Float]
        func row(_ r: Int) -> ArraySlice<Float> { v[(r * cols)..<((r + 1) * cols)] }
    }

    /// One stretch of the song with the lines taken from it: their pieces, whose each is, and how the model looked.
    struct Part {
        var from: Double
        var lines: Range<Int>
        var pieces: [Int]
        /// `line == Int.max` marks the previous line, repeated only to be said first.
        var of: [(line: Int, word: Int)]
        var look: Mat
    }

    typealias Found = (word: Int, t: Double)
    typealias Times = (starts: [Double], ends: [Double])

    private static let tails = Set<Character>("ぁぃぅぇぉゃゅょっァィゥェォャュョッー")

    private static func isWideLetter(_ c: Character) -> Bool {
        (c.unicodeScalars.first?.value ?? 0) >= 0x2E80 && c.isLetter
    }

    /// The text in the parts that light up one after another: words; in writing without spaces, signs.
    /// `at` is the index of the part's first character.
    static func units(_ text: String) -> [(at: Int, text: String)] {
        var out: [(at: Int, text: String)] = []
        var fresh = true
        for (i, c) in text.enumerated() {
            if c.isWhitespace { fresh = true; continue }
            let alone = isWideLetter(c)
            // The small signs that belong to the sound before them stay with it.
            let tail = tails.contains(c)
            let previousAlone = (out.last?.text.last).map(isWideLetter) ?? false
            if fresh || (alone && !tail) || (previousAlone && !alone && (c.isLetter || c.isNumber)) {
                out.append((at: i, text: ""))
            }
            if !out.isEmpty { out[out.count - 1].text.append(c) }
            fresh = false
        }
        return out
    }

    private static let vowels = Set("aeiouyáéíóúàèìòùäëïöüâêîôûåæøœąęаеєиіїоуюяыэё".unicodeScalars)
    private static let pauses = Set(",;:—–".unicodeScalars)

    /// A word's length in syllables, about.
    static func weight(_ word: String) -> Double {
        var sum = 0.0
        for scalar in word.unicodeScalars {
            let lower = scalar.properties.lowercaseMapping.unicodeScalars.first ?? scalar
            if vowels.contains(lower) { sum += 1 }
            else if lower.value >= 0x2E80 && lower.properties.isAlphabetic { sum += 1 }
            else if lower.properties.isAlphabetic || lower.properties.numericType != nil { sum += 0.25 }
            else if pauses.contains(lower) { sum += 0.8 }
        }
        return max(sum, 0.5)
    }

    /// Whole lines in stretches the model can hear at once, each beginning a second early. What is said first in a
    /// stretch is always looked for at its very beginning, so a stretch starts with the last line of the one before,
    /// only there to be said first. `new` is the first line taken from the stretch. `pieceCount` is per line.
    static func stretches(starts: [Double], texts: [String], seconds: Double,
                          pieceCount: (Int) -> Int) -> [(from: Double, lines: Range<Int>, new: Int)] {
        let count = starts.count
        func end(_ i: Int) -> Double { i + 1 < count ? starts[i + 1] : min(starts[i] + 8, seconds) }
        var out: [(from: Double, lines: Range<Int>, new: Int)] = []
        var new = 0
        while new < count {
            var first = new
            if let previous = (0..<new).reversed().first(where: {
                !texts[$0].trimmingCharacters(in: .whitespaces).isEmpty
            }), starts[new] - starts[previous] < 10, pieceCount(previous) + pieceCount(new) <= maxPieces {
                first = previous
            }
            let from = max(starts[first] - 1, 0)
            var pieces = (first...new).reduce(0) { $0 + pieceCount($1) }
            var next = new + 1
            while next < count, end(next) <= from + window - 0.5, pieces + pieceCount(next) <= maxPieces {
                pieces += pieceCount(next)
                next += 1
            }
            out.append((from: from, lines: first..<next, new: new))
            new = next
        }
        return out
    }

    /// The look (ln of the mean of the alignment heads): smoothed, each row made to add up, and every moment measured
    /// against how the other pieces look at it, so what stands out is whose moment it is.
    static func combine(_ head: Mat) -> Mat {
        let n = head.rows, m = head.cols
        guard n > 0, m > 0 else { return head }
        var w = [Float](repeating: 0, count: n * m)
        var near = [Float](repeating: 0, count: 7)
        for r in 0..<n {
            let base = r * m
            for c in 0..<m {
                // The middle one of seven neighbours.
                for k in 0..<7 {
                    let value = head.v[base + min(max(c + k - 3, 0), m - 1)]
                    var j = k
                    while j > 0 && near[j - 1] > value { near[j] = near[j - 1]; j -= 1 }
                    near[j] = value
                }
                w[base + c] = near[3]
            }
            var highest = -Float.infinity
            for c in 0..<m { highest = max(highest, w[base + c]) }
            var sum: Float = 0
            for c in 0..<m { w[base + c] = exp(w[base + c] - highest); sum += w[base + c] }
            for c in 0..<m { w[base + c] /= sum }
        }
        var all = Mat(rows: n, cols: m, v: [Float](repeating: 0, count: n * m))
        for c in 0..<m {
            var mean: Float = 0
            for r in 0..<n { mean += w[r * m + c] }
            mean /= Float(n)
            var spread: Float = 0
            for r in 0..<n { let d = w[r * m + c] - mean; spread += d * d }
            let sd = (spread / Float(n)).squareRoot() + 1e-6
            for r in 0..<n { all.v[r * m + c] = (w[r * m + c] - mean) / sd }
        }
        return all
    }

    /// Gives every row of `look`, in order, a stretch of its columns: the one before the line (it may get none), the
    /// pieces of the line, and what comes after. `expect`: how many columns each piece usually takes; a much shorter
    /// stretch costs, a longer one hardly (a note may be held). Returns the column each row begins at.
    static func path(_ look: Mat, expect: [Float]) -> [Int] {
        let n = look.rows, m = look.cols
        if m < n || n < 3 { return (0..<n).map { $0 * max(m - 1, 0) / max(n, 2) } }
        func sums(_ r: Int) -> [Float] {
            var s: [Float] = [0]
            s.reserveCapacity(m + 1)
            var total: Float = 0
            for x in look.row(r) { total += x; s.append(total) }
            return s
        }
        // best[c]: the most the rows so far can get when the last of them ends at column c.
        var best = sums(0)
        var back = [Int32](repeating: 0, count: n * (m + 1))
        for r in 1..<(n - 1) {
            let s = sums(r)
            let e = max(expect[r - 1], 1)
            let cost: [Float] = (0...min(longest, m)).map { d in
                if d == 0 { return 1e6 }
                let x = log(Float(d) / e)
                return x * x * (x < 0 ? 4 : 0.1)
            }
            var now = [Float](repeating: -.infinity, count: m + 1)
            for c in r...(m - (n - 1 - r)) {
                var top = -Float.infinity
                var at = c - 1
                for a in max(c - longest, 0)..<c {
                    let x = best[a] - s[a] - cost[c - a]
                    if x > top { top = x; at = a }
                }
                now[c] = top + s[c]
                back[r * (m + 1) + c] = Int32(at)
            }
            best = now
        }
        let s = sums(n - 1)
        var c = 0
        for a in 0...m where best[a] - s[a] >= best[c] - s[c] { c = a }
        var out = [Int](repeating: 0, count: n)
        out[n - 1] = c
        for r in stride(from: n - 2, through: 1, by: -1) {
            c = Int(back[r * (m + 1) + c])
            out[r] = c
        }
        return out
    }

    private static func middle(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let v = values.sorted()
        return v.count % 2 == 1 ? v[v.count / 2] : (v[v.count / 2 - 1] + v[v.count / 2]) / 2
    }

    /// When each part of each line begins, and when what comes after the line does (seconds). `starts`/`ends`: where
    /// the lines are thought to be, give or take `slack`; `pace`: how long a syllable usually is.
    static func begin(_ parts: [Part], sung: [[(at: Int, text: String)]], starts: [Double], ends: [Double],
                      slack: Double, pace: Double) -> (found: [[Found]], after: [Double]) {
        var found = [[Found]](repeating: [], count: sung.count)
        var after = [Double](repeating: .nan, count: sung.count)
        for part in parts {
            let m = part.look.cols
            for k in part.lines {
                guard let a = part.of.firstIndex(where: { $0.line == k }),
                      let last = part.of.lastIndex(where: { $0.line == k }) else { continue }
                let b = last + 1
                func column(_ t: Double) -> Int { Int(max((t - part.from) * Double(looks), 0)) }
                let c0 = min(column(starts[k] - slack), max(m - 2, 0))
                let c1 = min(max(column(ends[k] + slack), c0 + (b - a) * 3 + 4), m)
                if c1 < c0 + b - a + 4 { continue }
                // The piece before and the one after take the sound that is not this line's; before the very first
                // there is only quiet.
                var q = Mat(rows: b - a + 2, cols: c1 - c0, v: [])
                q.v.reserveCapacity(q.rows * q.cols)
                if a > 0 {
                    q.v += part.look.row(a - 1).dropFirst(c0).prefix(c1 - c0)
                } else {
                    q.v += [Float](repeating: -0.2, count: c1 - c0)
                }
                for r in a...b { q.v += part.look.row(r).dropFirst(c0).prefix(c1 - c0) }
                let expect: [Float] = part.of[a..<b].map { o in
                    let shared = part.of[a..<b].reduce(0) { $0 + ($1.word == o.word ? 1 : 0) }
                    return Float(max(weight(sung[k][o.word].text) / Double(shared), 0.35) * pace) * Float(looks)
                }
                let s = path(q, expect: expect)
                func time(_ c: Int) -> Double { part.from + Double(c0 + c) / Double(looks) }
                for (i, o) in part.of[a..<b].enumerated() where found[k].last?.word != o.word {
                    found[k].append((word: o.word, t: time(s[i + 1])))
                }
                after[k] = time(s[s.count - 1])
            }
        }
        return (found, after)
    }

    /// The pause before a line looks like its first word: that one is given no more than its usual length before the
    /// second. Returns how long a syllable usually is in this song (seconds).
    static func firstWords(_ found: inout [[Found]], sung: [[(at: Int, text: String)]]) -> Double {
        var each: [Double] = []
        for (f, s) in zip(found, sung) where f.count > 1 {
            for i in 0..<(f.count - 1) where f[i].word > 0 {
                each.append((f[i + 1].t - f[i].t) / weight(s[f[i].word].text))
            }
        }
        let pace = each.isEmpty ? 0.25 : min(max(middle(each), 0.08), 0.6)
        for k in found.indices where found[k].count > 1 && found[k][0].word == 0 {
            let next = found[k][1].t
            found[k][0].t = min(max(found[k][0].t, next - weight(sung[k][0].text) * pace - 0.1), next - 0.06)
        }
        return pace
    }

    /// The language where the letters give it away (the model mixes up neighbours).
    static func writtenIn(_ text: String) -> String? {
        var uk = 0, ru = 0, ja = 0, ko = 0, zh = 0
        for scalar in text.lowercased().unicodeScalars {
            if "іїєґ".unicodeScalars.contains(scalar) { uk += 1 }
            if "ыэъё".unicodeScalars.contains(scalar) { ru += 1 }
            if (0x3040...0x30FF).contains(scalar.value) { ja += 1 }
            if (0xAC00...0xD7A3).contains(scalar.value) { ko += 1 }
            if (0x4E00...0x9FFF).contains(scalar.value) { zh += 1 }
        }
        return uk > 2 ? "uk" : ru > 2 ? "ru" : ja > 2 ? "ja" : ko > 2 ? "ko" : zh > 8 ? "zh" : nil
    }

    /// Are the words heard at all? `sure`: for every piece, how likely the model was to say it by itself. With another
    /// song's words, or no singing, few are.
    static func heard(sure: [Float], english: Bool) -> Bool {
        let share = Double(sure.filter { $0 > 0.1 }.count) / Double(max(sure.count, 1))
        return sure.count >= 20 && share >= (english ? 0.4 : 0.13)
    }

    /// From the looks to the times of the words, line by line; nil where a line got none.
    static func settle(_ parts: [Part], starts: [Double], texts: [String]) -> [Times?] {
        let n = starts.count
        let sung = texts.map(units)
        let ends = (0..<n).map { $0 + 1 < n ? starts[$0 + 1] : starts[$0] + 8 }
        // First freely: how far from their given times the lines really are in this recording…
        var rough = begin(parts, sung: sung, starts: starts, ends: ends, slack: 0.8, pace: 0.22).found
        let pace = firstWords(&rough, sung: sung)
        let off: [Double?] = (0..<n).map { k in
            rough[k].first.flatMap { $0.word == 0 ? $0.t - starts[k] : nil }
        }
        // …as the lines around agree on (one line alone may be mistaken)…
        let near = (0..<n).map { k in middle(off[max(k - 4, 0)..<min(k + 5, n)].compactMap { $0 }) }
        let shifted = (0..<n).map { starts[$0] + near[$0] }
        let shiftedEnds = (0..<n).map { ends[$0] + near[min($0 + 1, n - 1)] }
        // …then every line close to its place.
        let second = begin(parts, sung: sung, starts: shifted, ends: shiftedEnds, slack: 0.3, pace: pace)
        var found = second.found
        let after = second.after
        _ = firstWords(&found, sung: sung)

        func ms(_ t: Double) -> Int { Int(max(t * 1000 - late * 1000, 0).rounded()) }
        var out: [Times?] = []
        var previousLine: Int?
        for k in 0..<n {
            // The marks of the line in order: word starts, and the ends that are not the next word's start.
            var marks: [(time: Int, word: Int, isEnd: Bool)] = []
            for (i, f) in found[k].enumerated() {
                let isLast = i + 1 == found[k].count
                let next = isLast ? after[k] : found[k][i + 1].t
                // To know a word's end from a pause after it.
                let long = weight(sung[k][f.word].text) * pace
                // Sung until the next word, unless that is far off: then the word ends and the fill waits.
                let end = next - f.t > 2.6 * long + 0.35 ? f.t + max(1.9 * long, 0.35) : next
                marks.append((ms(f.t), f.word, false))
                if end < next || isLast { marks.append((max(ms(end), ms(f.t) + 60), f.word, true)) }
            }
            var lineTime = marks.first?.time ?? ms(shifted[k] + late)
            // Lines stay in order whatever was found.
            if let previousLine, lineTime < previousLine {
                let d = previousLine - lineTime
                lineTime += d
                for i in marks.indices { marks[i].time += d }
            }
            previousLine = lineTime
            guard !found[k].isEmpty, found[k].count == sung[k].count else { out.append(nil); continue }
            for i in marks.indices.dropFirst() { marks[i].time = max(marks[i].time, marks[i - 1].time) }
            var begins = [Double](repeating: 0, count: sung[k].count)
            var finishes = [Double?](repeating: nil, count: sung[k].count)
            for mark in marks {
                if mark.isEnd { finishes[mark.word] = Double(mark.time) / 1000 }
                else { begins[mark.word] = Double(mark.time) / 1000 }
            }
            let done = begins.indices.map { i -> Double in
                let next = i + 1 < begins.count ? begins[i + 1] : begins[i]
                return max(finishes[i] ?? next, begins[i] + 0.06)
            }
            out.append((starts: begins, ends: done))
        }
        return out
    }

    /// Takes the times away from lines the model clearly did not hear. `sure` runs along the pieces of all parts.
    static func dropUnheard(_ times: [Times?], parts: [Part], sure: [Float]) -> [Times?] {
        var total = [Int](repeating: 0, count: times.count)
        var clear = total
        var at = 0
        for part in parts {
            for o in part.of {
                if o.line < times.count, at < sure.count {
                    total[o.line] += 1
                    if sure[at] > 0.1 { clear[o.line] += 1 }
                }
                at += 1
            }
        }
        return times.indices.map { k in
            total[k] >= 3 && Double(clear[k]) / Double(total[k]) < lineSure ? nil : times[k]
        }
    }
}
