import XCTest
@testable import PrivacyMusic

final class HomeLayoutTests: XCTestCase {
    private func tile(_ ref: String, large: Bool = false) -> HomeTile {
        HomeTile(kind: .playlist, ref: ref, title: ref, large: large)
    }

    private func refs(_ rows: [[HomeTile]]) -> [[String]] { rows.map { $0.map(\.ref) } }

    func testAnOddCountLeavesTheLastTileAWholeRow() {
        XCTAssertEqual(refs(HomeTiles.rows([tile("a"), tile("b"), tile("c")], columns: 2)), [["a", "b"], ["c"]])
    }

    func testALargeTileTakesARow() {
        let rows = HomeTiles.rows([tile("a"), tile("b", large: true), tile("c"), tile("d")], columns: 2)
        XCTAssertEqual(refs(rows), [["a"], ["b"], ["c", "d"]])
    }

    func testTilesAreSavedInOrderAndNothingSavedMeansAutomatic() {
        let tiles = [tile("b", large: true), HomeTile(kind: .liked), tile("a")]
        XCTAssertEqual(HomeTiles.decode(HomeTiles.encode(tiles)), tiles)
        XCTAssertNil(HomeTiles.decode(""))
    }

    func testSectionStyleIsKept() {
        let once = HomeTiles.toggling("recent", in: "")
        XCTAssertTrue(HomeTiles.listSections(once).contains("recent"))
        XCTAssertFalse(HomeTiles.listSections(HomeTiles.toggling("recent", in: once)).contains("recent"))
    }
}
