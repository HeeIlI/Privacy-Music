import XCTest
@testable import PrivacyMusic

final class WordAlignMathTests: XCTestCase {
    private func timed(_ word: String, _ start: Double, _ probability: Double = 0.9) -> WordAlignMath.Timed {
        .init(word: word, start: start, probability: probability)
    }

    func testSplitJoinsBackToTheLine() {
        for text in ["Hello bright world", "Ти — мій  дім", " leading", "one", "trailing "] {
            XCTAssertEqual(WordAlignMath.split(text).joined(), text)
        }
        XCTAssertEqual(WordAlignMath.split("Hello bright world"), ["Hello ", "bright ", "world"])
    }

    func testMatchJoinedAndSplitWords() throws {
        let joined = try XCTUnwrap(WordAlignMath.match(["I ", "don't ", "know"],
                                                       whisper: [timed(" I", 1), timed(" don", 2), timed("'t", 2.2), timed(" know", 3)]))
        XCTAssertEqual(joined.map(\.start), [1, 2, 3])
        let merged = try XCTUnwrap(WordAlignMath.match(["oh ", "oh"], whisper: [timed(" oh-oh", 4)]))
        XCTAssertEqual(merged.map(\.start), [4, 4])
    }

    func testMatchRefusesOtherWords() {
        XCTAssertNil(WordAlignMath.match(["one"], whisper: [timed(" one", 1), timed(" two", 2)]))
        XCTAssertNil(WordAlignMath.match(["one ", "two"], whisper: [timed(" one", 1)]))
        XCTAssertNil(WordAlignMath.match(["one"], whisper: []))
    }

    func testTrimDropsWhatWasSungAfterTheLine() {
        let heard = [timed(" one", 1), timed(" two", 2), timed(" three", 3)]
        XCTAssertEqual(WordAlignMath.trim(heard, to: ["one ", "two"]).count, 2)
    }

    func testAccept() {
        XCTAssertTrue(WordAlignMath.accept([timed("a", 10), timed("b", 11)], lineStart: 10, nextStart: 14))
        XCTAssertFalse(WordAlignMath.accept([timed("a", 10, 0.1), timed("b", 11, 0.2)], lineStart: 10, nextStart: 14))
        XCTAssertFalse(WordAlignMath.accept([timed("a", 11), timed("b", 10)], lineStart: 10, nextStart: 14))
        XCTAssertFalse(WordAlignMath.accept([timed("a", 9)], lineStart: 10, nextStart: 14))
        XCTAssertFalse(WordAlignMath.accept([timed("a", 15)], lineStart: 10, nextStart: 14))
        XCTAssertFalse(WordAlignMath.accept([], lineStart: 0, nextStart: 1))
    }

    func testWindow() {
        XCTAssertEqual(WordAlignMath.window(start: 0.2, next: 5, songEnd: 100), 0...5.5)
        XCTAssertEqual(WordAlignMath.window(start: 95, next: 105, songEnd: 100), 94.5...100)
        XCTAssertNil(WordAlignMath.window(start: 1, next: 40, songEnd: 100))
    }

    func testLanguage() {
        XCTAssertEqual(WordAlignMath.whisperLanguage(["Коли настане день", "Закінчиться війна", "Там загубив себе"]), "uk")
        XCTAssertEqual(WordAlignMath.whisperLanguage(["First things first", "I am going to say all the words"]), "en")
        XCTAssertEqual(WordAlignMath.whisperLanguage(["I have been waiting here all night for you to come home",
                                                      "мрія", "and nothing in the world will change my mind"]), "en")
    }

    func testProbabilityIsSoftmaxOverTextTokens() {
        // The fourth value is past the text vocabulary and takes no part.
        let logits: [Float] = [0, 0, Float(log(2.0)), 50]
        XCTAssertEqual(WordAlignMath.probability(of: 2, in: logits, vocabulary: 3), 0.5, accuracy: 1e-6)
        XCTAssertEqual(WordAlignMath.probability(of: 3, in: logits, vocabulary: 3), 0)
    }

    func testBrokenModelNeverPassesALine() {
        let all = [Float](repeating: .nan, count: 4)
        XCTAssertEqual(WordAlignMath.probability(of: 1, in: all, vocabulary: 4), 0)
        XCTAssertEqual(WordAlignMath.probability(of: 1, in: [1, .nan, 2, 0], vocabulary: 4), 0)
        XCTAssertEqual(WordAlignMath.probability(of: 0, in: [1, .nan, 2, 0], vocabulary: 4), 0)
        XCTAssertFalse(WordAlignMath.accept([timed("a", 10, 0)], lineStart: 10, nextStart: 14))
        XCTAssertFalse(WordAlignMath.accept([timed("a", 10, .nan)], lineStart: 10, nextStart: 14))
        XCTAssertFalse(WordAlignMath.accept([timed("a", .nan)], lineStart: 10, nextStart: 14))
        XCTAssertNil(WordAlignMath.match(["a"], whisper: []))
    }

    func testProbeCountsStepsWithNaN() {
        var probe = WordTokenProbe(prefix: [1], noTimestamps: 3, vocabulary: 3)
        probe.observe(tokens: [3, 1]) { [0, .nan, 0] }
        XCTAssertEqual(probe.stepsWithNaN, 1)
        XCTAssertEqual(probe.probabilities, [0])
    }

    func testFedPadsPhrasesAsTheExperimentDid() {
        let plain = WordAlignMath.fed(["one ", "two"], tokens: [[1], [2]], padding: [9])
        XCTAssertEqual(plain.tokens, [1, 2])
        XCTAssertEqual(plain.spoken, [true, true])
        let phrases = WordAlignMath.fed(["one, ", "two ", "three."], tokens: [[1, 5], [2], [3, 6]], padding: [9])
        XCTAssertEqual(phrases.tokens, [9, 1, 5, 9, 2, 3, 6])
        XCTAssertEqual(phrases.spoken, [false, true, true, false, true, true, true])
        let already = WordAlignMath.fed(["so... ", "no"], tokens: [[1, 9], [2]], padding: [9])
        XCTAssertEqual(already.tokens, [9, 1, 9, 2])
    }

    func testWordProbabilities() {
        XCTAssertEqual(WordAlignMath.wordProbabilities([0.2, 0.4, 0.9], counts: [2, 1])?[0] ?? 0, 0.3, accuracy: 1e-9)
        XCTAssertNil(WordAlignMath.wordProbabilities([0.2], counts: [2]))
    }

    func testProbeReadsEveryTokenOfTheLine() throws {
        // Prompt: start, language, task, no-timestamps (9), then the line's tokens 1 and 2.
        let prompt = [6, 7, 8, 9, 1, 2]
        var probe = WordTokenProbe(prefix: [1, 2], noTimestamps: 9, vocabulary: 3)
        for step in 0..<prompt.count {
            // Only the step before a line token matters: it favours that token.
            var logits: [Float] = [0, 0, 0]
            if step == 3 { logits[1] = 10 }
            if step == 4 { logits[2] = 10 }
            probe.observe(tokens: prompt) { logits }
        }
        let found = try XCTUnwrap(probe.probabilities)
        XCTAssertEqual(found.count, 2)
        XCTAssertGreaterThan(found[0], 0.99)
        XCTAssertGreaterThan(found[1], 0.99)
    }

    func testProbeGivesNothingWhenItDidNotSeeTheLine() {
        var probe = WordTokenProbe(prefix: [1, 2], noTimestamps: 9, vocabulary: 3)
        probe.observe(tokens: [6, 7, 8, 9, 2, 2]) { [0, 0, 0] }
        XCTAssertNil(probe.probabilities)
    }
}

final class WordAlignLinesTests: XCTestCase {
    private func line(_ text: String, _ start: Double) -> PhoneLyrics.Line { .init(text: text, start: start) }

    func testFewSureLinesLeaveTheWholeSongAsItWas() {
        let lines = [line("one two", 1), line("three", 5), line("four", 9)]
        func filled(_ starts: [[Double]?]) -> [PhoneLyrics.Line]? {
            WordAlignMath.lines(lines, with: starts, ends: starts.map { $0?.map { $0 + 0.5 } })
        }
        XCTAssertNil(filled([[1, 2], nil, nil]))
        XCTAssertNil(filled([nil, nil, nil]))
        XCTAssertNil(filled([[1, 2]]))
        XCTAssertNotNil(filled([[1, 2], [5], nil]))
    }

    func testTheLastWordDoesNotCrawlAcrossAPause() throws {
        let result = try XCTUnwrap(WordAlignMath.lines([line("go on", 1), line("again", 20)],
                                                       with: [[1, 1.5], [20]], ends: [[1.5, 2.4], [21]]))
        let words = try XCTUnwrap(result[0].words)
        XCTAssertEqual(words.map(\.text), ["go", "on", ""])
        XCTAssertEqual(try XCTUnwrap(words.last).start, 2.4, accuracy: 0.001)
        XCTAssertEqual(SungText.fraction("go on", timed: words, start: 1, end: 20, at: 3), 1, accuracy: 0.001)
    }

    func testAPauseInsideALineMakesTheFillWait() throws {
        let result = try XCTUnwrap(WordAlignMath.lines([line("go on", 1)], with: [[1, 4]], ends: [[1.5, 4.5]]))
        let words = try XCTUnwrap(result[0].words)
        XCTAssertEqual(words.map(\.text), ["go", "", "on", ""])
        XCTAssertEqual(SungText.fraction("go on", timed: words, start: 1, end: 9, at: 2), 3.0 / 5, accuracy: 0.001)
    }
}
