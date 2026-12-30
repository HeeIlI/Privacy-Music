import AVFoundation
import XCTest
@testable import PrivacyMusic

/// PLAN FIX-ios-073-gapless T8: the renderer played for real across one joint.
@MainActor
final class AlbumRendererLiveTests: XCTestCase {
    private func reader(in folder: URL, seconds: Double) async throws -> AlbumReader {
        let url = folder.appendingPathComponent("\(UUID().uuidString).wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format,
                                                    frameCapacity: AVAudioFrameCount(44_100 * seconds)))
        buffer.frameLength = buffer.frameCapacity
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        return try await AlbumReader(url: url)
    }

    func testOneAdvanceOneEndAndAnEvenClock() async throws {
        try AVAudioSession.sharedInstance().setCategory(.playback)
        try AVAudioSession.sharedInstance().setActive(true)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let renderer = AlbumRenderer(first: try await reader(in: folder, seconds: 1.5), from: 0, processor: nil)
        let second = try await reader(in: folder, seconds: 1.5)
        XCTAssertTrue(renderer.append(second))
        var advances: [Int] = [], ends = 0, failures: [String] = []
        renderer.onAdvance = { advances.append($0) }
        renderer.onEnd = { ends += 1 }
        renderer.onFail = { failures.append($0) }
        renderer.start()
        try await Task.sleep(nanoseconds: 4_000_000_000)
        XCTAssertEqual(advances, [1])
        XCTAssertEqual(ends, 1)
        XCTAssertEqual(failures, [])
        // The second song began 1.5 s in: what has sounded of it is what is left of the four seconds.
        XCTAssertEqual(renderer.position, 2.5, accuracy: 0.5)
        renderer.stop()
    }
}
