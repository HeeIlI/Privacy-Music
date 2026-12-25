import AVFoundation
import XCTest
@testable import PrivacyMusic

/// The two ends of a saved file's sound, against a literal copy of the readers they replaced (as of 8703415).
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

    func testBothEndsAreWhereTheyWere() throws {
        let cases: [[(Double, (Int, Int) -> Float)]] = [
            [(20, tone), (20, silence)],
            [(157, tone), (158, silence)],
            [(20, tone), (30, silence), (10, tone)],
            [(30, tone), (4, silence)],
            [(4.4, tone), (1.6, silence)],
            [(20, tone), (3, fade), (2, silence)],
        ]
        for (number, parts) in cases.enumerated() {
            let url = try file(parts)
            defer { try? FileManager.default.removeItem(at: url) }
            let seconds = parts.reduce(0) { $0 + $1.0 }
            XCTAssertEqual(QuietTail.end(of: url, duration: seconds), oldEnd(of: url, duration: seconds), "\(number)")
            XCTAssertEqual(QuietTail.silentFrom(url: url), oldSilentFrom(url: url), "\(number)")
        }
    }

    private func oldEnd(of url: URL, duration: Double) -> Double? {
        guard url.isFileURL, duration.isFinite, duration > 5,
              let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        let rate = format.sampleRate
        guard (8000...192000).contains(rate), (1...2).contains(format.channelCount),
              !format.isInterleaved, abs(Double(file.length) / rate - duration) < 0.2 else { return nil }
        let frames = AVAudioFrameCount(min(file.length, Int64(rate * 12)))
        guard let samples = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        let start = file.length - Int64(frames)
        file.framePosition = start
        do { try file.read(into: samples, frameCount: frames) } catch { return nil }
        guard samples.frameLength == frames, let data = samples.floatChannelData else { return nil }
        for i in (0..<Int(frames)).reversed() {
            if i % 4096 == 0 && Task.isCancelled { return nil }
            for channel in 0..<Int(format.channelCount) {
                let sample = data[channel][i]
                guard sample.isFinite else { return nil }
                if abs(sample) > 0.0001 {
                    let last = Double(start + Int64(i + 1)) / rate
                    return QuietTail.cut(duration: duration, lastSound: last)
                }
            }
        }
        return nil
    }

    private func oldSilentFrom(url: URL) -> Double? {
        guard url.isFileURL, let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        let rate = format.sampleRate
        guard (8000...192000).contains(rate), (1...2).contains(format.channelCount), !format.isInterleaved,
              Double(file.length) > rate * 10 else { return nil }
        let block = Int64(rate * 2)
        guard let samples = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(block)) else { return nil }
        var end = file.length
        while end > 0 {
            guard !Task.isCancelled else { return nil }
            let start = max(0, end - block)
            file.framePosition = start
            samples.frameLength = 0
            do { try file.read(into: samples, frameCount: AVAudioFrameCount(end - start)) } catch { return nil }
            guard samples.frameLength > 0, let data = samples.floatChannelData else { return nil }
            for i in (0..<Int(samples.frameLength)).reversed() {
                for channel in 0..<Int(format.channelCount) where !(abs(data[channel][i]) <= 0.001) {
                    return QuietTail.silentCut(duration: Double(file.length) / rate, lastSound: Double(start + Int64(i + 1)) / rate)
                }
            }
            end = start
        }
        return nil
    }
}
