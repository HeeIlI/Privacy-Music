import XCTest
@testable import PrivacyMusic

final class PagerDragTests: XCTestCase {
    func testRestTimerChangesOnlyWithNearestPageOrFinger() throws {
        func key(_ value: CGFloat, finger: Bool = true) throws -> PagerRest {
            PagerRest(nearest: try XCTUnwrap(PagerDrag.unfinished(value, count: 3)), finger: finger)
        }
        let first = try key(0.1)
        for i in 11...49 { XCTAssertEqual(try key(CGFloat(i) / 100), first) }
        XCTAssertNotEqual(try key(0.51), first)
        XCTAssertNotEqual(try key(0.3, finger: false), first)
        XCTAssertEqual(first.delay, .seconds(4))
        XCTAssertEqual(try key(0.3, finger: false).delay, .seconds(2))
    }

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

    func testTapAtIntermediatePageStillHasADestinationUntilFingerTakeover() {
        XCTAssertEqual(PagerDrag.unfinished(1, count: 3, target: 2), 2)
        XCTAssertEqual(PagerDrag.unfinished(1.996, count: 3, target: 2), 2)
        XCTAssertNil(PagerDrag.unfinished(1.999, count: 3, target: 2))
        XCTAssertNil(PagerDrag.unfinished(1, count: 3, target: nil))
        XCTAssertEqual(PagerDrag.unfinished(1, count: 3, target: 0), 0)
    }
}
