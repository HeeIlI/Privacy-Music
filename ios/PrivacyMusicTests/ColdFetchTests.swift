import XCTest
@testable import PrivacyMusic

final class ColdFetchTests: XCTestCase {
    func testRangesCoverFileExactly() {
        let r = ColdFetch.ranges(total: 3_900_000, after: 524_288)
        XCTAssertEqual(r.first?.lowerBound, 524_288)
        XCTAssertEqual(r.last?.upperBound, 3_899_999)
        XCTAssertTrue(r.allSatisfy { $0.count <= ColdFetch.partSize })
        XCTAssertEqual(r.reduce(0) { $0 + $1.count }, 3_900_000 - 524_288)
        for (a, b) in zip(r, r.dropFirst()) { XCTAssertEqual(a.upperBound + 1, b.lowerBound) }
    }

    func testSmallFileNeedsNoMoreParts() {
        XCTAssertTrue(ColdFetch.ranges(total: 400_000, after: 400_000).isEmpty)
        XCTAssertTrue(ColdFetch.ranges(total: 100, after: 524_288).isEmpty)
    }

    func testSlowFirstPartPredictsTheRest() {
        XCTAssertEqual(ColdFetch.restSeconds(head: 500_000, seconds: 1, total: 4_000_000), 3.5, accuracy: 0.001)
        XCTAssertEqual(ColdFetch.restSeconds(head: 400_000, seconds: 1, total: 400_000), 0)
    }

    func testFewerPartsWhenSaving() {
        XCTAssertEqual(ColdFetch.parallel(energySaving: true), 2)
        XCTAssertEqual(ColdFetch.parallel(energySaving: false), 4)
    }
}
