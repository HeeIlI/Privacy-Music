import XCTest
@testable import PrivacyMusic

final class StreamClientOrderTests: XCTestCase {
    func testTapAsksClientWithoutWindowFirst() {
        let order = StreamResolver.urgentOrder(StreamResolver.Client.all, windowed: ["tv"])
        XCTAssertEqual(order.map(\.key), ["visionos", "tv"])
    }

    func testNoWindowKeepsOrder() {
        XCTAssertEqual(StreamResolver.urgentOrder(StreamResolver.Client.all, windowed: []).map(\.key), ["tv", "visionos"])
        XCTAssertEqual(StreamResolver.urgentOrder(StreamResolver.Client.all, windowed: ["tv", "visionos"]).map(\.key),
                       ["tv", "visionos"])
    }
}
