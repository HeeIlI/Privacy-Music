import XCTest
@testable import PrivacyMusic

final class OncePerTurnTests: XCTestCase {
    @MainActor
    func testFiveRequestsRunOnceAndTheNextTurnRunsAgain() async throws {
        let turn = OncePerTurn()
        var runs = 0
        for _ in 0..<5 { turn.request { runs += 1 } }
        XCTAssertEqual(runs, 0, "not within this turn")
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(runs, 1)
        turn.request { runs += 1 }
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(runs, 2)
    }
}
