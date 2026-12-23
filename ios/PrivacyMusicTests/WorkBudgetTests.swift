import XCTest
@testable import PrivacyMusic

final class WorkBudgetTests: XCTestCase {
    private func lanes(_ state: WorkState) -> [Bool] {
        [Lane.next, .ahead, .bulk, .extras].map { WorkBudget.allowed($0, state) }
    }

    func testEveryCondition() {
        XCTAssertEqual(lanes(WorkState()), [true, true, true, true])
        XCTAssertEqual(lanes(WorkState(cellular: true)), [true, true, false, true])
        XCTAssertEqual(lanes(WorkState(constrained: true)), [true, false, false, true])
        XCTAssertEqual(lanes(WorkState(lowPower: true)), [true, false, false, true])
        XCTAssertEqual(lanes(WorkState(thermal: .fair)), [true, false, false, true])
        XCTAssertEqual(lanes(WorkState(thermal: .serious)), [true, false, false, false])
        XCTAssertEqual(lanes(WorkState(background: true)), [true, false, false, false])
        XCTAssertTrue(WorkBudget.allowed(.bulk, WorkState(background: true), started: true))
        XCTAssertTrue(WorkBudget.allowed(.tap, WorkState(thermal: .critical)))
    }

    func testPacingAndBackoff() {
        var pacer = Pacer()
        let start = Date(timeIntervalSince1970: 1000)
        XCTAssertEqual(pacer.reserve(.ahead, start), 0)
        XCTAssertEqual(pacer.reserve(.ahead, start), Pacer.gap)
        XCTAssertEqual(pacer.reserve(.tap, start), 0)
        pacer.throttled(start)
        XCTAssertNil(pacer.reserve(.ahead, start.addingTimeInterval(599)))
        XCTAssertNotNil(pacer.reserve(.next, start.addingTimeInterval(599)))
        XCTAssertNotNil(pacer.reserve(.ahead, start.addingTimeInterval(601)))
        pacer.throttled(start.addingTimeInterval(700))
        XCTAssertNil(pacer.reserve(.bulk, start.addingTimeInterval(700 + 1199)))
    }

    func testSpeculativeRequestsAreLimitedAndATapComesFirst() {
        var pacer = Pacer()
        var now = Date(timeIntervalSince1970: 5000)
        for _ in 0..<Pacer.perWindow {
            XCTAssertNotNil(pacer.reserve(.ahead, now))
            now.addTimeInterval(2)
        }
        XCTAssertNil(pacer.reserve(.ahead, now))
        XCTAssertNotNil(pacer.reserve(.bulk, now))
        pacer.tapped(now.addingTimeInterval(10))
        XCTAssertEqual(pacer.reserve(.bulk, now.addingTimeInterval(10)), Pacer.quietAfterTap)
    }
}
