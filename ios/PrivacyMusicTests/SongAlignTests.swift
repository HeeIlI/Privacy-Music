// Tests ported from desktop/src/align.rs of Privacy Music 3.5.0 (commit 13f3d70), GPL-3.0-or-later.
import XCTest
@testable import PrivacyMusic

final class SongAlignTests: XCTestCase {
    /// A made-up look: every row is lit on its own stretch of columns.
    private func lit(_ rows: [(Int, Int)], _ cols: Int) -> SongAlign.Mat {
        var m = SongAlign.Mat(rows: rows.count, cols: cols, v: [Float](repeating: 0, count: rows.count * cols))
        for (r, span) in rows.enumerated() {
            for c in span.0..<span.1 { m.v[r * cols + c] = 1 }
        }
        return m
    }

    func testWordsAndSigns() {
        func units(_ text: String) -> [String] { SongAlign.units(text).map { "\($0.at)\($0.text)" } }
        XCTAssertEqual(units("Can't stop, addicted"), ["0Can't", "6stop,", "12addicted"])
        XCTAssertEqual(units("無敵の笑顔で 荒らす"), ["0無", "1敵", "2の", "3笑", "4顔", "5で", "7荒", "8ら", "9す"])
        XCTAssertEqual(units("ちょっと Idol です"), ["0ちょっ", "3と", "5Idol", "10で", "11す"])
        XCTAssertTrue(units("").isEmpty && units("  ").isEmpty)
    }

    func testLanguagesByTheirLetters() {
        XCTAssertEqual(SongAlign.writtenIn("Коли настане день, закінчиться війна, і ти підеш"), "uk")
        XCTAssertEqual(SongAlign.writtenIn("Мы ждём перемен, это время, мы были"), "ru")
        XCTAssertEqual(SongAlign.writtenIn("無敵の笑顔で荒らすメディア"), "ja")
        XCTAssertNil(SongAlign.writtenIn("Hello"))
    }

    func testStretchesHoldWholeLines() {
        let starts: [Double] = [2, 12, 22, 31, 55, 100]
        let texts = ["a", "b", "c", "d", "e", "f"]
        let found = SongAlign.stretches(starts: starts, texts: texts, seconds: 110) { _ in 1 }
        XCTAssertEqual(found.map { $0.lines }, [0..<2, 2..<3, 2..<4, 4..<5, 5..<6])
        XCTAssertEqual(found.map { $0.new }, [0, 2, 3, 4, 5])
        XCTAssertEqual(found[0].from, 1)
    }

    func testStretchesStopAtTheTokenLimit() {
        let found = SongAlign.stretches(starts: [2, 5, 8], texts: ["a", "b", "c"], seconds: 40) { _ in 150 }
        XCTAssertEqual(found.map { $0.lines }, [0..<1, 1..<2, 2..<3])
    }

    func testThePathFollowsTheLight() {
        var m = lit([(0, 10), (10, 14), (14, 40), (40, 60)], 60)
        XCTAssertEqual(Array(SongAlign.path(m, expect: [5, 12]).dropFirst()), [10, 14, 40])
        // A row nothing lights still gets some of its usual time, in order.
        m = lit([(0, 20), (20, 40), (0, 0), (40, 60)], 60)
        let p = SongAlign.path(m, expect: [15, 10])
        XCTAssertTrue(p[1] == 20 && p[2] < p[3] && p[3] - p[2] >= 3, "\(p)")
        // A held note is no mistake.
        m = lit([(0, 5), (5, 105), (105, 115), (115, 130)], 130)
        XCTAssertEqual(Array(SongAlign.path(m, expect: [12, 12]).dropFirst()), [5, 105, 115])
        // Fewer columns than rows: spread out, no crash.
        XCTAssertEqual(SongAlign.path(lit([(0, 1), (0, 1), (1, 2), (1, 2)], 2), expect: [5, 5]).count, 4)
    }

    /// Six lines of two words, given 0.6 s later than they are sung; every word is lit for half a second.
    private func late() -> (parts: [SongAlign.Part], starts: [Double], texts: [String]) {
        func column(_ s: Double) -> Int { Int(s * Double(SongAlign.looks)) }
        var rows: [(Int, Int)] = []
        var of: [(line: Int, word: Int)] = []
        for i in 0..<6 {
            let t = 2.1 + Double(i) * 4
            rows.append((column(t), column(t + 0.5)))
            rows.append((column(t + 0.5), column(t + 1)))
            of.append((line: i, word: 0))
            of.append((line: i, word: 1))
        }
        rows.append((column(23.1), column(28)))
        let part = SongAlign.Part(from: 0, lines: 0..<6, pieces: [Int](repeating: 0, count: 12), of: of,
                                  look: lit(rows, column(28)))
        return ([part], (0..<6).map { 2.6 + Double($0) * 4 }, [String](repeating: "one two", count: 6))
    }

    func testLinesGivenLateAreFoundWhereTheyAre() throws {
        let song = late()
        let out = SongAlign.settle(song.parts, starts: song.starts, texts: song.texts)
        XCTAssertEqual(out.count, 6)
        for (i, line) in out.enumerated() {
            let times = try XCTUnwrap(line)
            let want = 2 + Double(i) * 4
            XCTAssertEqual(times.starts[0], want, accuracy: 0.2)
            XCTAssertEqual(times.starts[1], want + 0.5, accuracy: 0.26)
            // The pause after the line is not sung through.
            XCTAssertLessThan(times.ends[1], want + 2)
        }
    }

    func testTimesStayInOrder() {
        let song = late()
        let out = SongAlign.settle(song.parts, starts: song.starts, texts: song.texts).compactMap { $0 }
        let starts = out.flatMap { $0.starts }
        XCTAssertTrue(zip(starts, starts.dropFirst()).allSatisfy { $1 >= $0 })
        XCTAssertTrue(out.allSatisfy { zip($0.starts, $0.ends).allSatisfy { $1 >= $0 + 0.059 } })
    }

    func testEndBeforeAFarWord() throws {
        // The third word comes 4.5 s after the second, which ends on its own: the fill waits.
        func column(_ s: Double) -> Int { Int(s * Double(SongAlign.looks)) }
        let rows = [(column(1), column(1.5)), (column(1.5), column(6)), (column(6), column(6.5)),
                    (column(6.5), column(9))]
        let part = SongAlign.Part(from: 0, lines: 0..<1, pieces: [0, 0, 0],
                                  of: [(line: 0, word: 0), (line: 0, word: 1), (line: 0, word: 2)],
                                  look: lit(rows, column(9)))
        let times = try XCTUnwrap(SongAlign.settle([part], starts: [1], texts: ["one two six"])[0])
        XCTAssertLessThan(times.ends[1], times.starts[2] - 1)
        // 1.9 times the two's usual length: 1.5 syllables of at most 0.6 s.
        XCTAssertEqual(times.ends[1] - times.starts[1], 1.71, accuracy: 0.07)
    }

    func testGateNeedsTwentyPiecesAndShare() {
        XCTAssertFalse(SongAlign.heard(sure: [Float](repeating: 0.9, count: 19), english: true))
        XCTAssertTrue(SongAlign.heard(sure: [Float](repeating: 0.9, count: 20), english: true))
        let fifth = [Float](repeating: 0.9, count: 4) + [Float](repeating: 0, count: 16)
        XCTAssertFalse(SongAlign.heard(sure: fifth, english: true))
        XCTAssertTrue(SongAlign.heard(sure: fifth, english: false))
    }

    func testUnheardLineIsLeftWhole() {
        let song = late()
        let times = SongAlign.settle(song.parts, starts: song.starts, texts: song.texts)
        var sure = [Float](repeating: 0.9, count: 12)
        sure[2] = 0
        sure[3] = 0
        // Two pieces are too few to judge a line.
        XCTAssertNotNil(SongAlign.dropUnheard(times, parts: song.parts, sure: sure)[1])
        var part = song.parts[0]
        part.of = [(line: 0, word: 0), (line: 0, word: 0), (line: 0, word: 1)] + part.of.dropFirst(3)
        let dropped = SongAlign.dropUnheard(times, parts: [part], sure: [0, 0, 0] + [Float](repeating: 0.9, count: 9))
        XCTAssertNil(dropped[0])
        XCTAssertNotNil(dropped[2])
    }
}
