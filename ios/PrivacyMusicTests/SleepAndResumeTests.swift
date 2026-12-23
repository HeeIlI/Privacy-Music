import XCTest
@testable import PrivacyMusic

final class SleepFadeTests: XCTestCase {
    func testTheCurve() {
        XCTAssertEqual(SleepFade.scale(remaining: 45, window: 30), 1)
        XCTAssertEqual(SleepFade.scale(remaining: 30, window: 30), 1)
        XCTAssertEqual(SleepFade.scale(remaining: 20, window: 30), 0.866, accuracy: 0.001)
        XCTAssertEqual(SleepFade.scale(remaining: 10, window: 30), 0.5, accuracy: 0.001)
        XCTAssertEqual(SleepFade.scale(remaining: 0, window: 30), 0, accuracy: 0.001)
    }

    @MainActor func testTheTimerFadesAndCallingItOffBringsTheVolumeBack() {
        let player = PlayerController(library: LibraryStore(loadFromDisk: false), dependencies: .init(
            resolve: { _ in throw URLError(.notConnectedToInternet) }, prefetch: { _ in }, downloadedFile: { _ in nil },
            stateFile: nil, systemIntegration: false))
        defer { player.shutdown() }
        player.setSleepTimer(1)
        XCTAssertFalse(player.sleepStep(remaining: 10))
        XCTAssertEqual(player.outputVolume, 0.5, accuracy: 0.001)
        // Nothing plays, so there is nothing to ease back: at once.
        player.setSleepTimer(0)
        XCTAssertEqual(player.outputVolume, 1)
        player.setSleepTimer(1)
        XCTAssertTrue(player.sleepStep(remaining: 0))
        XCTAssertEqual(player.sleepMinutes, 0)
        XCTAssertEqual(player.outputVolume, 1, "the next Play is at full volume")
    }
}

final class ResumeStateTests: XCTestCase {
    func testASongAtItsEndGivesWayToTheNext() {
        XCTAssertEqual(Resume.point(index: 0, count: 3, position: 197, length: 200).index, 1)
        XCTAssertEqual(Resume.point(index: 0, count: 3, position: 197, length: 200).position, 0)
        XCTAssertEqual(Resume.point(index: 2, count: 3, position: 197, length: 200).index, 2)
        XCTAssertEqual(Resume.point(index: 2, count: 3, position: 197, length: 200).position, 0)
        XCTAssertEqual(Resume.point(index: 0, count: 3, position: 30, length: 200).position, 30)
        XCTAssertEqual(Resume.point(index: 0, count: 3, position: 3, length: 4).position, 3)
    }

    func testOnUnlessSwitchedOff() {
        let before = UserDefaults.standard.object(forKey: Resume.key)
        defer { UserDefaults.standard.set(before, forKey: Resume.key) }
        UserDefaults.standard.removeObject(forKey: Resume.key)
        XCTAssertTrue(Resume.enabled)
        UserDefaults.standard.set(false, forKey: Resume.key)
        XCTAssertFalse(Resume.enabled)
    }
}
