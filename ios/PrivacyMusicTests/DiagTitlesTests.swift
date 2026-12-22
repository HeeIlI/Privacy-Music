import XCTest
@testable import PrivacyMusic

final class DiagTitlesTests: XCTestCase {
    func testReportWithoutTheSwitchHasNoTitles() {
        let log = DiagLog(salt: "s", now: { 0 })
        log.add("start", ["title": "Secret Song", "song": "ab"])
        let report = log.report(header: ["h"], titles: false)
        XCTAssertFalse(report.contains("title="))
        XCTAssertFalse(report.contains("titles=on"))
        let full = log.report(header: ["h"], titles: true)
        XCTAssertTrue(full.contains("title=Secret"))
        XCTAssertTrue(full.contains("titles=on"))
    }

    func testTheSwitchExpires() {
        let defaults = UserDefaults(suiteName: "diag-titles-test")!
        defaults.removePersistentDomain(forName: "diag-titles-test")
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        defaults.set(true, forKey: DiagLog.titlesKey)
        XCTAssertFalse(DiagLog.titlesOn(defaults, now: now))
        defaults.set(now.timeIntervalSince1970 - 100, forKey: DiagLog.titlesSinceKey)
        XCTAssertTrue(DiagLog.titlesOn(defaults, now: now))
        XCTAssertFalse(DiagLog.titlesOn(defaults, now: now.addingTimeInterval(86_400)))
    }
}
