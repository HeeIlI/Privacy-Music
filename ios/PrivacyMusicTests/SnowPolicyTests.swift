import XCTest
@testable import PrivacyMusic

final class SnowPolicyTests: XCTestCase {
    private func plan(_ change: (inout SnowPolicy.Input) -> Void) -> SnowPlan {
        var input = SnowPolicy.Input()
        change(&input)
        return SnowPolicy.plan(input)
    }

    func testRunsByDefault() {
        XCTAssertEqual(plan { _ in }, SnowPlan(running: true))
    }

    func testEveryReasonStopsTheSnow() {
        let reasons: [(String, (inout SnowPolicy.Input) -> Void)] = [
            ("off", { $0.enabled = false }),
            ("playerOnly", { $0.playerOnly = true }),
            ("reduceMotion", { $0.reduceMotion = true }),
            ("inactive", { $0.active = false }),
            ("lowPower", { $0.lowPower = true }),
            ("eco", { $0.eco = true }),
            ("heat", { $0.thermal = .serious }),
            ("heat", { $0.thermal = .critical }),
            ("video", { $0.video = true }),
            ("unseen", { $0.seen = false }),
        ]
        for (reason, change) in reasons {
            let result = plan(change)
            XCTAssertFalse(result.running, reason)
            XCTAssertEqual(result.state, "paused:" + reason)
        }
    }

    func testPlayerOnlyStillSnowsInThePlayer() {
        XCTAssertTrue(plan { $0.playerOnly = true; $0.inPlayer = true }.running)
    }

    func testAWarmPhoneGetsHalfAndReducedTransparencyOnlyTheFarLayer() {
        XCTAssertEqual(plan { $0.thermal = .fair }.intensity, 0.5)
        XCTAssertTrue(plan { $0.reduceTransparency = true }.farOnly)
    }

    func testCountFollowsTheScreenArea() {
        let pro = CGSize(width: 393, height: 852)
        XCTAssertEqual(SnowPolicy.count(.few, size: pro), 35, accuracy: 0.01)
        XCTAssertEqual(SnowPolicy.count(.medium, size: pro), 70, accuracy: 0.01)
        XCTAssertEqual(SnowPolicy.count(.more, size: pro), 120, accuracy: 0.01)
        XCTAssertEqual(SnowPolicy.count(.few, size: CGSize(width: 320, height: 480)), 35 * 0.7, accuracy: 0.01)
        XCTAssertEqual(SnowPolicy.count(.few, size: CGSize(width: 440, height: 956)), 35 * 1.15, accuracy: 0.01)
    }

    func testBirthRateKeepsThatManyOnScreen() {
        // A flake crosses 800 pt at 20 pt/s in 40 s: 1 born a second keeps 40 on screen.
        XCTAssertEqual(SnowPolicy.birthRate(count: 40, share: 1, speed: 20, height: 800), 1, accuracy: 0.0001)
        XCTAssertEqual(SnowPolicy.birthRate(count: 40, share: 1, speed: 20, height: 0), 0)
    }

    func testSeasonSwitchesOnlyAnUntouchedSwitch() {
        let defaults = UserDefaults(suiteName: "SnowPolicyTests")!
        defaults.removePersistentDomain(forName: "SnowPolicyTests")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        func apply(_ year: Int, _ month: Int) {
            let date = calendar.date(from: DateComponents(year: year, month: month, day: 1, hour: 12))!
            SnowSettings.applySeason(defaults, now: date, calendar: calendar)
        }
        apply(2026, 12)
        XCTAssertNil(defaults.object(forKey: SnowSettings.enabledKey), "the first run changes nothing")
        apply(2027, 1)
        XCTAssertNil(defaults.object(forKey: SnowSettings.enabledKey), "January is the same winter")
        apply(2027, 2)
        XCTAssertEqual(defaults.object(forKey: SnowSettings.enabledKey) as? Bool, false)
        defaults.set(true, forKey: SnowSettings.enabledKey)
        apply(2027, 3)
        XCTAssertEqual(defaults.bool(forKey: SnowSettings.enabledKey), true, "once a season, not at every start")
        apply(2027, 12)
        XCTAssertEqual(defaults.bool(forKey: SnowSettings.enabledKey), true)
        defaults.set(true, forKey: SnowSettings.touchedKey)
        apply(2028, 2)
        XCTAssertEqual(defaults.bool(forKey: SnowSettings.enabledKey), true, "a choice made by hand is kept")
        defaults.removePersistentDomain(forName: "SnowPolicyTests")
    }

    @MainActor func testTheViewLetsTouchesThroughAndStops() {
        let view = SnowView(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        view.apply(plan: SnowPlan(running: true), level: .few, dark: true)
        XCTAssertFalse(view.isUserInteractionEnabled)
        XCTAssertEqual(view.emitter?.emitterCells?.count, 4)
        view.apply(plan: SnowPlan(running: true, farOnly: true), level: .few, dark: true)
        XCTAssertEqual(view.emitter?.emitterCells?.count, 1)
        view.apply(plan: SnowPlan(running: true, farOnly: true), level: .medium, dark: true)
        XCTAssertEqual(view.emitter?.birthRate, 2)
        view.apply(plan: SnowPlan(running: false, reason: "off"), level: .medium, dark: true)
        XCTAssertEqual(view.emitter?.birthRate, 0)
    }
}
