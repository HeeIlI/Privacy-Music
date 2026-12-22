import XCTest
@testable import PrivacyMusic

final class DiagLogTests: XCTestCase {
    func testRingKeepsTheNewestAndTagsDependOnTheSession() {
        let log = DiagLog(salt: "a")
        for i in 0..<(DiagLog.capacity + 5) { log.add("e", ["i": "\(i)"]) }
        XCTAssertEqual(log.events.count, DiagLog.capacity)
        XCTAssertEqual(log.events.first?.fields["i"], "5")
        XCTAssertEqual(log.events.last?.fields["i"], "\(DiagLog.capacity + 4)")
        XCTAssertEqual(log.tag("dQw4w9WgXcQ"), log.tag("dQw4w9WgXcQ"))
        XCTAssertNotEqual(log.tag("dQw4w9WgXcQ"), DiagLog(salt: "b").tag("dQw4w9WgXcQ"))
        XCTAssertEqual(log.tag("dQw4w9WgXcQ").count, 6)
    }

    func testReportHasNoAddressesOrIds() {
        let log = DiagLog(salt: "a")
        log.add("error", ["a": "https://rr1.googlevideo.com/x", "b": "192.168.1.20", "c": "videoId=abc", "d": "watch?v=abc"])
        let report = log.report(header: ["h"])
        for secret in ["googlevideo", "videoId=", "http", "watch?v=", "192.168.1.20"] {
            XCTAssertFalse(report.contains(secret), secret)
        }
    }
}
