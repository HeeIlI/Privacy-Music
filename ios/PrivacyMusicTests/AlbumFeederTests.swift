import AVFoundation
import XCTest
@testable import PrivacyMusic

/// PLAN FIX-ios-073-gapless T7: the run's buffers on made-up noise.
final class AlbumFeederTests: XCTestCase {
    private let rate = 44_100.0

    private func noise(_ count: Int) -> [Float] {
        var seed: UInt64 = 7
        return (0..<count).map { _ in
            seed = seed &* 6_364_136_223_846_793_005 &+ 1
            return Float(Int(seed >> 48) - 32_768) / 131_072
        }
    }

    private func file(_ samples: ArraySlice<Float>, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent("\(UUID().uuidString).wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)))
        buffer.frameLength = buffer.frameCapacity
        let channels = try XCTUnwrap(buffer.floatChannelData)
        for (i, value) in samples.enumerated() {
            channels[0][i] = value
            channels[1][i] = value
        }
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        return url
    }

    private func samples(_ buffer: CMSampleBuffer) -> [Float] {
        guard let block = CMSampleBufferGetDataBuffer(buffer) else { return [] }
        var result = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
        result.withUnsafeMutableBytes { bytes in
            if let base = bytes.baseAddress {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes.count, destination: base)
            }
        }
        return result
    }

    /// Lossless files, so that the joint can be compared sample by sample.
    func testThreeSongsJoinWithNothingPutInOrLost() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let whole = noise(100_003)
        let cuts = [0, 44_117, 71_011, whole.count]
        var readers: [AlbumReader] = []
        for i in 0..<3 {
            readers.append(try await AlbumReader(url: file(whole[cuts[i]..<cuts[i + 1]], in: folder)))
        }
        let timeline = AlbumTimeline(first: readers[0])
        XCTAssertTrue(timeline.append(readers[1]))
        XCTAssertTrue(timeline.append(readers[2]))
        var heard: [Float] = []
        var end = CMTime.zero
        while let buffer = try timeline.nextBuffer() {
            XCTAssertEqual(CMSampleBufferGetPresentationTimeStamp(buffer), end)
            end = CMTimeAdd(end, CMSampleBufferGetDuration(buffer))
            heard += samples(buffer)
        }
        XCTAssertEqual(heard.count, whole.count * 2)
        XCTAssertEqual(stride(from: 0, to: heard.count, by: 2).map { heard[$0] }, whole)
        XCTAssertEqual(timeline.marks.map(\.frame), Array(cuts.dropLast()))
    }

    func testSilenceSpanningTheAlbumBoundary() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let zeros = Array(repeating: Float.zero, count: 441)
        let a = try file(([Float(0.1)] + zeros)[...], in: folder)
        let b = try file((zeros + [Float(0.1)])[...], in: folder)
        let timeline = AlbumTimeline(first: try await AlbumReader(url: a))
        let next = try await AlbumReader(url: b)
        XCTAssertTrue(timeline.append(next))
        while try timeline.nextBuffer() != nil {}
        XCTAssertEqual(timeline.marks.last?.silentMs, 20)
    }

    func testShortMetadataDoesNotCutLivePCM() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try file(Array(repeating: Float(0.1), count: 352_800)[...], in: folder)
        let timeline = AlbumTimeline(first: try await AlbumReader(url: url, stated: 4))
        while try timeline.nextBuffer() != nil {}
        XCTAssertEqual(timeline.frames, 352_800)
    }

    func testInflatedContainerStopsAtKnownEnd() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let whole = noise(176_400) + Array(repeating: Float.zero, count: 176_400)
        let reader = try await AlbumReader(url: file(whole[...], in: folder), stated: 4)
        let timeline = AlbumTimeline(first: reader)
        while try timeline.nextBuffer() != nil {}
        XCTAssertEqual(Int(timeline.frames), 176_400)
    }

    @MainActor
    func testAlbumQueueWithMixerAndLateDownload() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = UserDefaults.standard
        let old = defaults.object(forKey: MixSettings.onKey)
        defaults.set(true, forKey: MixSettings.onKey)
        defer { defaults.set(old, forKey: MixSettings.onKey) }
        let ids = [UUID().uuidString, UUID().uuidString]
        let album = "MPREb_" + UUID().uuidString
        AlbumBook.shared.learnOrder(albumID: album, ids: ids)
        let tracks = ids.map { id -> Track in
            var song = Song(id: id, title: id)
            song.album = NameRef(name: "Test", id: album)
            return song.track
        }
        let a = try file(noise(176_400)[...], in: folder)
        let b = try file(noise(176_400)[...], in: folder)
        var files = [ids[0]: a]
        let deps = PlayerController.Dependencies(resolve: { _ in throw URLError(.notConnectedToInternet) },
            prefetch: { _ in }, downloadedFile: { files[$0] }, stateFile: nil, systemIntegration: false,
            albumPlayback: true)
        let controller = PlayerController(library: LibraryStore(loadFromDisk: false), dependencies: deps)
        defer { controller.shutdown() }
        controller.play(tracks, startAt: 0)
        XCTAssertTrue(MixSettings.active)
        XCTAssertFalse(controller.debugAlbumRunning)
        for _ in 0..<100 where controller.debugPlayer.currentTime().seconds < 0.2 {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertGreaterThan(controller.debugPlayer.currentTime().seconds, 0)
        files[ids[1]] = b
        controller.debugAlbumArrival()
        for _ in 0..<100 where !controller.debugEntryReady { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(controller.debugEntryReady)
        for _ in 0..<260 where controller.index == 0 { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(controller.index, 1)
        XCTAssertTrue(controller.debugOnAlbumClock, "AVPlayer must hand off to the renderer, not reload B")
        controller.play(tracks, startAt: 0)
        for _ in 0..<100 where !controller.debugAlbumRunning { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(controller.debugAlbumRunning)
    }

    func testASeekStartsAtThatFrame() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let whole = noise(88_200)
        let timeline = AlbumTimeline(first: try await AlbumReader(url: file(whole[...], in: folder), from: 1))
        var heard: [Float] = []
        while let buffer = try timeline.nextBuffer() { heard += samples(buffer) }
        XCTAssertEqual(heard.count, 44_100 * 2)
        XCTAssertEqual(heard.first, whole[44_100])
    }

    func testTheTrimIsReadOrWorkedOut() {
        XCTAssertEqual(AlbumTrim.smpb(" 00000000 00000840 000001C0 0000000000001000"),
                       AlbumTrim(skip: 2112, keep: 4096, source: "smpb"))
        XCTAssertNil(AlbumTrim.smpb("nothing"))
        XCTAssertEqual(AlbumTrim.guess(total: 10_240, stated: 7_000), AlbumTrim(skip: 2112, keep: 7000, source: "guess"))
        XCTAssertEqual(AlbumTrim.guess(total: 8_192, stated: 7_000), AlbumTrim(skip: 1024, keep: 7000, source: "guess"))
        XCTAssertNil(AlbumTrim.guess(total: 20_000, stated: 7_000))
        XCTAssertNil(AlbumTrim.guess(total: 6_000, stated: 7_000))
    }
}
