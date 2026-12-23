import XCTest
@testable import PrivacyMusic

final class NetworkMoveTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    func testFlappingInterfacesAreNotAMove() {
        var move = NetworkMove()
        XCTAssertFalse(move.seen("wifi", now: start))
        for step in 0..<10 {
            _ = move.seen(step % 2 == 0 ? "cellular" : "wifi", now: start.addingTimeInterval(Double(step) * 0.2))
        }
        XCTAssertNil(move.due(now: start.addingTimeInterval(10)))
    }

    func testAMoveIsReportedOnceAfterItSettles() {
        var move = NetworkMove()
        _ = move.seen("wifi", now: start)
        XCTAssertTrue(move.seen("cellular", now: start))
        XCTAssertEqual(move.due(now: start.addingTimeInterval(1)) ?? -1, NetworkMove.settle - 1, accuracy: 0.001)
        XCTAssertEqual(move.due(now: start.addingTimeInterval(NetworkMove.settle)), 0)
        XCTAssertNil(move.due(now: start.addingTimeInterval(NetworkMove.settle + 1)))
    }

    func testMovesAreAtLeastAMinuteApart() {
        var move = NetworkMove()
        _ = move.seen("wifi", now: start)
        _ = move.seen("cellular", now: start)
        XCTAssertEqual(move.due(now: start.addingTimeInterval(5)), 0)
        _ = move.seen("wifi", now: start.addingTimeInterval(10))
        XCTAssertEqual(move.due(now: start.addingTimeInterval(15)) ?? -1, NetworkMove.gap - 10, accuracy: 0.001)
        XCTAssertEqual(move.due(now: start.addingTimeInterval(65)), 0)
    }

    func testLosingTheNetworkIsNotAMove() {
        var move = NetworkMove()
        _ = move.seen("wifi", now: start)
        XCTAssertFalse(move.seen("", now: start.addingTimeInterval(1)))
        XCTAssertFalse(move.seen("wifi", now: start.addingTimeInterval(2)))
    }
}
