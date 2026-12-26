import AVFoundation
import XCTest
@testable import PrivacyMusic

/// PLAN-ios-073-night-opt: less memory for the mix, the same sound and the same numbers.
final class MixMemoryTests: XCTestCase {
    private func wave(_ seconds: Double) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
        let frames = AVAudioFrameCount(seconds * 44100)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let data = try XCTUnwrap(buffer.floatChannelData)
        for i in 0..<Int(frames) {
            data[0][i] = Float(sin(Double(i) * 0.031)) * 0.5
            data[1][i] = Float(sin(Double(i) * 0.007)) * 0.25
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// The read as it was before: block by block through a second array.
    private func copied(_ url: URL, rate: Double, channels: Int) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let track = try XCTUnwrap(tracks.first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var result: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            var part = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size)
            _ = part.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
            }
            result += part
        }
        return result
    }

    func testReadGivesTheSameSamplesAsBefore() async throws {
        let url = try wave(3)
        for (rate, channels) in [(44100.0, 2), (11025.0, 1)] {
            let read = await MixSound.read(url, from: 0, length: nil, rate: rate, channels: channels)
            let before = try await copied(url, rate: rate, channels: channels)
            XCTAssertEqual(read, before)
            XCTAssertFalse(before.isEmpty)
        }
    }

    func testReadGivesUpPastTheMostSamples() async throws {
        let url = try wave(3)
        let over = await MixSound.read(url, from: 0, length: nil, rate: 11025, channels: 1, most: 2 * 11025)
        XCTAssertNil(over)
        let within = await MixSound.read(url, from: 0, length: nil, rate: 11025, channels: 1, most: 4 * 11025)
        XCTAssertEqual(within?.count, 3 * 11025)
    }

    func testALongSongSkipsTheLearnedBeats() {
        XCTAssertTrue(MixAnalysisQueue.learns(nil))
        XCTAssertTrue(MixAnalysisQueue.learns(240))
        // A header of 700 s is a YouTube song of 350 s.
        XCTAssertTrue(MixAnalysisQueue.learns(700))
        XCTAssertFalse(MixAnalysisQueue.learns(1300))
    }

    func testTrackingReturnsTheResultAndKeepsTheHighest() async throws {
        let name = "mix-memory-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let result = await MixMemory.track(.analysis, defaults: defaults) { 7 }
        XCTAssertEqual(result, 7)
        let first = try XCTUnwrap(MixMemory.saved(.analysis, defaults))
        MixMemory.record(.analysis, peak: first + 50, defaults)
        MixMemory.record(.analysis, peak: 1, defaults)
        XCTAssertEqual(MixMemory.saved(.analysis, defaults), first + 50)
        XCTAssertNil(MixMemory.saved(.bridge, defaults))
    }
}
