import AVFoundation
import XCTest
@testable import PrivacyMusic

/// The two ends of a saved file's sound, at the places the parts of the file put them. One read of a whole tail can
/// come back short, so no reader of it serves as the measure here.
final class SoundEndTests: XCTestCase {
    /// A mono CAF made of (seconds, level of the sample at a frame of that part).
    private func file(_ parts: [(Double, (Int, Int) -> Float)]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1))
        let writer = try AVAudioFile(forWriting: url, settings: format.settings)
        for (seconds, level) in parts {
            let frames = Int(seconds * 8000)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
            buffer.frameLength = AVAudioFrameCount(frames)
            let samples = try XCTUnwrap(buffer.floatChannelData)[0]
            for i in 0..<frames { samples[i] = level(i, frames) }
            try writer.write(from: buffer)
        }
        return url
    }

    private let tone: (Int, Int) -> Float = { i, _ in 0.2 * sin(Float(i) * 0.3) }
    private let silence: (Int, Int) -> Float = { _, _ in 0 }
    /// From the tone's level down to -70 dB.
    private let fade: (Int, Int) -> Float = { i, frames in
        0.2 * pow(10, -(Float(i) / Float(frames)) * 56 / 20) * sin(Float(i) * 0.3)
    }

    func testBothEndsAreWhereTheSoundStops() throws {
        // The parts, where the next song may start (about -80 dB), where the song itself ends (about -60 dB).
        let cases: [(parts: [(Double, (Int, Int) -> Float)], tail: Double?, silence: Double?)] = [
            ([(20, tone), (20, silence)], nil, 20.4),
            ([(157, tone), (158, silence)], nil, 157.4),
            ([(20, tone), (30, silence), (10, tone)], nil, nil),
            ([(30, tone), (4, silence)], 30.4, nil),
            ([(4.4, tone), (1.6, silence)], 4.8, nil),
            ([(20, tone), (3, fade), (2, silence)], 23.4, nil),
        ]
        for (number, one) in cases.enumerated() {
            let url = try file(one.parts)
            defer { try? FileManager.default.removeItem(at: url) }
            let seconds = one.parts.reduce(0) { $0 + $1.0 }
            check(QuietTail.end(of: url, duration: seconds), one.tail, "tail \(number)")
            check(QuietTail.silentFrom(url: url), one.silence, "silence \(number)")
        }
    }

    private func check(_ found: Double?, _ expected: Double?, _ message: String) {
        guard let found, let expected else { return XCTAssertEqual(found, expected, message) }
        XCTAssertEqual(found, expected, accuracy: 0.01, message)
    }
}
