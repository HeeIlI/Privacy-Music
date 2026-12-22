import XCTest
@testable import PrivacyMusic

final class LinkScanTests: XCTestCase {
    func testScansTheOtherAddressesOfTheNetwork() {
        let list = LinkScan.neighbours(of: "192.168.1.20")
        XCTAssertEqual(list.count, 253)
        XCTAssertEqual(list.first, "192.168.1.1")
        XCTAssertFalse(list.contains("192.168.1.20"))
        XCTAssertTrue(LinkScan.neighbours(of: "fe80::1").isEmpty)
    }
}
