import AVFoundation
import XCTest
@testable import PrivacyMusic

final class MixBandsTests: XCTestCase {
    /// Two seconds of one tone.
    private func tone(_ frequency: Double) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 88200))
        buffer.frameLength = 88200
        let data = try XCTUnwrap(buffer.floatChannelData)
        for i in 0..<88200 { data[0][i] = Float(sin(2 * Double.pi * frequency * Double(i) / 44100)) * 0.5 }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        return url
    }

    /// The energy of each band before it is scaled to its own loudest moment is what tells the tones apart, so
    /// three tones are played in one file, each at the same loudness.
    private func chord() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 264_600))
        buffer.frameLength = 264_600
        let data = try XCTUnwrap(buffer.floatChannelData)
        for i in 0..<264_600 {
            let frequency = [100.0, 1000.0, 5000.0][i / 88200]
            data[0][i] = Float(sin(2 * Double.pi * frequency * Double(i) / 44100)) * 0.5
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        return url
    }

    private func mean(_ values: [UInt8], _ range: Range<Int>) -> Double {
        Double(values[range].reduce(0) { $0 + Int($1) }) / Double(range.count)
    }

    func testLowMiddleAndHighTonesShowInTheirOwnBand() async throws {
        let url = try chord()
        defer { try? FileManager.default.removeItem(at: url) }
        let found = await MixBandsStore.bands(url)
        let bands = try XCTUnwrap(found)
        XCTAssertEqual(Double(bands.count), 600, accuracy: 5)
        // The middle of each two-second tone, 10 ms to a place.
        let low = 50..<150, middle = 250..<350, high = 450..<550
        XCTAssertGreaterThan(mean(bands.low, low), 3 * mean(bands.high, low))
        XCTAssertGreaterThan(mean(bands.high, high), 3 * mean(bands.low, high))
        XCTAssertGreaterThan(mean(bands.mid, middle), mean(bands.low, middle))
        XCTAssertGreaterThan(mean(bands.mid, middle), mean(bands.high, middle))
    }

    func testTheBandsAreKeptOnDisk() async throws {
        let url = try tone(440)
        let kept = MixBandsStore.cacheFile(for: url)
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: kept)
        }
        let found = await MixBandsStore.bands(url)
        let bands = try XCTUnwrap(found)
        let saved = try PropertyListDecoder().decode(MixBands.self, from: Data(contentsOf: kept))
        XCTAssertEqual(saved, bands)
    }
}
