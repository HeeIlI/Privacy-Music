import XCTest
@testable import PrivacyMusic

final class ProfileLayoutTests: XCTestCase {
    @MainActor func testADuetUsesTheFirstArtist() {
        XCTAssertEqual(AccountView.lead("P & Q"), "P")
        XCTAssertEqual(AccountView.lead("Lady Gaga, Bruno Mars"), "Lady Gaga")
        XCTAssertEqual(AccountView.lead("Queen"), "Queen")
    }
}
