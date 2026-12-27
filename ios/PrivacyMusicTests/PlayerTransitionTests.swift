import XCTest
@testable import PrivacyMusic

final class PlayerTransitionTests: XCTestCase {
    @MainActor func testHostStartsEmptyAndIgnoresRedundantClose() {
        let model = PlayerTransition()
        XCTAssertFalse(model.mounted)
        model.close()
        XCTAssertFalse(model.mounted)
        XCTAssertFalse(model.shown)
    }
}
