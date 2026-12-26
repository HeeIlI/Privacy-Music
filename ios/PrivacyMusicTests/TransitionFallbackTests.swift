import XCTest
@testable import PrivacyMusic

/// No pair with the coming song buffered ends in silence; only album neighbours are stitched.
final class TransitionFallbackTests: XCTestCase {
    private func choice(album: Bool = false, mix: Bool = true, ready: Bool = true, tap: Bool = true,
                        slider: Double = 0) -> PlayerController.TransitionChoice {
        PlayerController.choice(albumJoin: album, mixWorking: mix, standbyReady: ready, tap: tap, fadeSlider: slider)
    }

    func testTheTable() {
        XCTAssertEqual(choice(album: true), .stitch)
        XCTAssertEqual(choice(album: true, mix: false, slider: 6), .stitch)
        XCTAssertEqual(choice(), .mix)
        XCTAssertEqual(choice(tap: false), .fallbackOverlap)
        XCTAssertEqual(choice(ready: false), .plainEnd)
        XCTAssertEqual(choice(mix: false, slider: 0), .stitch)
        XCTAssertEqual(choice(mix: false, slider: 6), .fallbackOverlap)
    }
}
