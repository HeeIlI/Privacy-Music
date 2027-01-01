import AVFoundation
import XCTest
@testable import PrivacyMusic

final class MixAnalysisQueueTests: XCTestCase {
    private func file(bars: Int, in folder: URL) throws -> URL {
        let samples = SynthSong(parts: [(.verse, bars)]).make().samples
        let url = folder.appendingPathComponent("\(bars).caf")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: AudioFeatures.rate, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)))
        buffer.frameLength = AVAudioFrameCount(samples.count)
        let data = try XCTUnwrap(buffer.floatChannelData)
        for i in 0..<samples.count { data[0][i] = samples[i] }
        let audio = try AVAudioFile(forWriting: url, settings: format.settings)
        try audio.write(from: buffer)
        return url
    }

    /// A skipped song's analysis stops and does not hold up the next one.
    func testCancelledAnalysisStops() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // Four minutes and sixteen seconds of sound.
        let long = try file(bars: 120, in: folder), short = try file(bars: 8, in: folder)
        let store = TrackMapStore(folder: folder.appendingPathComponent("maps"))
        // A gate of its own: what an earlier test left running in the app is not what is timed here.
        let gate = ModelGate()
        let queue = MixAnalysisQueue(store: store, gate: gate)
        let elsewhere = await ModelGate.shared.holder ?? "-"
        let skipped = Task { await queue.map(for: "long", file: long) }
        try await Task.sleep(nanoseconds: 100_000_000)
        skipped.cancel()
        let began = Date()
        // When the skipped song let go: says whether the wait was for it or for the short one's own work.
        while await gate.holder != nil, Date().timeIntervalSince(began) < 300 { try await Task.sleep(nanoseconds: 20_000_000) }
        let gone = Date().timeIntervalSince(began)
        let map = await queue.map(for: "short", file: short)
        XCTAssertNotNil(map)
        // The whole long analysis takes over a minute on a CI simulator.
        XCTAssertLessThan(Date().timeIntervalSince(began), 30,
                          "skipped song gone after \(gone) s, shared gate held by \(elsewhere)")
        _ = await skipped.value
        XCTAssertNil(store.map(for: "long"))
    }
}

/// Maps made without the models are read again; a warm phone still reads the pair about to play.
final class MixMapUpgradeTests: XCTestCase {
    private func map(_ source: String) -> TrackMap {
        var map = TrackMap(duration: 180, firstSound: 0.1, lastSound: 179, beats: [0.5, 1], downbeatPhase: 0, bpm: 120,
                           beatConfidence: 0.9, downbeatConfidence: 0.8, phraseStarts: [0, 4],
                           sections: [.init(firstBar: 0, barCount: 4, kind: .intro)],
                           bars: [.init(start: 0.5, energy: -12, bass: -18, vocal: -1)], loudness: -11, key: nil,
                           vocalsKnown: false, endsWithFade: false)
        map.source = source
        return map
    }

    private func queue(healthy: Bool, store: TrackMapStore) -> MixAnalysisQueue {
        let fresh = map("model")
        return MixAnalysisQueue(store: store, models: { healthy }, read: { _ in fresh })
    }

    private func store() -> TrackMapStore {
        TrackMapStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    }

    private actor Attempts {
        var count = 0
        func record() { count += 1 }
    }

    func testMissingVoiceRetriesOnceAndKeepsTheBetterMap() async throws {
        try XCTSkipUnless(MixPreparationBudget(.now).canAnalyse, "Analysis is disabled on this device")
        let store = store()
        var partial = map("model")
        partial.voiceHead = [0]
        store.save(partial, for: "partial")
        var complete = partial
        complete.voiceTail = [0]
        store.save(complete, for: "complete")
        complete.voiceHead = []
        store.save(complete, for: "tailOnly")
        let attempts = Attempts()
        let dsp = map("dsp")
        let queue = MixAnalysisQueue(store: store, models: { true }, read: { url in
            if url.lastPathComponent == "partial" { await attempts.record() }
            return dsp
        })
        let head = await queue.knows("partial")
        let tail = await queue.knows("tailOnly")
        let both = await queue.knows("complete")
        XCTAssertFalse(head)
        XCTAssertFalse(tail)
        XCTAssertTrue(both)
        for i in 0..<3 {
            let hit = await queue.map(for: "partial", file: URL(fileURLWithPath: "/partial"), urgent: true)
            XCTAssertEqual(hit?.source, "model")
            // The queue is serial. A fresh key waits for the preceding upgrade to finish.
            _ = await queue.map(for: "barrier-\(i)", file: URL(fileURLWithPath: "/barrier"), urgent: true)
        }
        let count = await attempts.count
        XCTAssertEqual(count, 1)
        let final = await queue.knows("partial")
        XCTAssertFalse(final)
    }

    func testAnOldMapIsUsedAtOnceAndReadAgain() async throws {
        let store = store()
        store.save(map("dsp"), for: "old")
        let queue = queue(healthy: true, store: store)
        let knows = await queue.knows("old")
        XCTAssertFalse(knows)
        let first = await queue.map(for: "old", file: URL(fileURLWithPath: "/nowhere"), urgent: true)
        XCTAssertEqual(first?.source, "dsp")
        for _ in 0..<50 where store.map(for: "old")?.source != "model" {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let second = await queue.map(for: "old", file: URL(fileURLWithPath: "/nowhere"), urgent: true)
        XCTAssertEqual(second?.source, "model")
    }

    func testThePairAboutToPlayWaitsForTheBetterMap() async throws {
        try XCTSkipUnless(MixPreparationBudget(.now).canAnalyse, "Analysis is disabled on this device")
        let store = store()
        store.save(map("dsp"), for: "old")
        let better = await queue(healthy: true, store: store).best(for: "old", file: URL(fileURLWithPath: "/nowhere"))
        XCTAssertEqual(better?.source, "model")
        store.save(map("dsp"), for: "kept")
        let kept = await queue(healthy: false, store: store).best(for: "kept", file: URL(fileURLWithPath: "/nowhere"))
        XCTAssertEqual(kept?.source, "dsp")
    }

    func testWithoutHealthyModelsTheOldMapStays() async throws {
        let store = store()
        store.save(map("dsp"), for: "old")
        let queue = queue(healthy: false, store: store)
        let knows = await queue.knows("old")
        XCTAssertTrue(knows)
        _ = await queue.map(for: "old", file: URL(fileURLWithPath: "/nowhere"), urgent: true)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(store.map(for: "old")?.source, "dsp")
    }

    func testAWarmPhoneReadsOnlyThePairAboutToPlay() {
        var state = WorkState()
        state.thermal = .fair
        XCTAssertFalse(PhonePolicy.analysisAllowed(state))
        XCTAssertTrue(PhonePolicy.analysisNextAllowed(state))
        state.thermal = .serious
        XCTAssertFalse(PhonePolicy.analysisNextAllowed(state))
        state.thermal = .nominal
        state.lowPower = true
        XCTAssertFalse(PhonePolicy.analysisNextAllowed(state))
    }

    func testAFailedCheckIsRememberedForItsBuildOnly() {
        let suite = "MixHealthBuildTests"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.removePersistentDomain(forName: suite)
        XCTAssertFalse(MixHealth.failedBefore(defaults, build: "1358"))
        defaults.set("1358", forKey: MixHealth.failedKey)
        XCTAssertTrue(MixHealth.failedBefore(defaults, build: "1358"))
        XCTAssertFalse(MixHealth.failedBefore(defaults, build: "1359"))
    }
}
