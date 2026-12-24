import XCTest
@testable import PrivacyMusic

final class LoudnessTests: XCTestCase {
    func testTheFormula() {
        for (db, quiet, normal, loud) in [(Float(-5), Float(0.631), Float(1), Float(1)),
                                          (0, 0.355, 1, 1),
                                          (3, 0.25, 0.708, 1),
                                          (8, 0.25, 0.398, 0.562)] {
            XCTAssertEqual(LoudnessMode.quiet.scale(db), quiet, accuracy: 0.002, "quiet \(db)")
            XCTAssertEqual(LoudnessMode.normal.scale(db), normal, accuracy: 0.002, "normal \(db)")
            XCTAssertEqual(LoudnessMode.loud.scale(db), loud, accuracy: 0.002, "loud \(db)")
            XCTAssertEqual(LoudnessMode.off.scale(db), 1)
        }
        XCTAssertEqual(LoudnessMode.normal.scale(nil), 1)
        XCTAssertEqual(LoudnessMode.quiet.scale(30), 0.25)
    }

    func testTheBookKeepsTheNewestAndForgetsTheOldest() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let book = LoudnessBook(file: file, limit: 2)
        book.note("a", 1)
        book.note("b", 2)
        book.note("a", 3)
        XCTAssertEqual(book.db("a"), 3)
        book.note("c", 4)
        XCTAssertNil(book.db("a"))
        XCTAssertEqual(book.db("b"), 2)
        XCTAssertEqual(book.db("c"), 4)
    }
}
