import XCTest
@testable import PrivacyMusic

final class MixStatusTests: XCTestCase {
    private func status(on: Bool = true, why: MixWhy? = nil, nextStyle: String? = nil, learned: Bool = false,
                        repeatOne: Bool = false, canMix: Bool = true, otherDevice: Bool = false,
                        sameAlbum: Bool = false) -> MixStatus {
        MixStatus.of(.init(on: on, why: why, pending: false, nextStyle: nextStyle, learned: learned,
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
    func testNoMashup() { XCTAssertEqual(status(why: .noPlan4, nextStyle: "A"), .plain(note: .noMashup)) }
    func testReady() { XCTAssertEqual(status(nextStyle: "A", learned: true), .ready(style: "A")) }
    func testNotEligible() { XCTAssertEqual(status(why: .notEligible), .plain(note: .noMashup)) }
    func testNoTap() { XCTAssertEqual(status(why: .noTap, nextStyle: "A"), .plain(note: .noMashup)) }
    func testPending() { XCTAssertEqual(status(), .pending) }
}
