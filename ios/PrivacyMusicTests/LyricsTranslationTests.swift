import XCTest
@testable import PrivacyMusic

final class LyricsTranslationTests: XCTestCase {
    func testAnswersStandByTheirLinesAndEmptyLinesAreNotAsked() async {
        var asked: [String] = []
        let result = await LyricsTranslation.run(["one", "", "  ", "two"]) { lines in
            asked = lines
            return lines.map { $0 + "!" }
        }
        XCTAssertEqual(asked, ["one", "two"])
        XCTAssertEqual(result, [0: "one!", 3: "two!"])
    }

    func testAFailedOrShortAnswerShowsNothing() async {
        let failed = await LyricsTranslation.run(["one"]) { _ in throw URLError(.cancelled) }
        XCTAssertTrue(failed.isEmpty)
        let short = await LyricsTranslation.run(["one", "two"]) { _ in ["один"] }
        XCTAssertTrue(short.isEmpty)
    }

    func testTheSameLanguageAsTheInterfaceIsNotTranslated() {
        let english = ["I walk along the river every single morning", "and the water keeps on running to the sea"]
        XCTAssertNil(LyricsTranslation.source(of: english, target: "en"))
        XCTAssertEqual(LyricsTranslation.source(of: english, target: "uk"), "en")
        XCTAssertNil(LyricsTranslation.source(of: ["", " "], target: "uk"))
        XCTAssertEqual(LyricsTranslation.target("zh"), "zh-Hans")
    }
}
