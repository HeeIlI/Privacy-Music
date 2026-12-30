import XCTest
@testable import PrivacyMusic

/// A join goes where the sound ends, not where the whole seconds of the stated length do.
final class StitchLengthTests: XCTestCase {
    func testADoubledContainerGivesTheRealEnd() {
        XCTAssertEqual(TransitionPlan.soundEnd(container: 617.417, shown: 309.0), 308.7085, accuracy: 0.001)
        XCTAssertEqual(TransitionPlan.soundEnd(container: 490.172, shown: 246.0), 245.086, accuracy: 0.001)
    }

    func testAnHonestContainerStays() {
        XCTAssertEqual(TransitionPlan.soundEnd(container: 300.0, shown: 300.0), 300.0, accuracy: 0.001)
        XCTAssertEqual(TransitionPlan.soundEnd(container: nil, shown: 200.0), 200.0, accuracy: 0.001)
    }
}
