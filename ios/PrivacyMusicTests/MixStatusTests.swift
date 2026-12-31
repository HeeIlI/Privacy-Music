import XCTest
@testable import PrivacyMusic

final class MixStatusTests: XCTestCase {
    private func status(on: Bool = true, why: MixWhy? = nil, nextStyle: String? = nil, learned: Bool = false,
                        repeatOne: Bool = false, canMix: Bool = true, otherDevice: Bool = false,
                        sameAlbum: Bool = false, pending: Bool = false) -> MixStatus {
        MixStatus.of(.init(on: on, why: why, pending: pending, nextStyle: nextStyle, learned: learned,
                           repeatOne: repeatOne, canMix: canMix, otherDevice: otherDevice, sameAlbum: sameAlbum))
    }

    func testOff() { XCTAssertEqual(status(on: false), .off) }
    func testAlbum() { XCTAssertEqual(status(sameAlbum: true), .album) }
    func testRepeatOne() { XCTAssertEqual(status(repeatOne: true), .blocked(reason: .repeatOne)) }
    func testOtherDevice() { XCTAssertEqual(status(otherDevice: true), .blocked(reason: .otherDevice)) }
    func testHot() { XCTAssertEqual(status(canMix: false), .blocked(reason: .hot)) }
    func testNoWifi() { XCTAssertEqual(status(why: .mobileBlocked), .blocked(reason: .noWifi)) }
    func testLate() { XCTAssertEqual(status(why: .tooLate), .blocked(reason: .late)) }
    func testModelsOff() { XCTAssertEqual(status(why: .modelsUnhealthy), .plain(note: .modelsOff)) }
    func testModelsWaiting() { XCTAssertEqual(status(why: .modelsWaiting), .plain(note: .modelsWaiting)) }
    func testNoMashup() { XCTAssertEqual(status(why: .noPlan4, nextStyle: "A"), .plain(note: .noMashup)) }
    func testReady() { XCTAssertEqual(status(nextStyle: "A", learned: true), .ready(style: "A")) }
    func testNotEligible() { XCTAssertEqual(status(why: .notEligible), .plain(note: .noMashup)) }
    func testNoTap() { XCTAssertEqual(status(why: .noTap, nextStyle: "A"), .plain(note: .noMashup)) }
    func testPending() { XCTAssertEqual(status(pending: true), .pending) }
    func testNothingRunningIsNotASpinner() { XCTAssertEqual(status(), .later) }

    func testASongStillToBeFetchedIsNotCalledMissing() {
        for why in [MixWhy.noFileA, .noFileB, .onPrefix] {
            XCTAssertEqual(MixStatus.of(.init(on: true, why: why, pending: false, nextStyle: nil, learned: false,
                                              repeatOne: false, canMix: true, otherDevice: false, arriving: true,
                                              sameAlbum: false)), .later, why.rawValue)
        }
    }

    func testNoReasonSpinsWhenNothingRuns() {
        for why in MixWhy.allCases { XCTAssertNotEqual(status(why: why), .pending, why.rawValue) }
    }

    /// Every reason, while nothing is read and while the pair is.
    func testEveryReason() {
        let expected: [MixWhy: (idle: MixStatus, reading: MixStatus)] = [
            .mixOff: (.later, .pending), .notEligible: (.plain(note: .noMashup), .plain(note: .noMashup)),
            .albumNeighbours: (.album, .album),
            .sameAlbumNotNeighbours: (.plain(note: .noMashup), .pending),
            .noFileA: (.plain(note: .notSaved), .pending), .noFileB: (.plain(note: .notSaved), .pending),
            .mobileBlocked: (.blocked(reason: .noWifi), .blocked(reason: .noWifi)),
            .hot: (.blocked(reason: .hot), .blocked(reason: .hot)),
            .analysisLate: (.blocked(reason: .late), .blocked(reason: .late)),
            .mapDSP: (.later, .pending), .modelsUnhealthy: (.plain(note: .modelsOff), .plain(note: .modelsOff)),
            .noPlan4: (.later, .pending), .tooLate: (.blocked(reason: .late), .blocked(reason: .late)),
            .bridgeFailed: (.later, .pending), .noTap: (.plain(note: .noMashup), .plain(note: .noMashup)),
            .notBuffered: (.blocked(reason: .late), .blocked(reason: .late)),
            .onPrefix: (.plain(note: .notSaved), .pending), .mix4: (.later, .pending), .oldMix: (.later, .pending),
            .noPlan: (.plain(note: .noMashup), .pending), .analysisFailed: (.plain(note: .noMashup), .pending),
            .modelsWaiting: (.plain(note: .modelsWaiting), .plain(note: .modelsWaiting)),
        ]
        for why in MixWhy.allCases {
            XCTAssertEqual(status(why: why), expected[why]?.idle, why.rawValue)
            XCTAssertEqual(status(why: why, pending: true), expected[why]?.reading, why.rawValue)
        }
    }
}
