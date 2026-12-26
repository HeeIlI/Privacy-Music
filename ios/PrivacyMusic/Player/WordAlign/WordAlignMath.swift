import Foundation
import NaturalLanguage

/// The arithmetic of word alignment, apart from the model. The thresholds come from the experiment on
/// JamendoLyrics (PLAN-ios-lyrics-words §1); do not change them without a new one.
enum WordAlignMath {
    struct Timed: Equatable {
        let word: String
        let start: Double
        let probability: Double
    }

    /// From the experiment: a line is taken when the mean probability of its words is at least this.
    static let minProbability = 0.20
    /// From the experiment: how far a word may lie outside its line.
    static let slack = 0.6
    /// From the experiment: sound heard before and after the line.
    static let margin = 0.5
    /// The model reads 30 s at once; a longer line is left as it is.
    static let longestWindow = 28.0

    /// The words of a line as PhoneLyrics.Word wants them: each with the space after it, so joined == text.
    static func split(_ text: String) -> [String] {
        var words: [String] = []
        var current = ""
        var spaced = false
        for character in text {
            if character.isWhitespace {
                current.append(character)
                spaced = current.contains { !$0.isWhitespace }
            } else {
                if spaced {
                    words.append(current)
                    current = ""
                    spaced = false
                }
                current.append(character)
            }
        }
        if !current.isEmpty { words.append(current) }
        return words
    }

    /// The experiment's aligner (stable-ts 2.19 `align`: presplit and gap_padding " ...") put this before a line with
    /// punctuation and after each word ending with it. The threshold was measured on those probabilities.
    static let gapPadding = " ..."
    private static let phraseEnds = Set("\"'.。,，!！?？:：”)]}、")

    /// What the model is fed for a line: the words' tokens with the padding between phrases, and for each fed token
    /// whether it belongs to a word.
    static func fed(_ words: [String], tokens: [[Int]], padding: [Int]) -> (tokens: [Int], spoken: [Bool]) {
        let ends = words.indices.filter { words[$0].last(where: { !$0.isWhitespace }).map(phraseEnds.contains) ?? false }
        let starts: Set<Int> = ends.isEmpty ? [] : Set([0] + ends.map { $0 + 1 })
        var result: [Int] = []
        var spoken: [Bool] = []
        for (index, word) in tokens.enumerated() {
            if starts.contains(index), !padding.isEmpty, !word.starts(with: padding),
               index == 0 || !tokens[index - 1].reversed().starts(with: padding.reversed()) {
                result += padding
                spoken += padding.map { _ in false }
            }
            result += word
            spoken += word.map { _ in true }
        }
        return (result, spoken)
    }

    /// Letters and digits only, lower case (as squash on Android).
    static func squash(_ s: String) -> String {
        s.filter { $0.isLetter || $0.isNumber }.lowercased()
    }

    /// Whisper's words up to where the line's letters end: what the model sang on after the line is dropped.
    static func trim(_ whisper: [Timed], to words: [String]) -> [Timed] {
        let wanted = words.reduce(0) { $0 + squash($1).count }
        var have = 0
        var kept: [Timed] = []
        for piece in whisper {
            if have >= wanted { break }
            kept.append(piece)
            have += squash(piece.word).count
        }
        return kept
    }

    /// One timing for each of the line's words. Whisper may split or join words differently, so letters are matched,
    /// not words. nil when the two do not say the same from the first letter to the last.
    static func match(_ words: [String], whisper: [Timed]) -> [Timed]? {
        var letters: [(character: Character, piece: Int)] = []
        for (index, piece) in whisper.enumerated() {
            letters += squash(piece.word).map { (character: $0, piece: index) }
        }
        guard !letters.isEmpty else { return nil }
        var at = 0
        var result: [Timed] = []
        for word in words {
            let wanted = Array(squash(word))
            if wanted.isEmpty {
                // A dash or a note sign: it starts with what comes next.
                let piece = whisper[letters[min(at, letters.count - 1)].piece]
                result.append(Timed(word: word, start: piece.start, probability: piece.probability))
                continue
            }
            guard at + wanted.count <= letters.count,
                  zip(wanted, letters[at..<at + wanted.count]).allSatisfy({ $0.0 == $0.1.character }) else { return nil }
            let pieces = Set(letters[at..<at + wanted.count].map { $0.piece }).sorted()
            let probability = pieces.reduce(0) { $0 + whisper[$1].probability } / Double(pieces.count)
            result.append(Timed(word: word, start: whisper[pieces[0]].start, probability: probability))
            at += wanted.count
        }
        return at == letters.count ? result : nil
    }

    /// The experiment's filter: confident enough, in order, and inside the line.
    static func accept(_ timed: [Timed], lineStart: Double, nextStart: Double) -> Bool {
        guard let first = timed.first, let last = timed.last else { return false }
        let mean = timed.reduce(0) { $0 + $1.probability } / Double(timed.count)
        guard mean >= minProbability, first.start >= lineStart - slack, last.start <= nextStart + slack else { return false }
        return zip(timed, timed.dropFirst()).allSatisfy { $1.start - $0.start >= -0.01 }
    }

    /// The sound a line is looked for in; nil when the line is too long for the model.
    static func window(start: Double, next: Double, songEnd: Double) -> ClosedRange<Double>? {
        let from = max(0, start - margin)
        let to = min(songEnd, next + margin)
        guard to > from, to - from <= longestWindow else { return nil }
        return from...to
    }

    /// The text with the saved word times on its lines. nil: fewer than half of the sung lines were found surely,
    /// and a song that changes its way of filling from line to line reads worse than one left as it was.
    static func lines(_ lines: [PhoneLyrics.Line], with times: [[Double]?]) -> [PhoneLyrics.Line]? {
        guard times.count == lines.count else { return nil }
        var sung = 0, found = 0
        let result = lines.enumerated().map { index, line -> PhoneLyrics.Line in
            guard let start = line.start, !line.text.trimmingCharacters(in: .whitespaces).isEmpty else { return line }
            sung += 1
            let words = split(line.text)
            guard let starts = times[index], !words.isEmpty, starts.count == words.count else { return line }
            found += 1
            var filled = line
            var timed = zip(words, starts).map { PhoneLyrics.Word(text: $0.0, start: $0.1) }
            // The fill runs each word up to the next one, the last up to the next line: across a pause it would
            // crawl. An empty word ends the last one where it can have been sung.
            let next = (index + 1 < lines.count ? lines[index + 1].start : nil) ?? start + 10
            if let last = timed.last {
                let end = last.start + Double(SungText.syllables(last.text)) * 0.30 + 0.6
                if end < next - 0.3 { timed.append(PhoneLyrics.Word(text: "", start: end)) }
            }
            filled.words = timed
            return filled
        }
        return found > 0 && found * 2 >= sung ? result : nil
    }

    private static let spoken: Set<String> = [
        "uk", "en", "de", "fr", "es", "pl", "it", "pt", "tr", "ja", "zh", "ko", "ru", "nl", "sv", "cs", "ro", "hu",
        "fi", "da", "no", "el", "he", "ar", "hi", "id", "vi", "th", "bg", "hr", "sk", "ca",
    ]

    /// The language of the whole text as Whisper's code, or nil.
    static func whisperLanguage(_ lines: [String]) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(lines.joined(separator: "\n"))
        guard let found = recognizer.dominantLanguage?.rawValue else { return nil }
        // "zh-Hans" and "zh-Hant" are both "zh"; Norwegian comes as "nb".
        let code = found == "nb" ? "no" : String(found.prefix(2))
        return spoken.contains(code) ? code : nil
    }

    /// The softmax probability of one token among the text tokens (below end-of-text), as openai-whisper's
    /// alignment computes it: no other filtering.
    static func probability(of token: Int, in logits: [Float], vocabulary: Int) -> Double {
        let size = min(vocabulary, logits.count)
        guard token >= 0, token < size else { return 0 }
        var highest = -Float.infinity
        for i in 0..<size where logits[i] > highest { highest = logits[i] }
        guard highest.isFinite else { return 0 }
        var total = 0.0
        for i in 0..<size { total += Double(exp(logits[i] - highest)) }
        // A model that computes NaN (seen on the Intel simulator) must not pass for a confident one.
        guard total.isFinite else { return 0 }
        return Double(exp(logits[token] - highest)) / total
    }

    /// The mean probability of each word's tokens; `counts` is how many tokens each word has.
    static func wordProbabilities(_ tokens: [Double], counts: [Int]) -> [Double]? {
        guard counts.allSatisfy({ $0 > 0 }), counts.reduce(0, +) == tokens.count else { return nil }
        var at = 0
        return counts.map { count in
            defer { at += count }
            return tokens[at..<at + count].reduce(0, +) / Double(count)
        }
    }
}

/// WhisperKit gives the words it was handed a probability of 1, so the real one is read from the logits while the
/// line is being fed to the decoder: one call for each decoding step, the step's logits predict the next token.
struct WordTokenProbe {
    let prefix: [Int]
    let noTimestamps: Int
    let vocabulary: Int
    private var step = 0
    private var found: [Double] = []
    private var broken = false
    /// Decoding steps whose logits held NaN: the model does not compute on this device.
    private(set) var stepsWithNaN = 0

    init(prefix: [Int], noTimestamps: Int, vocabulary: Int) {
        self.prefix = prefix
        self.noTimestamps = noTimestamps
        self.vocabulary = vocabulary
    }

    mutating func observe(tokens: [Int], logits: () -> [Float]) {
        let next = step + 1
        step += 1
        guard found.count < prefix.count, let marker = tokens.firstIndex(of: noTimestamps), next > marker else { return }
        let index = next - marker - 1
        // The token about to be fed must be the line's token the logits are read for.
        guard index == found.count, next < tokens.count, tokens[next] == prefix[index] else {
            broken = true
            return
        }
        let values = logits()
        if values.contains(where: { $0.isNaN }) { stepsWithNaN += 1 }
        found.append(WordAlignMath.probability(of: prefix[index], in: values, vocabulary: vocabulary))
    }

    /// One probability for each token of the line, or nil when they were not all seen.
    var probabilities: [Double]? { !broken && found.count == prefix.count ? found : nil }
}
