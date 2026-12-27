import XCTest
@testable import PrivacyMusic

/// «Змінити порядок»: where the held song lands and what moves aside.
final class QueueReorderTests: XCTestCase {
    private let mids: [Int: CGFloat] = [2: 30, 3: 90, 4: 150, 5: 210]

    private func target(_ source: Int, _ centre: CGFloat) -> Int {
        QueueReorder.target(source: source, centre: centre, mids: mids, movable: 2..<6)
    }

    func testTargetFollowsTheCardPastEachCentre() {
        XCTAssertEqual(target(3, 90), 3)
        XCTAssertEqual(target(3, 140), 3)
        XCTAssertEqual(target(3, 160), 4)
        XCTAssertEqual(target(3, 400), 5)
        XCTAssertEqual(target(3, 40), 3)
        XCTAssertEqual(target(3, 20), 2)
    }

    func testTargetNeverGoesAboveThePlayingSong() {
        XCTAssertEqual(target(4, -500), 2)
    }

    func testTargetWithTheRowsAboveScrolledAway() {
        XCTAssertEqual(QueueReorder.target(source: 2, centre: 10, mids: [7: 60, 8: 120], movable: 2..<12), 6)
    }

    func testRowsBetweenMakeRoom() {
        XCTAssertEqual(QueueReorder.shift(of: 4, source: 2, target: 4, step: 60), -60)
        XCTAssertEqual(QueueReorder.shift(of: 5, source: 2, target: 4, step: 60), 0)
        XCTAssertEqual(QueueReorder.shift(of: 2, source: 4, target: 2, step: 60), 60)
        XCTAssertEqual(QueueReorder.shift(of: 1, source: 4, target: 2, step: 60), 0)
    }

    func testAutoplayLineChangesOnlyWhenTheSongPassesIt() {
        XCTAssertEqual(QueueReorder.boundary(5, source: 3, target: 4), 5)
        XCTAssertEqual(QueueReorder.boundary(5, source: 3, target: 5), 4)
        XCTAssertEqual(QueueReorder.boundary(5, source: 6, target: 5), 5)
        XCTAssertEqual(QueueReorder.boundary(5, source: 6, target: 4), 6)
    }

    func testSparseWindowExcludesPastAndSource() {
        XCTAssertEqual(QueueReorder.target(source: 700, centre: 150,
            mids: [1: 10, 699: 70, 700: 140, 701: 180], movable: 699..<1100), 700)
    }
}
