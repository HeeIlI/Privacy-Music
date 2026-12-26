import XCTest
@testable import PrivacyMusic

final class QueueLayoutTests: XCTestCase {
    func testUpNextStandsAfterThePlayingSong() {
        XCTAssertEqual(PhoneQueueLayout.order(count: 5, shown: 2), [0, 1, 2, nil, 3, 4])
        XCTAssertEqual(PhoneQueueLayout.order(count: 5, shown: 4), [0, 1, 2, 3, 4])
        XCTAssertEqual(PhoneQueueLayout.order(count: 0, shown: 0), [])
    }
}
