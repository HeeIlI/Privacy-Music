import XCTest
@testable import PrivacyMusic

final class LinkRetryTests: XCTestCase {
    func testRetryDelayGrowsAndCaps() {
        XCTAssertEqual(Link.retryDelay(after: 0), 20)
        XCTAssertEqual(Link.retryDelay(after: 1), 40)
        XCTAssertEqual(Link.retryDelay(after: 3), 160)
        XCTAssertEqual(Link.retryDelay(after: 4), 300)
        XCTAssertEqual(Link.retryDelay(after: 40), 300)
    }
}
