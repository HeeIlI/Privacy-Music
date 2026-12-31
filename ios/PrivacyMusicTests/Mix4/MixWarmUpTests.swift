import XCTest
@testable import PrivacyMusic

/// The model check must never run beside music: it waits for a real idle, and stops when music comes back.
/// No models are needed: the work is replaced by a loop that counts while it is allowed to go on.
@MainActor final class MixWarmUpTests: XCTestCase {
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func add() {
            lock.lock(); defer { lock.unlock() }
            count += 1
        }
        var value: Int {
            lock.lock(); defer { lock.unlock() }
            return count
        }
    }

    private let steps = Counter()

    /// The check's own queue: an analysis left by an earlier test may still hold it, and the check waits for it.
    private func freeGate() async {
        let began = Date()
        await ModelGate.shared.enter()
        await ModelGate.shared.leave()
        print("WARMUP gate free after \(Date().timeIntervalSince(began)) s")
    }

    /// The check is over when nothing is marked as running. It runs at background priority, so a busy runner may not
    /// give it a turn for many seconds (run 407: its queue was free and it had still not left after 5 s).
    private func waitUntilOver() async throws {
        for _ in 0..<12_000 where MixModels.warming { try await pause(0.01) }
        XCTAssertFalse(MixModels.warming)
    }

    private func replaced(_ test: () async throws -> Void) async throws {
        await freeGate()
        let needed = MixModels.warmNeeded, allowed = MixModels.warmAllowed, work = MixModels.warmWork
        defer {
            MixModels.prewarmIfIdle(playing: true)
            MixModels.warmNeeded = needed
            MixModels.warmAllowed = allowed
            MixModels.warmWork = work
            // Later tests load the models themselves.
            MixModels.noteMusic(false)
        }
        let steps = steps
        MixModels.warmStarts = 0
        MixModels.warmNeeded = { true }
        MixModels.warmAllowed = { true }
        MixModels.warmWork = { token in
            while token.goOn {
                steps.add()
                Thread.sleep(forTimeInterval: 0.01)
            }
            return nil
        }
        try await test()
    }

    private func pause(_ seconds: Double) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await pause(0.01) }
    }

    func testManyInterruptionsStartNoWarmUp() async throws {
        try await replaced {
            for _ in 0..<50 {
                MixModels.prewarmIfIdle(playing: false, delay: 0.2)
                try await pause(0.01)
                MixModels.prewarmIfIdle(playing: true)
            }
            try await pause(0.4)
            XCTAssertEqual(MixModels.warmStarts, 0)
        }
    }

    func testMusicStopsARunningWarmUp() async throws {
        let measured = UserDefaults.standard.string(forKey: MixModels.processorKey)
        try await replaced {
            let began = expectation(description: "the check works")
            let ended = expectation(description: "the check stopped")
            began.assertForOverFulfill = false
            let counter = self.steps
            MixModels.warmWork = { token in
                while token.goOn {
                    counter.add()
                    began.fulfill()
                    Thread.sleep(forTimeInterval: 0.01)
                }
                ended.fulfill()
                return nil
            }
            MixModels.prewarmIfIdle(playing: false, delay: 0)
            // The work runs at background priority: a busy runner may start it late.
            await fulfillment(of: [began], timeout: 120)
            MixModels.prewarmIfIdle(playing: true)
            await fulfillment(of: [ended], timeout: 120)
            try await waitUntilOver()
            let stopped = steps.value
            try await pause(0.1)
            XCTAssertEqual(steps.value, stopped)
            XCTAssertEqual(UserDefaults.standard.string(forKey: MixModels.processorKey), measured)
        }
    }

    func testMusicStopsAWarmUpThatHasNotBegunItsWork() async throws {
        try await replaced {
            await ModelGate.shared.enter()
            MixModels.prewarmIfIdle(playing: false, delay: 0)
            try await waitUntil { MixModels.warming }
            let waiting = MixModels.warming
            MixModels.prewarmIfIdle(playing: true)
            await ModelGate.shared.leave()
            XCTAssertTrue(waiting)
            try await waitUntilOver()
            XCTAssertEqual(steps.value, 0)
        }
    }

    func testWhyTheWarmUpWaits() {
        func why(playing: Bool = false, thermal: ProcessInfo.ThermalState = .nominal, lowPower: Bool = false,
                 background: Bool = false) -> String? {
            MixModels.waitReason(playing: playing, thermal: thermal, lowPower: lowPower, background: background)
        }
        XCTAssertNil(why())
        XCTAssertEqual(why(playing: true), "playing")
        XCTAssertEqual(why(background: true), "background")
        XCTAssertEqual(why(lowPower: true), "lowPower")
        XCTAssertNil(why(thermal: .fair))
        XCTAssertEqual(why(thermal: .serious), "heat")
    }

    func testWhatThePrepareRowSays() {
        func state(ready: Bool = false, warming: Bool = false, playing: Bool = false,
                   thermal: ProcessInfo.ThermalState = .nominal, lowPower: Bool = false) -> MixPrepState {
            MixPrepState.of(ready: ready, warming: warming, playing: playing, thermal: thermal, lowPower: lowPower,
                            progress: (50, 80))
        }
        XCTAssertEqual(state(), .idle)
        XCTAssertNil(state().text)
        XCTAssertEqual(state(ready: true, playing: true), .ready)
        XCTAssertEqual(state(warming: true), .preparing(percent: 50, left: 80))
        XCTAssertEqual(state(playing: true), .playing)
        XCTAssertEqual(state(lowPower: true), .lowPower)
        XCTAssertEqual(state(thermal: .fair), .idle)
        XCTAssertEqual(state(thermal: .serious), .hot)
    }

    /// Build 1418: iOS froze a warm-up behind the locked screen, and it went on beside music two hours later.
    func testTheWarmUpStopsWhenTheAppLeavesTheScreen() async throws {
        try await replaced {
            MixModels.prewarmIfIdle(playing: false, delay: 0)
            for _ in 0..<12_000 where steps.value == 0 { try await pause(0.01) }
            XCTAssertGreaterThan(steps.value, 0)
            MixModels.enteredBackground()
            try await waitUntilOver()
            let stopped = steps.value
            try await pause(0.1)
            XCTAssertEqual(steps.value, stopped)
        }
    }

    func testAWaitingWarmUpIsDroppedWhenTheAppLeavesTheScreen() async throws {
        try await replaced {
            MixModels.prewarmIfIdle(playing: false, delay: 0.2)
            MixModels.enteredBackground()
            try await pause(0.6)
            XCTAssertEqual(MixModels.warmStarts, 0)
        }
    }

    /// Frozen with the app, a warm-up may wake up to music that nobody told it of.
    func testAWarmUpAsksForMusicItselfBeforeEveryStep() async throws {
        try await replaced {
            let token = MixModels.WarmToken()
            MixModels.noteMusic(false)
            XCTAssertNotEqual(token.why, "music")
            MixModels.noteMusic(true)
            XCTAssertEqual(token.why, "music")
        }
    }

    func testAModelOfUnknownCostIsNotLoadedBesideMusic() throws {
        let key = "mix.cost.BeatThisSmall.load", kept = UserDefaults.standard.object(forKey: key)
        defer {
            MixModels.noteMusic(false)
            UserDefaults.standard.set(kept, forKey: key)
            MixModels.unload()
        }
        MixModels.unload()
        UserDefaults.standard.removeObject(forKey: key)
        MixModels.noteMusic(true)
        XCTAssertNil(MixModels.beats())
        ModelCost.note("BeatThisSmall.load", cpu: 40)
        XCTAssertNil(MixModels.beats())
        ModelCost.note("BeatThisSmall.load", cpu: 1)
        XCTAssertNotNil(MixModels.beats())
    }

    func testOnlyOneWarmUpAtATime() async throws {
        try await replaced {
            for _ in 0..<10 {
                MixModels.prewarmIfIdle(playing: false, delay: 0)
                try await pause(0.02)
            }
            XCTAssertEqual(MixModels.warmStarts, 1)
            MixModels.prewarmIfIdle(playing: true)
            // Over before the next test starts.
            try await waitUntilOver()
        }
    }
}
