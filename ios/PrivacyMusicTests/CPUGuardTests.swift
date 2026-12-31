import XCTest
@testable import PrivacyMusic

/// iOS closes an app that takes 80 % of a core for a minute behind a locked screen (27.12, 29.12, 1.01).
final class CPUGuardTests: XCTestCase {
    /// Samples every ten seconds with this share of a core; the second at which the guard changed.
    private func run(_ strain: inout CPUStrain, share: Double, from: Double, for seconds: Double, cpu: inout Double) -> Double? {
        var wall = from, changed: Double?
        while wall < from + seconds {
            wall += 10
            cpu += share * 10
            if strain.note(wall: wall, cpu: cpu), changed == nil { changed = wall - from }
        }
        return changed
    }

    func testAFullCoreIsStoppedWellBeforeIOSDoes() {
        var strain = CPUStrain(), cpu = 0.0
        _ = strain.note(wall: 0, cpu: 0)
        let at = run(&strain, share: 1, from: 0, for: 60, cpu: &cpu)
        XCTAssertLessThanOrEqual(try XCTUnwrap(at), 30)
        XCTAssertTrue(strain.strained)
        XCTAssertNotNil(run(&strain, share: 0.05, from: 60, for: 120, cpu: &cpu))
        XCTAssertFalse(strain.strained)
    }

    func testOrdinaryPlayingAndAShortStartAreLeftAlone() {
        var strain = CPUStrain(), cpu = 0.0
        _ = strain.note(wall: 0, cpu: 0)
        XCTAssertNil(run(&strain, share: 0.3, from: 0, for: 600, cpu: &cpu))
        XCTAssertNil(run(&strain, share: 0.6, from: 600, for: 10, cpu: &cpu))
        XCTAssertNil(run(&strain, share: 0.1, from: 610, for: 60, cpu: &cpu))
    }

    func testSleepIsNotCounted() {
        var strain = CPUStrain()
        _ = strain.note(wall: 0, cpu: 0)
        XCTAssertFalse(strain.note(wall: 3600, cpu: 3600))
        XCTAssertFalse(strain.strained)
    }

    func testStrainLeavesOnlyWhatTheMusicNeeds() {
        let state = WorkState(strained: true)
        for lane in [Lane.tap, .next, .resolve, .buffer, .mix] { XCTAssertTrue(WorkBudget.allowed(lane, state), "\(lane)") }
        for lane in [Lane.ahead, .bulk, .extras, .analysis, .analysisNext, .voice, .mixFetch, .mixFetchMobile, .mixFetchNext] {
            XCTAssertFalse(WorkBudget.allowed(lane, state, started: true), "\(lane)")
        }
        XCTAssertTrue(PhonePolicy.canHoldNext(state))
        XCTAssertFalse(MixPreparationBudget(state).canAnalyse)
    }

    func testTheBusiestThreadIsNamed() {
        let end = Date().addingTimeInterval(1.5)
        var x = 0.0
        while Date() < end { x += sin(x) }
        XCTAssertTrue(CPUGuard.busiest().contains(":"), "\(CPUGuard.busiest()) \(x)")
    }
}
