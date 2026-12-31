import XCTest
@testable import PrivacyMusic

#if DEBUG
/// The measure behind the album sound test: it has to find each kind of hole.
final class AlbumSoundTraceTests: XCTestCase {
    /// Ten seconds in blocks of 10 ms, handed over a second ahead.
    private func blocks(silent: Range<Int> = 0..<0, late: Range<Int> = 0..<0) -> [SoundTrace.Fed] {
        (0..<1000).map { i in
            let at = Double(i) / 100
            return SoundTrace.Fed(at: at, seconds: 0.01, db: silent.contains(i) ? -90 : -12,
                                  fed: late.contains(i) ? at + 0.5 : max(0, at - 1))
        }
    }

    private func clock(stallAt: Double = 100, stall: Double = 0) -> [(at: Double, host: Double)] {
        (1..<1000).map { i in
            let at = Double(i) / 100
            return (at, 50 + at + (at >= stallAt ? stall : 0))
        }
    }

    private func measure(_ blocks: [SoundTrace.Fed], _ clock: [(at: Double, host: Double)]) -> (pcm: Double, stall: Double) {
        SoundTrace.albumSilence(blocks, clock: clock, from: 2, to: 7.5)
    }

    func testAnUnbrokenRunHasNoHole() {
        let found = measure(blocks(), clock())
        XCTAssertEqual(found.pcm, 0, accuracy: 0.001)
        XCTAssertEqual(found.stall, 0, accuracy: 0.001)
    }

    func testSilenceInTheSoundIsFound() {
        XCTAssertEqual(measure(blocks(silent: 500..<510), clock()).pcm, 0.1, accuracy: 0.001)
    }

    func testSoundHandedOverTooLateIsAHole() {
        XCTAssertEqual(measure(blocks(late: 500..<520), clock()).pcm, 0.2, accuracy: 0.001)
    }

    func testAClockThatStoodIsFound() {
        XCTAssertEqual(measure(blocks(), clock(stallAt: 5, stall: 0.2)).stall, 0.2, accuracy: 0.001)
    }

    func testNothingHeardIsOneLongHole() {
        XCTAssertEqual(measure([], clock()).pcm, 5.5, accuracy: 0.001)
        XCTAssertEqual(measure(blocks(), []).pcm, 5.5, accuracy: 0.001)
    }
}
#endif
