import CoreML
import XCTest
@testable import PrivacyMusic

final class MixHealthTests: XCTestCase {
    func testBeatsMustBeWhereTheyWere() {
        let golden = Array(stride(from: 0, to: 1500, by: 25))
        XCTAssertTrue(MixHealth.beatsAgree(golden.map { $0 + 1 }, golden))
        XCTAssertFalse(MixHealth.beatsAgree([0], golden))
        XCTAssertFalse(MixHealth.beatsAgree(Array(0..<1500), golden))
        XCTAssertFalse(MixHealth.beatsAgree(golden.map { $0 + 8 }, golden))
    }

    func testAVoiceThatIsNothingOrHugeIsOff() {
        let golden = [[100.0, 200], [300, 400]]
        XCTAssertLessThanOrEqual(MixHealth.vocalsApart([[104, 196], [300, 410]], golden), 0.15)
        XCTAssertGreaterThan(MixHealth.vocalsApart([[0, 0], [0, 0]], golden), 0.15)
        XCTAssertGreaterThan(MixHealth.vocalsApart([], golden), 0.15)
    }

    /// The check replaced by `answer`, with nothing kept from before, and everything put back after.
    private func withRunner(_ answer: @escaping () throws -> Bool, _ test: () async -> Void) async {
        let runner = MixHealth.runner, keeps = MixHealth.keepsFailures
        let costs = ModelCost.steps.map { "mix.cost." + $0 }
        let keys = costs + [MixModels.processorKey, MixHealth.key, MixHealth.goodKey, MixHealth.failedKey, MixHealth.errorsKey, "mix.health.failed.build"]
        func clear() {
            keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
            MixHealth.forget()
        }
        clear()
        defer {
            MixHealth.runner = runner
            MixHealth.keepsFailures = keeps
            clear()
        }
        MixHealth.runner = answer
        MixHealth.keepsFailures = true
        await test()
    }

    func testAGoodVerdictIsNotCheckedAgain() async {
        var runs = 0
        await withRunner({ runs += 1; return true }) {
            XCTAssertEqual(MixHealth.verify(), true)
            MixHealth.forget()
            XCTAssertEqual(MixHealth.verify(), true)
            XCTAssertTrue(MixHealth.healthy())
        }
        XCTAssertEqual(runs, 1)
    }

    func testACheckCutShortIsNotAVerdictAndIsTriedTwice() async {
        var runs = 0
        await withRunner({ runs += 1; throw CancellationError() }) {
            XCTAssertNil(MixHealth.verify())
            XCTAssertNil(MixHealth.known)
            XCTAssertNil(UserDefaults.standard.string(forKey: MixHealth.failedKey))
            XCTAssertEqual(MixHealth.refusal, .modelsWaiting)
            XCTAssertNil(MixHealth.verify())
            XCTAssertNil(MixHealth.verify())
            XCTAssertEqual(MixHealth.refusal, .modelsUnhealthy)
        }
        XCTAssertEqual(runs, 2)
    }

    func testWrongNumbersAreKeptForTheModels() async {
        await withRunner({ false }) {
            XCTAssertEqual(MixHealth.verify(), false)
            XCTAssertEqual(UserDefaults.standard.string(forKey: MixHealth.failedKey), MixModels.modelsKey)
            XCTAssertEqual(MixHealth.refusal, .modelsUnhealthy)
        }
    }

    func testTheOldFailedMarkDoesNotCount() async {
        await withRunner({ true }) {
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
            UserDefaults.standard.set(build, forKey: "mix.health.failed.build")
            XCTAssertNil(MixHealth.known)
            XCTAssertEqual(MixHealth.verify(), true)
        }
    }

    /// Without this the mix waited for minutes on the charger that never came.
    func testAFastProcessorIsEnoughForTheMix() async {
        await withRunner({ MixModels.noteProcessor(seconds: 0.4); return true }) {
            XCTAssertEqual(MixHealth.verify(), true)
            XCTAssertTrue(MixModels.processorFast)
            XCTAssertFalse(MixModels.ready, "what a load costs on this build is not known yet")
            ModelCost.steps.forEach { ModelCost.note($0, cpu: 1) }
            XCTAssertTrue(MixModels.ready)
            ModelCost.note("VocalsUMXHQ.load", cpu: 40)
            XCTAssertFalse(MixModels.ready, "a load of 40 s beside music ends with iOS closing the app")
            ModelCost.note("VocalsUMXHQ.load", cpu: 1)
            MixModels.noteProcessor(seconds: MixModels.pieceLimit + 0.1)
            XCTAssertFalse(MixModels.processorFast)
            XCTAssertTrue(MixModels.processorMeasured)
        }
    }

    func testAskingFromACancelledTaskDoesNotStartTheCheck() async {
        var runs = 0
        await withRunner({ runs += 1; return true }) {
            let task = Task { () -> Bool in
                withUnsafeCurrentTask { $0?.cancel() }
                return await PlayerController.modelsHealthy() || MixHealth.healthy()
            }
            let healthy = await task.value
            XCTAssertFalse(healthy)
        }
        XCTAssertEqual(runs, 0)
    }

    /// Every one of the three is needed: right answers, a fast processor, and steps short enough to run beside music.
    func testTheMixIsReadyOnlyWithShortSteps() {
        XCTAssertTrue(MixModels.isReady(available: true, good: true, fast: true, cheap: true))
        XCTAssertFalse(MixModels.isReady(available: true, good: false, fast: true, cheap: true))
        XCTAssertFalse(MixModels.isReady(available: true, good: true, fast: false, cheap: true))
        XCTAssertFalse(MixModels.isReady(available: true, good: true, fast: true, cheap: false))
    }
}
