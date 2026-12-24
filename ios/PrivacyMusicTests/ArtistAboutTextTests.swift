import XCTest
@testable import PrivacyMusic

final class ArtistAboutTextTests: XCTestCase {
    private func parse(_ text: String) -> ArtistAbout { ArtistAboutText.parse(text, language: "uk") }

    func testNamedAddressLeavesTheText() {
        let about = parse("Шугар — український співак. Він пише пісні.\nКонцерти тут https://shugar-concert.mssg.me/")
        XCTAssertEqual(about.links.map(\.label), ["Концерти"])
        XCTAssertEqual(about.links.first?.host, "shugar-concert.mssg.me")
        XCTAssertEqual(about.lead, "Шугар — український співак.")
        XCTAssertEqual(about.paragraphs, ["Він пише пісні."])
    }

    func testThreeAddressesAndARepeat() {
        let about = parse("Text.\nhttps://a.example/x\nhttps://www.b.example\nhttps://c.example\nhttps://a.example/x")
        XCTAssertEqual(about.links.map(\.label), ["a.example", "b.example", "c.example"])
        XCTAssertEqual(about.lead, "Text.")
        XCTAssertEqual(about.paragraphs, [])
    }

    func testMailAndPhoneStayText() {
        let text = "Пишіть: mailto:fan@example.com або tel:+380000000000."
        XCTAssertEqual(parse(text).links, [])
        XCTAssertTrue(([parse(text).lead] + parse(text).paragraphs).joined(separator: " ").contains("fan@example.com"))
    }

    func testAuthorParagraphsAreKept() {
        let about = parse("Перше речення. Друге.\n\nОкремий абзац автора. Ще речення. І третє.")
        XCTAssertEqual(about.lead, "Перше речення.")
        XCTAssertEqual(about.paragraphs, ["Друге.", "Окремий абзац автора. Ще речення. І третє."])
    }

    func testLongBlockIsCutWithoutLoss() {
        let text = (1...60).map { "Це речення номер \($0) про музику та її виконавця." }.joined(separator: " ")
        let about = parse(text)
        XCTAssertTrue(about.paragraphs.allSatisfy { $0.count <= ArtistAboutText.paragraphLimit })
        XCTAssertEqual(([about.lead] + about.paragraphs).joined(separator: " "), text)
    }

    func testAddressAloneAndNothing() {
        let about = parse("https://only.example/page")
        XCTAssertTrue(about.isEmpty)
        XCTAssertEqual(about.links.count, 1)
        XCTAssertTrue(parse("").isEmpty)
        XCTAssertEqual(parse("").links, [])
    }
}
