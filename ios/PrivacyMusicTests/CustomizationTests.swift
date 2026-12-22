import XCTest
@testable import PrivacyMusic

final class CustomizationTests: XCTestCase {
    func testDefaultOrderIsTheBuiltInOne() {
        XCTAssertEqual(HomeSection.visible(order: "", hidden: ""), HomeSection.allCases)
    }

    func testSavedOrderKeepsNewSectionsInPlace() {
        // Saved before "pins" and "added" existed, with a section that no longer does.
        let order = HomeSection.order("liked,quick,gone,mixes,picks,discoveries,related,recent")
        XCTAssertEqual(order, [.liked, .added, .quick, .pins, .mixes, .picks, .discoveries, .related, .recent])
    }

    func testHidingAndShowing() {
        var hidden = HomeSection.setting("mixes", shown: false, in: "")
        hidden = HomeSection.setting(HomeSection.youtube, shown: false, in: hidden)
        XCTAssertFalse(HomeSection.visible(order: "", hidden: hidden).contains(.mixes))
        hidden = HomeSection.setting("mixes", shown: true, in: hidden)
        XCTAssertEqual(HomeSection.hidden(hidden), [HomeSection.youtube])
    }
}
