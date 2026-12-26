import XCTest
@testable import PrivacyMusic

final class MixBiquadTests: XCTestCase {
    /// How loud a sine comes out of one filter, decibels against how it went in.
    private func gain(_ kind: MixBiquad.Kind, _ value: Float, at hertz: Double) -> Double {
        let rate = 44100.0
        let z = UnsafeMutablePointer<Float>.allocate(capacity: MixBiquad.stateCount)
        z.initialize(repeating: 0, count: MixBiquad.stateCount)
        defer { z.deallocate() }
        var filter = MixBiquad(z: z)
        filter.set(kind, value: value, rate: rate)
        var before = 0.0, after = 0.0
        for n in 0..<44100 {
            let x = Float(sin(2 * .pi * hertz * Double(n) / rate))
            let y = filter.process(x, channel: 0)
            // The first tenth of a second is the filter settling.
            if n >= 4410 { before += Double(x * x); after += Double(y * y) }
        }
        return 10 * log10(after / before)
    }

    func testTheBellCutsTheMiddleAndLeavesTheEnds() {
        XCTAssertEqual(gain(.peaking, -12, at: 1000), -12, accuracy: 0.5)
        XCTAssertEqual(gain(.peaking, -12, at: 100), 0, accuracy: 1)
        XCTAssertEqual(gain(.peaking, -12, at: 8000), 0, accuracy: 1)
    }

    func testTheHighShelfCutsTheTopAndLeavesTheRest() {
        XCTAssertEqual(gain(.highShelf, -12, at: 12000), -12, accuracy: 1)
        XCTAssertEqual(gain(.highShelf, -12, at: 200), 0, accuracy: 0.5)
    }

    func testMidAndHighAreMixedLikeTheOtherSettings() {
        let half = MixParams.neutral.mixed(with: MixParams(mid: -24, high: -12), 0.5)
        XCTAssertEqual(half.mid, -12)
        XCTAssertEqual(half.high, -6)
        XCTAssertNotEqual(MixParams(mid: -1), .neutral)
    }
}
