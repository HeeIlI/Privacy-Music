import XCTest
@testable import PrivacyMusic

final class LRCLibTests: XCTestCase {
    func testTitleCleanup() {
        XCTAssertEqual(LRCLib.clean("Halo (Live)"), "Halo")
        XCTAssertEqual(LRCLib.clean("Song - 2011 Remaster"), "Song")
        XCTAssertEqual(LRCLib.clean("The Scientist"), "The Scientist")
    }
}
