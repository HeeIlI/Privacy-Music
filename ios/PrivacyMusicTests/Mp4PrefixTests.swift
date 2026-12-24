import AVFoundation
import XCTest
@testable import PrivacyMusic

/// The fixture has the layout of YouTube's audio files: ftyp, moov(mvex), sidx, then moof+mdat every 5 s, 40 s in all.
/// Made by ffmpeg (`-movflags +frag_keyframe+empty_moov+default_base_moof+global_sidx -brand dash`). No `uuid` boxes:
/// iOS 26 refuses a file that has them, whole or cut. The expected numbers come from the reference prototype
/// (plans/instant/mp4prefix_reference.py), its output checked sample by sample with ffmpeg.
final class Mp4PrefixTests: XCTestCase {
    private func fixture() throws -> [UInt8] {
        let url = try XCTUnwrap(Bundle(for: Mp4PrefixTests.self)
            .url(forResource: "fmp4-sidx-40s", withExtension: "m4a", subdirectory: "Fixtures"))
        return [UInt8](try Data(contentsOf: url))
    }

    func testCutsInsideFirstFragment() throws {
        let made = try XCTUnwrap(Mp4Prefix.make(Array(try fixture().prefix(50_000))))
        XCTAssertEqual(made.seconds, 3.0, accuracy: 0.1)
        XCTAssertEqual(made.fragments, 1)
    }

    func testWholeFragmentsKept() throws {
        let all = try fixture()
        let two = try XCTUnwrap(Mp4Prefix.make(Array(all.prefix(120_000))))
        XCTAssertEqual(two.seconds, 7.31, accuracy: 0.1)
        XCTAssertEqual(two.fragments, 2)
        let whole = try XCTUnwrap(Mp4Prefix.make(all))
        XCTAssertEqual(whole.seconds, 40.02, accuracy: 0.05)
        XCTAssertEqual(whole.fragments, 8)
    }

    func testTooLittleIsNil() throws {
        XCTAssertNil(Mp4Prefix.make(Array(try fixture().prefix(2_000))))
        XCTAssertNil(Mp4Prefix.make((0..<4_000).map { UInt8(truncatingIfNeeded: $0 &* 31) }))
    }

    func testIndexIsRenamed() throws {
        let made = try XCTUnwrap(Mp4Prefix.make(Array(try fixture().prefix(50_000))))
        XCTAssertNil(Data(made.bytes).range(of: Data("sidx".utf8)))
        XCTAssertNotNil(Data(made.bytes).range(of: Data("free".utf8)))
    }

    func testAVFoundationPlaysTheHead() async throws {
        let all = try fixture()
        let made = try XCTUnwrap(Mp4Prefix.make(Array(all.prefix(120_000))))
        let head = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        let full = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        try Data(made.bytes).write(to: head)
        try Data(all).write(to: full)
        defer {
            try? FileManager.default.removeItem(at: head)
            try? FileManager.default.removeItem(at: full)
        }
        let duration = try await AVURLAsset(url: head).load(.duration)
        XCTAssertEqual(duration.seconds, made.seconds, accuracy: 0.1)
        let short = try await samples(head, count: 100_000)
        let long = try await samples(full, count: 100_000)
        XCTAssertEqual(short.count, 100_000)
        XCTAssertEqual(short, long)
    }

    /// Where players are switched: the same times of a head and of the whole file give the same sound.
    func testSameSoundAroundTheJoin() async throws {
        let all = try fixture()
        let made = try XCTUnwrap(Mp4Prefix.make(Array(all.prefix(120_000))))
        let head = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        let full = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        try Data(made.bytes).write(to: head)
        try Data(all).write(to: full)
        defer {
            try? FileManager.default.removeItem(at: head)
            try? FileManager.default.removeItem(at: full)
        }
        // Across the fragment boundary at 5 s and at the head's last half second.
        for from in [4.75, made.seconds - 0.6] {
            let range = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 48_000),
                                    duration: CMTime(seconds: 0.5, preferredTimescale: 48_000))
            let short = try await samples(head, count: .max, range: range)
            let long = try await samples(full, count: .max, range: range)
            XCTAssertGreaterThan(short.count, 20_000, "at \(from)")
            XCTAssertEqual(short, long, "at \(from)")
        }
    }

    /// The first `count` decoded PCM samples; fails if the reader stops on an error.
    private func samples(_ url: URL, count: Int, range: CMTimeRange? = nil) async throws -> [Int16] {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let track = try XCTUnwrap(tracks.first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(output)
        if let range { reader.timeRange = range }
        XCTAssertTrue(reader.startReading())
        var all: [Int16] = []
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            var part = [Int16](repeating: 0, count: CMBlockBufferGetDataLength(block) / 2)
            part.withUnsafeMutableBytes { raw in
                if let base = raw.baseAddress {
                    CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: raw.count, destination: base)
                }
            }
            all += part
        }
        XCTAssertNotEqual(reader.status, .failed)
        return Array(all.prefix(count))
    }
}
