import XCTest
@testable import PrivacyMusic

final class ProfileLayoutTests: XCTestCase {
    /// 1…9 achievements in two columns: every row is full, or it is the one last tile that spans both.
    func testAchievementsHaveNoHoles() {
        for count in 1...9 {
            let rows = EqualRowGrid.rows(count: count, columns: 2)
            XCTAssertEqual(rows.flatMap { Array($0) }, Array(0..<count))
            XCTAssertTrue(rows.dropLast().allSatisfy { $0.count == 2 }, "\(count): \(rows)")
        }
    }

    @MainActor func testADuetUsesTheFirstArtist() {
        XCTAssertEqual(AccountView.lead("P & Q"), "P")
        XCTAssertEqual(AccountView.lead("Lady Gaga, Bruno Mars"), "Lady Gaga")
        XCTAssertEqual(AccountView.lead("Queen"), "Queen")
    }
}
