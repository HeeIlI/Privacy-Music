import XCTest
@testable import PrivacyMusic

final class NetBurstTests: XCTestCase {
    private func lines(_ requests: Int) -> [[String: String]] {
        let burst = Net.Burst()
        return (0..<requests).compactMap { burst.note(.catalogue, bytes: 100, at: Double($0) / 10) }
    }

    func testSixtyOneRequestsInAMinuteAreSaidOnce() {
        XCTAssertEqual(lines(61).count, 1)
        XCTAssertEqual(lines(61).first?["top"], "catalogue:61")
    }

    func testFiftyNineRequestsSayNothing() {
        XCTAssertTrue(lines(59).isEmpty)
    }
}
