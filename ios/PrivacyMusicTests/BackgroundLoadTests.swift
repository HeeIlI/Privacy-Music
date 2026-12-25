import XCTest
@testable import PrivacyMusic

final class BackgroundLoadTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "load-" + UUID().uuidString
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        return UserDefaults(suiteName: name)!
    }

    func testEconomyReadsTheNextSongInTheLastTwoMinutes() {
        let mode = LoadAhead.economy
        XCTAssertEqual(mode.songsAhead, 0)
        XCTAssertFalse(mode.nextIsDue(position: 60, length: 200, mix: false))
        XCTAssertTrue(mode.nextIsDue(position: 80, length: 200, mix: false))
        XCTAssertTrue(mode.nextIsDue(position: 40, length: 200, mix: true), "a mix wants it before its analysis")
        XCTAssertTrue(mode.nextIsDue(position: 0, length: 0, mix: false))
    }

    func testNormalReadsItAfterThirtySeconds() {
        let mode = LoadAhead.normal
        XCTAssertEqual(mode.songsAhead, 1)
        XCTAssertEqual(mode.settleSeconds, 30)
        XCTAssertFalse(mode.nextIsDue(position: 29, length: 200, mix: false))
        XCTAssertTrue(mode.nextIsDue(position: 30, length: 200, mix: false))
        XCTAssertTrue(mode.nextIsDue(position: 0, length: 100, mix: false), "a short song is never cut close")
    }

    func testReserveKeepsThreeSongsAtOnce() {
        XCTAssertEqual(LoadAhead.reserve.songsAhead, 3)
        XCTAssertEqual(LoadAhead.reserve.settleSeconds, 5)
        XCTAssertTrue(LoadAhead.reserve.nextIsDue(position: 0, length: 200, mix: false))
    }

    func testSavingBringsEveryChoiceDownToEconomy() {
        XCTAssertEqual(LoadAhead.effective(.reserve, saving: true), .economy)
        XCTAssertEqual(LoadAhead.effective(.normal, saving: true), .economy)
        XCTAssertEqual(LoadAhead.effective(.off, saving: true), .off)
        XCTAssertEqual(LoadAhead.effective(.reserve, saving: false), .reserve)
    }

    func testTheOldSwitchKeepsItsMeaning() {
        let store = defaults()
        XCTAssertEqual(LoadAhead.chosen(store), .normal)
        store.set(false, forKey: LoadAhead.preheatKey)
        XCTAssertEqual(LoadAhead.chosen(store), .off)
        LoadAhead.choose(.reserve, store)
        XCTAssertEqual(LoadAhead.chosen(store), .reserve)
        XCTAssertEqual(store.object(forKey: LoadAhead.preheatKey) as? Bool, true)
        LoadAhead.choose(.off, store)
        XCTAssertEqual(LoadAhead.chosen(store), .off)
    }

    func testWindowedSecondClientIsNotRacedAtOnce() {
        XCTAssertEqual(StreamResolver.hedgeDelay(secondWindowed: false), 350_000_000)
        XCTAssertGreaterThanOrEqual(StreamResolver.hedgeDelay(secondWindowed: true), 2_000_000_000)
    }
}
