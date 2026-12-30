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
