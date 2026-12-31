import XCTest
@testable import PrivacyMusic

/// iOS closed the app three times for its processor time while the models worked beside music (27.12, 29.12, 1.01).
final class ModelCostTests: XCTestCase {
    private struct Broken: Error {}
    private var defaults: UserDefaults!

    override func setUp() {
        defaults = UserDefaults(suiteName: "ModelCostTests")
        defaults.removePersistentDomain(forName: "ModelCostTests")
    }

    override func tearDown() { defaults.removePersistentDomain(forName: "ModelCostTests") }

    func testOnlyAMeasuredShortStepMayRunBesideMusic() {
        XCTAssertFalse(ModelCost.fits("a", defaults), "never run on this build")
        XCTAssertFalse(ModelCost.tooDear("a", defaults))
        ModelCost.note("a", cpu: ModelCost.most, defaults)
        XCTAssertTrue(ModelCost.fits("a", defaults))
        ModelCost.note("a", cpu: ModelCost.most + 0.1, defaults)
        XCTAssertFalse(ModelCost.fits("a", defaults))
        XCTAssertTrue(ModelCost.tooDear("a", defaults))
    }

    /// An update of the app or of iOS throws away what was compiled: the first load is dear again.
    func testACostOfAnotherBuildDoesNotCount() {
        defaults.set(["stamp": "older", "cpu": 0.1] as [String: Any], forKey: "mix.cost.a")
        XCTAssertNil(ModelCost.known("a", defaults))
        XCTAssertFalse(ModelCost.fits("a", defaults))
    }

    func testAStepIsMeasuredAndClosed() throws {
        let answer = ModelCost.step("a", defaults) { () -> Int in
            XCTAssertEqual(defaults.string(forKey: ModelCost.openKey), "a")
            return 7
        }
        XCTAssertEqual(answer, 7)
        XCTAssertNotNil(ModelCost.known("a", defaults))
        XCTAssertNil(defaults.string(forKey: ModelCost.openKey))
        XCTAssertThrowsError(try ModelCost.step("b", defaults) { () -> Int in throw Broken() })
        XCTAssertNil(ModelCost.known("b", defaults))
        XCTAssertNil(defaults.string(forKey: ModelCost.openKey))
    }

    /// The app closed inside a step twice: the warm-up does not start by itself a third time.
    func testAppsClosedInsideAStepEndTheWarmUp() {
        ModelCost.takeStock(defaults)
        XCTAssertFalse(ModelCost.endedTooOften(defaults))
        for ended in 1...ModelCost.mostEnded {
            defaults.set("VocalsUMXHQ.load", forKey: ModelCost.openKey)
            ModelCost.takeStock(defaults)
            // One closing is counted once.
            ModelCost.takeStock(defaults)
            XCTAssertEqual(ModelCost.endedTooOften(defaults), ended == ModelCost.mostEnded)
        }
    }

    /// Pieces of a second each, one after another, with the rests: the guard that stops everything never has to.
    func testTheModelsRestBehindALockedScreen() {
        XCTAssertEqual(ModelPace.rest(after: .init(wall: 1, cpu: 1), background: false), 0)
        XCTAssertEqual(ModelPace.rest(after: .init(wall: 10, cpu: 1), background: true), 0)
        for piece in [0.2, 1, ModelCost.most] {
            var strain = CPUStrain(), wall = 0.0, cpu = 0.0, sampled = 0.0
            let rest = ModelPace.rest(after: .init(wall: piece, cpu: piece * 1.05), background: true)
            let turns: [(length: Double, load: Double)] = [(piece, 1.05), (rest, 0.05)]
            while wall < 600 {
                // The music itself: a twentieth of a core.
                for (length, load) in turns {
                    let end = wall + length
                    while wall < end {
                        let part = min(end - wall, max(0.01, sampled + 10 - wall))
                        wall += part
                        cpu += part * load
                        if wall >= sampled + 10 {
                            sampled = wall
                            _ = strain.note(wall: wall, cpu: cpu)
                            XCTAssertFalse(strain.strained, "piece \(piece) at \(wall)")
                        }
                    }
                }
            }
        }
    }

    func testARestEndsWithTheTaskAndWithTheScreen() async {
        let mark = ModelPace.Mark(wall: ProcessInfo.processInfo.systemUptime, cpu: CPUGuard.cpuSeconds() - 60)
        let cancelled = Task { () -> Bool in
            withUnsafeCurrentTask { $0?.cancel() }
            do { try ModelPace.rest(since: mark, background: { true }) } catch { return true }
            return false
        }
        let stopped = await cancelled.value
        XCTAssertTrue(stopped)
        var asked = 0
        let began = Date()
        XCTAssertNoThrow(try ModelPace.rest(since: mark, background: { asked += 1; return asked < 3 }))
        XCTAssertLessThan(Date().timeIntervalSince(began), 30)
    }
}
