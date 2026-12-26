import XCTest
@testable import PrivacyMusic

final class MixHealthTests: XCTestCase {
    func testBeatsMustBeWhereTheyWere() {
        let golden = Array(stride(from: 0, to: 1500, by: 25))
        XCTAssertTrue(MixHealth.beatsAgree(golden.map { $0 + 1 }, golden))
        XCTAssertFalse(MixHealth.beatsAgree([0], golden))
        XCTAssertFalse(MixHealth.beatsAgree(Array(0..<1500), golden))
        XCTAssertFalse(MixHealth.beatsAgree(golden.map { $0 + 8 }, golden))
    }

    func testAVoiceThatIsNothingOrHugeIsOff() {
        let golden = [[100.0, 200], [300, 400]]
        XCTAssertLessThanOrEqual(MixHealth.vocalsApart([[104, 196], [300, 410]], golden), 0.15)
        XCTAssertGreaterThan(MixHealth.vocalsApart([[0, 0], [0, 0]], golden), 0.15)
        XCTAssertGreaterThan(MixHealth.vocalsApart([], golden), 0.15)
    }

    func testAGoodVerdictIsNotCheckedAgain() {
        let runner = MixHealth.runner
        defer {
            MixHealth.runner = runner
            UserDefaults.standard.removeObject(forKey: MixHealth.key)
            MixHealth.forget()
        }
        UserDefaults.standard.removeObject(forKey: MixHealth.key)
        MixHealth.forget()
        var runs = 0
        MixHealth.runner = { runs += 1; return true }
        XCTAssertTrue(MixHealth.healthy())
        MixHealth.forget()
        XCTAssertTrue(MixHealth.healthy())
        XCTAssertEqual(runs, 1)
    }
}
