import XCTest
@testable import PrivacyMusic

final class PagerDragTests: XCTestCase {
    func testTheFingerIsClampedToTheBar() {
        XCTAssertEqual(PagerDrag.position(x: -50, width: 300, count: 3), 0)
        XCTAssertEqual(PagerDrag.position(x: 150, width: 300, count: 3), 1)
        XCTAssertEqual(PagerDrag.position(x: 900, width: 300, count: 3), 2)
        XCTAssertEqual(PagerDrag.position(x: 10, width: 0, count: 3), 0)
    }
}
