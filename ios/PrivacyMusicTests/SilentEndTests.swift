import AVFoundation
import XCTest
@testable import PrivacyMusic

final class SilentEndTests: XCTestCase {
    /// A mono CAF of tone and digital silence, in parts of (seconds, tone).
    private func file(_ parts: [(Int, Bool)]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1))
        let writer = try AVAudioFile(forWriting: url, settings: format.settings)
        for (seconds, tone) in parts {
            let frames = AVAudioFrameCount(seconds * 8000)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
            buffer.frameLength = frames
            let samples = try XCTUnwrap(buffer.floatChannelData)[0]
            for i in 0..<Int(frames) { samples[i] = tone ? 0.2 * sin(Float(i) * 0.3) : 0 }
            try writer.write(from: buffer)
        }
        return url
    }

    func testLongSilenceAtTheEndIsCut() throws {
        let half = try XCTUnwrap(QuietTail.silentFrom(url: file([(20, true), (20, false)])))
        XCTAssertEqual(half, 20.4, accuracy: 0.5)
        let long = try XCTUnwrap(QuietTail.silentFrom(url: file([(157, true), (158, false)])))
        XCTAssertEqual(long, 157.4, accuracy: 0.5)
    }

    func testAHiddenTrackAndAShortGapStay() throws {
        XCTAssertNil(QuietTail.silentFrom(url: try file([(20, true), (30, false), (10, true)])))
        XCTAssertNil(QuietTail.silentFrom(url: try file([(30, true), (4, false)])))
    }

    func testOnlyLengthsOfDownloadedSongsSurviveTheSecondCleaning() {
        XCTAssertTrue(SavedLengths.trusted(224.6, downloaded: 225))
        XCTAssertFalse(SavedLengths.trusted(490, downloaded: 225))
        XCTAssertFalse(SavedLengths.trusted(225, downloaded: nil))
    }

    func testOnlyInflatedSavedLengthsAreDropped() {
        XCTAssertTrue(SavedLengths.inflated(315, catalogue: 157))
        XCTAssertFalse(SavedLengths.inflated(170, catalogue: 157))
        XCTAssertFalse(SavedLengths.inflated(315, catalogue: nil))
    }
}
