import XCTest
@testable import PrivacyMusic

final class PagerDragTests: XCTestCase {
    func testTheFingerIsClampedToTheBar() {
        XCTAssertEqual(PagerDrag.position(x: -50, width: 300, count: 3), 0)
        XCTAssertEqual(PagerDrag.position(x: 150, width: 300, count: 3), 1)
        XCTAssertEqual(PagerDrag.position(x: 900, width: 300, count: 3), 2)
        XCTAssertEqual(PagerDrag.position(x: 10, width: 0, count: 3), 0)
    }

    func testPagesBetweenTabsFinishOnTheNearerOne() {
        XCTAssertNil(PagerDrag.unfinished(0, count: 3))
        XCTAssertNil(PagerDrag.unfinished(1.004, count: 3))
        XCTAssertEqual(PagerDrag.unfinished(0.4, count: 3), 0)
        XCTAssertEqual(PagerDrag.unfinished(1.6, count: 3), 2)
        // The bounce past the ends settles by itself.
        XCTAssertNil(PagerDrag.unfinished(-0.3, count: 3))
        XCTAssertNil(PagerDrag.unfinished(2.3, count: 3))
    }
}
