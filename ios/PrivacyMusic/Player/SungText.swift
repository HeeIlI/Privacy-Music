import Foundation

/// How much of a line has been sung. With word times it follows them; without, it is an estimate by syllables.
enum SungText {
    private static let cyrillicVowels = Set("аеєиіїоуюяыэё")
    private static let latinVowels = Set("aeiouyàâäáãåéèêëíìîïóòôöõúùûüąęœæ")

    static func syllables(_ word: String) -> Int {
        var count = 0
        var inGroup = false
        for scalar in word.lowercased().unicodeScalars {
            // Japanese and Chinese: every character is a syllable.
            if (0x3040...0x30FF).contains(scalar.value) || (0x4E00...0x9FFF).contains(scalar.value) {
                count += 1
                inGroup = false
                continue
            }
            let letter = Character(scalar)
            if cyrillicVowels.contains(letter) {
                count += 1
                inGroup = false
            } else if latinVowels.contains(letter) {
                if !inGroup { count += 1 }
                inGroup = true
            } else {
                inGroup = false
            }
        }
        return max(1, count)
    }

    private static func words(_ text: String) -> [Substring] { text.split(separator: " ", omittingEmptySubsequences: true) }

    private static func weight(_ word: Substring) -> Double {
        Double(syllables(String(word))) + (word.last.map { ",;:.!?…".contains($0) } == true ? 0.5 : 0)
    }

    /// When the singing of an untimed line ends: the rest of the gap to the next line is an instrumental.
    static func sungEnd(_ text: String, start: Double, limit: Double) -> Double {
        let total = words(text).reduce(0) { $0 + syllables(String($1)) }
        return max(start + 0.1, min(limit, start + Double(total) * 0.30 + 0.6))
    }

    /// The characters of `text` that each timed word lights: from its first letter up to the next word's, so the
    /// spaces count too. Empty words light nothing; the last one takes the rest of the line. When the words are not
    /// found in the text, their own lengths.
    static func spans(_ text: String, words: [String]) -> [Int] {
        var placed: [(word: Int, offset: Int)] = []
        var cursor = text.startIndex
        for (i, word) in words.enumerated() {
            let bare = word.trimmingCharacters(in: .whitespaces)
            if bare.isEmpty { continue }
            guard let range = text.range(of: bare, range: cursor..<text.endIndex) else { return words.map(\.count) }
            placed.append((word: i, offset: text.distance(from: text.startIndex, to: range.lowerBound)))
            cursor = range.upperBound
        }
        var result = [Int](repeating: 0, count: words.count)
        for (n, one) in placed.enumerated() {
            let from = n == 0 ? 0 : one.offset
            let to = n + 1 < placed.count ? placed[n + 1].offset : text.count
            result[one.word] = to - from
        }
        return result
    }

    /// The share of the line's characters that is lit at `position`.
    static func fraction(_ text: String, timed: [PhoneLyrics.Word]?, start: Double, end: Double, at position: Double) -> Double {
        let length = text.count
        guard length > 0, position > start else { return 0 }
        guard position < end else { return 1 }
        var parts: [(characters: Int, from: Double, to: Double)] = []
        if let timed, !timed.isEmpty {
            let characters = spans(text, words: timed.map(\.text))
            for (i, word) in timed.enumerated() {
                let to = i + 1 < timed.count ? timed[i + 1].start : end
                parts.append((characters[i], word.start, max(word.start + 0.05, to)))
            }
        } else {
            let list = words(text)
            let total = list.reduce(0) { $0 + weight($1) }
            var from = start
            for (i, word) in list.enumerated() {
                let to = from + (end - start) * weight(word) / max(0.001, total)
                parts.append((word.count + (i + 1 < list.count ? 1 : 0), from, to))
                from = to
            }
        }
        var lit = 0.0
        for part in parts {
            if position >= part.to { lit += Double(part.characters); continue }
            if position > part.from { lit += Double(part.characters) * (position - part.from) / (part.to - part.from) }
            break
        }
        return min(1, max(0, lit / Double(length)))
    }
}
