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

    private func replaced(_ test: () async throws -> Void) async throws {
        let needed = MixModels.warmNeeded, allowed = MixModels.warmAllowed, work = MixModels.warmWork
        defer {
            MixModels.prewarmIfIdle(playing: true)
            MixModels.warmNeeded = needed
            MixModels.warmAllowed = allowed
            MixModels.warmWork = work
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
        let ready = UserDefaults.standard.string(forKey: MixModels.readyKey)
        try await replaced {
            MixModels.prewarmIfIdle(playing: false, delay: 0)
            try await waitUntil { steps.value > 0 }
            XCTAssertGreaterThan(steps.value, 0)
            MixModels.prewarmIfIdle(playing: true)
            try await waitUntil { !MixModels.warming }
            XCTAssertFalse(MixModels.warming)
            let stopped = steps.value
            try await pause(0.1)
            XCTAssertEqual(steps.value, stopped)
            XCTAssertEqual(UserDefaults.standard.string(forKey: MixModels.readyKey), ready)
        }
    }

    func testOnlyOneWarmUpAtATime() async throws {
        try await replaced {
            for _ in 0..<10 {
                MixModels.prewarmIfIdle(playing: false, delay: 0)
                try await pause(0.02)
            }
            XCTAssertEqual(MixModels.warmStarts, 1)
            MixModels.prewarmIfIdle(playing: true)
            try await waitUntil { !MixModels.warming }
        }
    }
}
