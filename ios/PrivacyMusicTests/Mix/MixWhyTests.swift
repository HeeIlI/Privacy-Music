import XCTest
@testable import PrivacyMusic

final class MixWhyTests: XCTestCase {
    /// The names are what a diagnostics report is searched for.
    func testNamesAreStable() {
        XCTAssertEqual(MixWhy.allCases.map(\.rawValue), [
            "mixOff", "notEligible", "albumNeighbours", "sameAlbumNotNeighbours", "noFileA", "noFileB",
            "mobileBlocked", "hot", "analysisLate", "mapDSP", "modelsUnhealthy", "noPlan4", "tooLate",
            "bridgeFailed", "noTap", "notBuffered", "onPrefix", "mix4", "oldMix", "noPlan", "analysisFailed", "modelsWaiting"])
    }

    func testARepeatedLineIsWrittenOnce() {
        XCTAssertTrue(MixWhy.log(.hot, tag: "t1"))
        XCTAssertFalse(MixWhy.log(.hot, tag: "t1"))
        XCTAssertTrue(MixWhy.log(.mix4, tag: "t1", extra: ["style": "mashup"]))
        XCTAssertTrue(MixWhy.log(.hot, tag: "t1"))
    }
}
