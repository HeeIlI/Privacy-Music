import Accelerate
import AVFoundation
import XCTest
@testable import PrivacyMusic

/// PLAN FIX-ios-073-gapless, the offline part of probe 2: two AAC files cut from one made-up signal, read and put
/// end to end by the app's own code, then looked for in the signal they were cut from.
@MainActor
final class AlbumJoinTests: XCTestCase {
    /// The cut, deliberately not a multiple of the 1024 samples of an AAC packet.
    private static let cut = 441_337
    private static let rate = 44_100.0

    /// 20 s of noise between 1 and 8 kHz at -12 dBFS, the same on every run.
    nonisolated private static let original: [Float] = {
        var seed: UInt64 = 0x5EED_0F_6A9
        func white() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(seed >> 11) / Double(1 << 53) * 2 - 1
        }
        struct Biquad {
            var b0 = 0.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0, z1 = 0.0, z2 = 0.0
            init(frequency: Double, high: Bool) {
                let w = 2 * Double.pi * frequency / 44_100, alpha = sin(w) / 2.0.squareRoot(), c = cos(w)
                let a0 = 1 + alpha
                b0 = (high ? (1 + c) / 2 : (1 - c) / 2) / a0
                b1 = (high ? -(1 + c) : 1 - c) / a0
                b2 = b0
                a1 = -2 * c / a0
                a2 = (1 - alpha) / a0
            }
            mutating func next(_ x: Double) -> Double {
                let y = b0 * x + z1
                z1 = b1 * x - a1 * y + z2
                z2 = b2 * x - a2 * y
                return y
            }
        }
        var high = Biquad(frequency: 1000, high: true), low = Biquad(frequency: 8000, high: false)
        var samples = (0..<882_000).map { _ in low.next(high.next(white())) }
        let level = (samples.reduce(0) { $0 + $1 * $1 } / Double(samples.count)).squareRoot()
        let gain = pow(10, -12.0 / 20) / level
        for i in samples.indices { samples[i] = max(-0.99, min(0.99, samples[i] * gain)) }
        return samples.map(Float.init)
    }()

    private struct Part {
        var url: URL
        /// Where its first sample is in the original, and how many it holds.
        var from: Int
        var samples: Int
    }

    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("join-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Files that say what the encoder added: not one sample put in or lost.
    func testFilesThatSayWhatWasAddedJoinToTheSample() async throws {
        let (a, b) = try files()
        let joined = try await join(a, b)
        XCTAssertEqual(joined.broken, 0)
        XCTAssertEqual(joined.heard.count, Self.original.count, joined.marks)
        let found = try XCTUnwrap(measure(joined.heard), joined.marks)
        XCTAssertEqual(found.inserted, 0, joined.marks)
        XCTAssertEqual(found.unmatched, 0, joined.marks)
        XCTAssertEqual(found.silent, 0, joined.marks)
    }

    /// Files that say nothing are cut by the stated length, which is rounded to a millisecond: within that.
    func testFilesThatSayNothingAreCutByTheStatedLength() async throws {
        let (a, b) = try files()
        let joined = try await join(try stripped(a), try stripped(b))
        XCTAssertEqual(joined.broken, 0)
        XCTAssertEqual(Double(joined.heard.count), Double(Self.original.count), accuracy: 45, joined.marks)
        let found = try XCTUnwrap(measure(joined.heard), joined.marks)
        XCTAssertLessThanOrEqual(abs(found.inserted), 45, joined.marks)
        XCTAssertEqual(found.silent, 0, joined.marks)
    }

    // MARK: files

    private func files() throws -> (Part, Part) {
        (try write("a", from: 0, count: Self.cut),
         try write("b", from: Self.cut, count: Self.original.count - Self.cut))
    }

    private func write(_ name: String, from: Int, count: Int) throws -> Part {
        let url = directory.appendingPathComponent("\(name).m4a")
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Self.rate,
                                       AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000]
        // The file is closed, and so complete, when `file` goes out of scope.
        do {
            let file = try AVAudioFile(forWriting: url, settings: settings)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                        frameCapacity: AVAudioFrameCount(count)))
            buffer.frameLength = AVAudioFrameCount(count)
            let channels = try XCTUnwrap(buffer.floatChannelData)
            for i in 0..<count {
                channels[0][i] = Self.original[from + i]
                channels[1][i] = Self.original[from + i]
            }
            try file.write(from: buffer)
        }
        return Part(url: url, from: from, samples: count)
    }

    /// The same packets with no edit list and no iTunSMPB: those boxes of `moov` are renamed to `free`, so that
    /// no offset moves.
    private func stripped(_ part: Part) throws -> Part {
        var data = try Data(contentsOf: part.url)
        var at = 0
        while at + 8 <= data.count {
            var size = data[at..<at + 4].reduce(0) { $0 << 8 | Int($1) }
            let kind = String(decoding: data[at + 4..<at + 8], as: UTF8.self)
            if size == 1, at + 16 <= data.count { size = data[at + 8..<at + 16].reduce(0) { $0 << 8 | Int($1) } }
            if size == 0 { size = data.count - at }
            guard size >= 8, at + size <= data.count else { break }
            if kind == "moov" {
                for name in ["edts", "udta"] {
                    var from = at + 8
                    while let found = data.range(of: Data(name.utf8), in: from..<at + size) {
                        data.replaceSubrange(found, with: Data("free".utf8))
                        from = found.upperBound
                    }
                }
            }
            at += size
        }
        let url = directory.appendingPathComponent("bare-" + part.url.lastPathComponent)
        try data.write(to: url)
        return Part(url: url, from: part.from, samples: part.samples)
    }

    private struct Window {
        /// Where in the original the window was found, less where it was expected.
        var offset: Int
        var match: Float
        var decibels: Double
    }

    /// `samples[at ..< at+441]` looked for in the original within 4096 samples of `expected`.
    private func window(_ samples: [Float], at: Int, expected: Int) -> Window? {
        let size = 441, reach = 4096
        guard at >= 0, at + size <= samples.count, expected - reach >= 0,
              expected + reach + size <= Self.original.count else { return nil }
        var found = [Float](repeating: 0, count: 2 * reach + 1)
        var energy: Float = 0
        var best: Float = 0
        var index: vDSP_Length = 0
        samples.withUnsafeBufferPointer { samples in
            Self.original.withUnsafeBufferPointer { original in
                guard let wanted = samples.baseAddress, let whole = original.baseAddress else { return }
                vDSP_conv(whole + expected - reach, 1, wanted + at, 1, &found, 1,
                          vDSP_Length(2 * reach + 1), vDSP_Length(size))
                vDSP_svesq(wanted + at, 1, &energy, vDSP_Length(size))
                vDSP_maxvi(found, 1, &best, &index, vDSP_Length(found.count))
            }
        }
        var other: Float = 0
        Self.original.withUnsafeBufferPointer { original in
            guard let whole = original.baseAddress else { return }
            vDSP_svesq(whole + expected - reach + Int(index), 1, &other, vDSP_Length(size))
        }
        let match = energy > 0 && other > 0 ? best / (energy * other).squareRoot() : 0
        return Window(offset: Int(index) - reach, match: match,
                      decibels: 10 * log10(max(Double(energy) / Double(size), 1e-12)))
    }

    /// Inserted samples are how much later the second after the joint runs than the one before it (negative:
    /// lost). nil: too little of the signal was found to say.
    private func measure(_ samples: [Float]) -> (inserted: Int, unmatched: Int, silent: Int)? {
        let joint = Self.cut
        var before: [Int] = [], after: [Int] = []
        var silent = 0, unmatched = 0
        for at in stride(from: joint - 44_100, to: joint + 44_100, by: 441) {
            guard let found = window(samples, at: at, expected: at) else { continue }
            if found.match < 0.5 {
                if found.decibels < -60 { silent += 1 } else { unmatched += 1 }
                continue
            }
            if at + 441 <= joint { before.append(found.offset) }
            if at >= joint { after.append(found.offset) }
        }
        guard before.count > 50, after.count > 50 else { return nil }
        return (before.sorted()[before.count / 2] - after.sorted()[after.count / 2], unmatched, silent)
    }

    /// Both files through `AlbumReader` and `AlbumTimeline`, as the renderer is fed: the left channel, the number
    /// of buffers that did not start where the one before stopped, and how each file was trimmed.
    private func join(_ a: Part, _ b: Part) async throws -> (heard: [Float], broken: Int, marks: String) {
        func reader(_ part: Part) async throws -> AlbumReader {
            // The stated length to the millisecond, as YouTube gives it.
            let stated = (Double(part.samples) / Self.rate * 1000).rounded() / 1000
            return try await AlbumReader(url: part.url, stated: stated)
        }
        let timeline = AlbumTimeline(first: try await reader(a))
        let second = try await reader(b)
        XCTAssertTrue(timeline.append(second))
        var heard: [Float] = []
        var end = CMTime.zero, broken = 0
        while let buffer = try timeline.nextBuffer() {
            if CMSampleBufferGetPresentationTimeStamp(buffer) != end { broken += 1 }
            end = CMTimeAdd(end, CMSampleBufferGetDuration(buffer))
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            var samples = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
            samples.withUnsafeMutableBytes { bytes in
                if let base = bytes.baseAddress {
                    CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes.count, destination: base)
                }
            }
            heard += stride(from: 0, to: samples.count, by: 2).map { samples[$0] }
        }
        let marks = timeline.marks.map { "\($0.song):\($0.frame):\($0.trim.source):\($0.trim.skip)" }
            .joined(separator: ",")
        return (heard, broken, marks)
    }
}
