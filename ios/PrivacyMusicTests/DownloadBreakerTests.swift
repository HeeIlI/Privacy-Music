import XCTest
@testable import PrivacyMusic

final class DownloadBreakerTests: XCTestCase {
    func testThreeRefusalsStop() {
        var breaker = DownloadBreaker()
        XCTAssertEqual(breaker.failed(forbidden: true), .go)
        XCTAssertEqual(breaker.failed(forbidden: true), .go)
        XCTAssertEqual(breaker.failed(forbidden: true), .stop)
    }

    func testSuccessResets() {
        var breaker = DownloadBreaker()
        _ = breaker.failed(forbidden: true)
        _ = breaker.failed(forbidden: true)
        breaker.succeeded()
        XCTAssertEqual(breaker.failed(forbidden: true), .go)
    }

    func testFiveFailuresOfAnyKindStop() {
        var breaker = DownloadBreaker()
        for _ in 0..<4 { XCTAssertEqual(breaker.failed(forbidden: false), .go) }
        XCTAssertEqual(breaker.failed(forbidden: false), .stop)
    }

    func testForbiddenAndIssuer() throws {
        XCTAssertTrue(StreamResolver.isForbidden(Net.HTTPError(code: 403)))
        XCTAssertFalse(StreamResolver.isForbidden(Net.HTTPError(code: 429)))
        XCTAssertFalse(StreamResolver.isForbidden(URLError(.timedOut)))
        let url = try XCTUnwrap(URL(string: "https://x.googlevideo.com/videoplayback?c=TVHTML5&itag=140&ip=2001%3Adb8%3A%3A1"))
        XCTAssertEqual(StreamResolver.issuer(of: url), "TVHTML5")
        let report = StreamResolver.mediaReport(url, lane: "play", refreshed: false)
        XCTAssertEqual(report["ipv"], "6")
        XCTAssertEqual(report["itag"], "140")
        XCTAssertFalse(report.values.contains { $0.contains("db8") })
    }

    func testTheRefusedClientGoesLast() {
        let order = StreamResolver.order(StreamResolver.Client.all, blocked: [], avoiding: "TVHTML5")
        XCTAssertEqual(order.map(\.name), ["VISIONOS", "TVHTML5"])
    }
}
