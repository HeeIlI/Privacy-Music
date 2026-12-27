import XCTest
import UIKit
@testable import PrivacyMusic

/// A tap on the tab bar turns the pager's own scroll view.
@MainActor
final class PagerScrollerTests: XCTestCase {
    func testTurnsTheScrollViewAroundTheProbe() {
        XCTAssertEqual(PagerScroller.offset(index: 2, width: 393), CGPoint(x: 786, y: 0))
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 393, height: 800))
        scroll.contentSize = CGSize(width: 1179, height: 800)
        let probe = UIView()
        scroll.addSubview(probe)
        let scroller = PagerScroller()
        XCTAssertFalse(scroller.turn(to: 1, animated: false), "no pages yet")
        scroller.probe = probe
        XCTAssertTrue(scroller.turn(to: 1, animated: false))
        XCTAssertEqual(scroll.contentOffset.x, 393)
        XCTAssertTrue(scroller.at(1))
        scroll.contentOffset.x = 221
        XCTAssertFalse(scroller.at(1))
        XCTAssertFalse(scroller.at(0))
    }
}
