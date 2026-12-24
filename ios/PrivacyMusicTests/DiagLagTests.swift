import XCTest
@testable import PrivacyMusic

final class DiagLagTests: XCTestCase {
    func testLagIsWrittenOnceInTenSecondsAndAlwaysCounted() {
        let ping = DiagPing(), log = DiagLog(salt: "s", now: { 0 })
        for second in 0..<20 { DiagSystem.noteLag(0.15, at: Double(second) / 10, ping: ping, log: log) }
        XCTAssertEqual(log.events.filter { $0.kind == "lag" }.count, 1)
        XCTAssertEqual(log.totals["lag"], 20)
        DiagSystem.noteLag(0.15, at: 10.5, ping: ping, log: log)
        XCTAssertEqual(log.events.filter { $0.kind == "lag" }.count, 2)
    }
}
