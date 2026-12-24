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
        let queue = MixAnalysisQueue(store: store)
        let skipped = Task { await queue.map(for: "long", file: long) }
        try await Task.sleep(nanoseconds: 100_000_000)
        skipped.cancel()
        let began = Date()
        let map = await queue.map(for: "short", file: short)
        XCTAssertNotNil(map)
        // The whole long analysis takes over a minute on a CI simulator.
        XCTAssertLessThan(Date().timeIntervalSince(began), 30)
        _ = await skipped.value
        XCTAssertNil(store.map(for: "long"))
    }
}
