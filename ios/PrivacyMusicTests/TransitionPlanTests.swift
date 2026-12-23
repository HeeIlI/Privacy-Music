import CoreMedia
import XCTest
@testable import PrivacyMusic

final class TransitionPlanTests: XCTestCase {
    private func kind(sameAlbum: Bool = false, fade: Double = 0, length: Double = 200, ready: Bool = true,
                      external: Bool = false, repeatOne: Bool = false) -> TransitionKind {
        TransitionPlan.kind(sameAlbum: sameAlbum, fadeSeconds: fade, length: length, nextReady: ready,
                            externalRoute: external, repeatOne: repeatOne)
    }

    func testAlbumIsStitchedEvenWithAFade() {
        XCTAssertEqual(kind(sameAlbum: true, fade: 6), .stitch)
    }

    func testDifferentAlbumsCrossfadeWhenTheFadeFits() {
        XCTAssertEqual(kind(fade: 6), .crossfade(6))
        XCTAssertEqual(kind(fade: 0), .stitch)
        XCTAssertEqual(kind(fade: 6, length: 10), .stitch)
    }

    func testPlainWhenOverlapIsImpossible() {
        XCTAssertEqual(kind(sameAlbum: true, ready: false), .plain)
        XCTAssertEqual(kind(sameAlbum: true, external: true), .plain)
        XCTAssertEqual(kind(sameAlbum: true, repeatOne: true), .plain)
        XCTAssertEqual(kind(sameAlbum: true, length: .nan), .plain)
    }

    func testStitchHostTimeIsTheRestOfTheSong() {
        let now = CMTime(seconds: 100, preferredTimescale: 1_000_000_000)
        let host = TransitionPlan.stitchHostTime(nowHost: now, position: 199.7, length: 200)
        XCTAssertEqual(host.seconds, 100.3, accuracy: 0.001)
        XCTAssertEqual(TransitionPlan.stitchHostTime(nowHost: now, position: 201, length: 200).seconds, 100,
                       accuracy: 0.001)
    }
}
