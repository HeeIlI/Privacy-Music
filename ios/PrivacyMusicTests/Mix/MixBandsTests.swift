import AVFoundation
import XCTest
@testable import PrivacyMusic

final class MixBandsTests: XCTestCase {
    func testStreamedOutlineKeepsPartialWindowsAcrossBlocks() async throws {
        try XCTSkipIf(PhonePolicy.hot, "A hot device intentionally skips new waveforms")
        let url = try tone(440)
        defer { try? FileManager.default.removeItem(at: url) }
        let outline = await MixSound.outline(url)
        let samples = await MixSound.read(url, from: 0, length: 2, rate: 11025, channels: 1)
        let pcm = try XCTUnwrap(samples)
        var expected: [Float] = []
        for start in stride(from: 0, to: pcm.count, by: 110) {
            let block = pcm[start..<min(start + 110, pcm.count)]
            expected.append((block.reduce(Float.zero) { $0 + $1 * $1 } / Float(block.count)).squareRoot())
        }
        let peak = try XCTUnwrap(expected.max())
        XCTAssertEqual(outline.count, expected.count)
        for (x, y) in zip(outline, expected) { XCTAssertEqual(x, y / peak, accuracy: 0.0001) }
    }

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

    /// The wave's three colours have to be read on every column, whatever band is the loud one.
    func testTheLayersAreNestedAndEachOneShows() {
        let levels: [Float] = [0, 0.1, 0.3, 0.7, 1]
        for low in levels {
            for mid in levels {
                for high in levels {
                    let column = MixWave.Column.layered(low: low, mid: mid, high: high)
                    XCTAssertEqual(column.outer, max(low, mid, high))
                    guard column.outer > 0 else { continue }
                    let middle = column.middle / column.outer, core = column.core / column.outer
                    XCTAssertTrue((0.45...0.81).contains(middle), "\(low) \(mid) \(high)")
                    XCTAssertTrue((0.19...0.66).contains(core), "\(low) \(mid) \(high)")
                    XCTAssertGreaterThanOrEqual(middle - core, 0.14)
                }
            }
        }
        let even = MixWave.Column.layered(low: 0.6, mid: 0.6, high: 0.6)
        XCTAssertEqual(even.middle / even.outer, 0.68, accuracy: 0.02)
        XCTAssertEqual(even.core / even.outer, 0.35, accuracy: 0.02)
        let bass = MixWave.Column.layered(low: 1, mid: 0.2, high: 0.1)
        let bright = MixWave.Column.layered(low: 0.1, mid: 0.2, high: 1)
        XCTAssertLessThan(bass.middle, bright.middle)
        XCTAssertLessThan(bass.core, bright.core)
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
