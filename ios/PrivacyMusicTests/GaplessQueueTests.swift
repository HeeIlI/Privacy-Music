import Accelerate
import AVFoundation
import XCTest
@testable import PrivacyMusic

/// The core of path C for album joints (FIX-ios-073-gapless, probe 2): the files decoded, trimmed and fed on one
/// timeline. The signal is band-limited noise from a fixed seed, which says by its own content where in it we are:
/// each 10 ms of the result is looked for in the original, and the change of its offset across the joint is what
/// was put in (+) or lost (-). A player's mixed output cannot be recorded here, so only what we hand over is
/// measured; the live run only shows that the renderer plays it across the joint.
@MainActor
final class GaplessQueueTests: XCTestCase {
    /// The cut, deliberately not a multiple of the 1024 samples of an AAC packet.
    private static let cut = 441_337
    private static let rate = 44_100.0
    /// The frames of one buffer of the feeder.
    private static let chunk = 22_050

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

    private struct Trim {
        var start = 0.0
        var end: Double?
    }

    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("gapless-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try AVAudioSession.sharedInstance().setCategory(.playback)
        try AVAudioSession.sharedInstance().setActive(true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // One test a variant: a crash in one does not hide the other.

    /// The files decoded, trimmed and put end to end.
    func test0Offline() async throws {
        let files = try await files()
        try await offline("offline meta=1", files.a, files.b)
        // The control: how much the encoder adds when nothing is cut.
        try await offline("offline meta=0 cut=0", files.bareA, files.bareB)
        let cutA = try await guess(files.bareA), cutB = try await guess(files.bareB)
        try await offline("offline meta=0 cut=1", files.bareA, files.bareB,
                          trimA: Trim(end: cutA.end), trimB: Trim(start: cutB.start))
    }

    /// The same as the app will feed it: buffers with their trim marks, one after another on the timeline.
    func test1Feeder() async throws {
        let files = try await files()
        try await feed("C meta=1", files.a, files.b)
        let cutA = try await guess(files.bareA), cutB = try await guess(files.bareB)
        try await feed("C meta=0 cut=1", files.bareA, files.bareB,
                       trimA: Trim(end: cutA.end), trimB: Trim(start: cutB.start))
    }

    /// The app's own reader and timeline (path C), on the same files.
    func test2Engine() async throws {
        let files = try await files()
        try await engine("engine meta=1", files.a, files.b)
        try await engine("engine meta=0", files.bareA, files.bareB)
    }

    private func engine(_ name: String, _ a: Part, _ b: Part) async throws {
        func reader(_ part: Part) async throws -> AlbumReader {
            // The stated length to the millisecond, as YouTube gives it.
            let stated = (Double(part.samples) / Self.rate * 1000).rounded() / 1000
            return try await AlbumReader(url: part.url, stated: stated)
        }
        let timeline = AlbumTimeline(first: try await reader(a))
        let second = try await reader(b)
        XCTAssertTrue(timeline.append(second), name)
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
        let marks = timeline.marks.map { "\($0.song):\($0.frame):\($0.trim.source):\($0.trim.skip)" }.joined(separator: ",")
        XCTAssertEqual(broken, 0, name)
        measure(name, heard, start: 0, extra: " brokenStamps=\(broken) marks=\(marks) wanted=\(a.samples + b.samples)")
    }

    private struct Files {
        var a, b, bareA, bareB: Part
    }

    private func files() async throws -> Files {
        let a = try write("a", from: 0, count: Self.cut)
        let b = try write("b", from: Self.cut, count: Self.original.count - Self.cut)
        let files = Files(a: a, b: b, bareA: try stripped(a), bareB: try stripped(b))
        for part in [files.a, files.b, files.bareA, files.bareB] { try await describe(part) }
        return files
    }

    // MARK: files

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

    private func track(_ url: URL) async throws -> (AVURLAsset, AVAssetTrack) {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        return (asset, try XCTUnwrap(tracks.first))
    }

    /// The AAC packets as stored, and the frames they hold.
    private func packets(_ part: Part) async throws -> Int {
        let (asset, track) = try await track(part.url)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var count = 0
        while let buffer = output.copyNextSampleBuffer() { count += CMSampleBufferGetNumSamples(buffer) }
        return count
    }

    private func describe(_ part: Part) async throws {
        let (asset, track) = try await track(part.url)
        let duration = try await asset.load(.duration).seconds
        let segments = try await track.load(.segments)
        let start = segments.first?.timeMapping.source.start.seconds ?? -1
        let count = try await packets(part)
        print(String(format: "GAPLESS file=%@ samples=%d packets=%d duration=%.6f segmentStart=%.6f",
                     part.url.lastPathComponent, part.samples, count, duration, start))
    }

    /// §7.1(c): the encoder's additions worked out from the stated length, to the millisecond YouTube gives.
    private func guess(_ part: Part) async throws -> (start: Double, end: Double) {
        let total = try await packets(part) * 1024
        let milliseconds = (Double(part.samples) / Self.rate * 1000).rounded()
        let stated = Int((milliseconds * Self.rate / 1000).rounded())
        let extra = total - stated
        let priming = extra >= 2112 ? 2112 : 1024
        print("GAPLESS guess file=\(part.url.lastPathComponent) total=\(total) extra=\(extra) priming=\(priming)")
        guard extra >= 0, extra <= 4096 else { return (0, Double(total) / Self.rate) }
        return (Double(priming) / Self.rate, Double(priming + stated) / Self.rate)
    }

    // MARK: the measure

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

    /// `samples[i]` should be the original's `start + i`. Inserted samples are how much later the second second after
    /// the joint runs than the one before it; silent windows are those below -60 dB that are found nowhere.
    private func measure(_ name: String, _ samples: [Float], start: Int, extra: String = "") {
        let joint = Self.cut - start
        var before: [Int] = [], after: [Int] = []
        var silent = 0, unmatched = 0
        for at in stride(from: joint - 44_100, to: joint + 44_100, by: 441) {
            guard let found = window(samples, at: at, expected: start + at) else { continue }
            if found.match < 0.5 {
                if found.decibels < -60 { silent += 1 } else { unmatched += 1 }
                continue
            }
            if at + 441 <= joint { before.append(found.offset) }
            if at >= joint { after.append(found.offset) }
        }
        guard before.count > 50, after.count > 50 else {
            print("GAPLESS path=\(name) unmeasured before=\(before.count) after=\(after.count) silent=\(silent) heard=\(samples.count)\(extra)")
            XCTFail("\(name): too little was found in the original")
            return
        }
        let early = before.sorted()[before.count / 2], late = after.sorted()[after.count / 2]
        // Later sound shows as an earlier place in the original.
        print("GAPLESS path=\(name) inserted=\(early - late) offsetBefore=\(early) offsetAfter=\(late) silentWindows=\(silent) unmatched=\(unmatched) heard=\(samples.count)\(extra)")
    }

    // MARK: offline

    /// The step across the joint against the typical step within 10 ms of it.
    private func jump(_ first: [Float], _ second: [Float]) -> Float {
        let near = Array(first.suffix(441)) + Array(second.prefix(441))
        let steps = zip(near, near.dropFirst()).map { abs($1 - $0) }.sorted()
        guard let last = first.last, let next = second.first, !steps.isEmpty else { return -1 }
        return abs(next - last) / max(steps[steps.count / 2], 1e-6)
    }

    private func offline(_ name: String, _ a: Part, _ b: Part, trimA: Trim = Trim(), trimB: Trim = Trim()) async throws {
        let first = try trimmed(await decode(a), trimA), second = try trimmed(await decode(b), trimB)
        measure(name, first + second, start: 0, extra: String(
            format: " jump=%.2f framesA=%d/%d framesB=%d/%d", jump(first, second),
            first.count, a.samples, second.count, b.samples))
    }

    // MARK: path C

    /// The file decoded by us, the reader's own trim marks obeyed.
    private func decode(_ part: Part) async throws -> [Float] {
        let (asset, track) = try await track(part.url)
        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32,
                                       AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
                                       AVNumberOfChannelsKey: 1]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        func frames(_ buffer: CMSampleBuffer, _ key: CFString) -> Int {
            guard let value = CMGetAttachment(buffer, key: key, attachmentModeOut: nil) else { return 0 }
            let time = CMTimeMakeFromDictionary((value as! CFDictionary))
            return time.isNumeric ? Int((time.seconds * Self.rate).rounded()) : 0
        }
        var samples: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            var chunk = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
            chunk.withUnsafeMutableBytes { bytes in
                if let base = bytes.baseAddress {
                    CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes.count, destination: base)
                }
            }
            let head = frames(buffer, kCMSampleBufferAttachmentKey_TrimDurationAtStart)
            let tail = frames(buffer, kCMSampleBufferAttachmentKey_TrimDurationAtEnd)
            if head > 0 || tail > 0 {
                print("GAPLESS trimMarks file=\(part.url.lastPathComponent) start=\(head) end=\(tail)")
            }
            samples += chunk.dropFirst(head).dropLast(tail)
        }
        return samples
    }

    /// The frames that stay: from `trim.start` to `trim.end`.
    private func kept(_ count: Int, _ trim: Trim) -> Range<Int> {
        let start = min(count, Int((trim.start * Self.rate).rounded()))
        let end = trim.end.map { Int(($0 * Self.rate).rounded()) } ?? count
        return start..<max(start, min(count, end))
    }

    private func trimmed(_ samples: [Float], _ trim: Trim) -> [Float] { Array(samples[kept(samples.count, trim)]) }

    private func sampleBuffer(_ samples: [Float], rate: Double, at time: CMTime) throws -> CMSampleBuffer {
        var description = AudioStreamBasicDescription(
            mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 4,
            mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &description, layoutSize: 0, layout: nil,
                                       magicCookieSize: 0, magicCookie: nil, extensions: nil,
                                       formatDescriptionOut: &format)
        let length = samples.count * 4
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: length,
                                           blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
                                           offsetToData: 0, dataLength: length,
                                           flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        let data = try XCTUnwrap(block)
        samples.withUnsafeBytes { bytes in
            if let base = bytes.baseAddress {
                CMBlockBufferReplaceDataBytes(with: base, blockBuffer: data, offsetIntoDestination: 0, dataLength: length)
            }
        }
        var buffer: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: data, formatDescription: try XCTUnwrap(format),
            sampleCount: samples.count, presentationTimeStamp: time, packetDescriptions: nil,
            sampleBufferOut: &buffer)
        return try XCTUnwrap(buffer)
    }

    /// One file as the app will hand it over: buffers of half a second, what is to be cut marked on them, each
    /// starting to sound where the one before ends. `at` is moved on by what will sound.
    private func buffers(_ samples: [Float], trim: Trim, at time: inout CMTime) throws
        -> [(buffer: CMSampleBuffer, samples: [Float], head: Int, tail: Int)] {
        let stays = kept(samples.count, trim)
        var made: [(buffer: CMSampleBuffer, samples: [Float], head: Int, tail: Int)] = []
        for from in stride(from: 0, to: samples.count, by: Self.chunk) {
            let to = min(samples.count, from + Self.chunk)
            let sounding = max(from, stays.lowerBound)..<max(max(from, stays.lowerBound), min(to, stays.upperBound))
            guard !sounding.isEmpty else { continue }
            let head = sounding.lowerBound - from, tail = to - sounding.upperBound
            let chunk = Array(samples[from..<to])
            // The stamp is that of the first stored frame: it sounds `head` frames later.
            let stamp = CMTimeSubtract(time, CMTime(value: CMTimeValue(head), timescale: 44_100))
            let buffer = try sampleBuffer(chunk, rate: Self.rate, at: stamp)
            for (frames, key) in [(head, kCMSampleBufferAttachmentKey_TrimDurationAtStart),
                                  (tail, kCMSampleBufferAttachmentKey_TrimDurationAtEnd)] where frames > 0 {
                let length = CMTimeCopyAsDictionary(CMTime(value: CMTimeValue(frames), timescale: 44_100),
                                                    allocator: kCFAllocatorDefault)
                CMSetAttachment(buffer, key: key, value: length, attachmentMode: kCMAttachmentMode_ShouldPropagate)
            }
            made.append((buffer, chunk, head, tail))
            time = CMTimeAdd(time, CMTime(value: CMTimeValue(sounding.count), timescale: 44_100))
        }
        return made
    }

    private func feed(_ name: String, _ a: Part, _ b: Part, trimA: Trim = Trim(), trimB: Trim = Trim()) async throws {
        let first = try await decode(a), second = try await decode(b)
        var time = CMTime.zero
        let one = try buffers(first, trim: trimA, at: &time)
        let joint = time
        let all = try one + buffers(second, trim: trimB, at: &time)

        // Each buffer must sound exactly where the one before stops: no hole, no overlap.
        var broken = 0
        for (before, after) in zip(all, all.dropFirst()) {
            let end = CMTimeAdd(CMSampleBufferGetOutputPresentationTimeStamp(before.buffer),
                                CMSampleBufferGetOutputDuration(before.buffer))
            let next = CMSampleBufferGetOutputPresentationTimeStamp(after.buffer)
            if Int((CMTimeSubtract(next, end).seconds * Self.rate).rounded()) != 0 { broken += 1 }
        }
        let handed = all.flatMap { $0.samples.dropFirst($0.head).dropLast($0.tail) }
        let same = handed == trimmed(first, trimA) + trimmed(second, trimB)
        XCTAssertEqual(broken, 0, name)
        XCTAssertTrue(same, "\(name): the feeder's sound is not the offline one")

        // And the renderer plays it across the joint: from 2 s before to 2 s after.
        let audio = AVSampleBufferAudioRenderer()
        let clock = AVSampleBufferRenderSynchronizer()
        clock.addRenderer(audio)
        let start = CMTimeSubtract(joint, CMTime(seconds: 2, preferredTimescale: 44_100))
        let wanted = joint.seconds + 2
        for entry in all {
            let from = CMSampleBufferGetOutputPresentationTimeStamp(entry.buffer)
            let to = CMTimeAdd(from, CMSampleBufferGetOutputDuration(entry.buffer))
            if to.seconds > start.seconds, from.seconds < wanted + 0.5 { audio.enqueue(entry.buffer) }
        }
        clock.setRate(1, time: start)
        var stalls = 0, last = start.seconds
        for _ in 0..<60 {
            try await Task.sleep(nanoseconds: 100_000_000)
            let now = clock.currentTime().seconds
            if now - last < 0.05 { stalls += 1 }
            last = now
            if now >= wanted { break }
        }
        clock.rate = 0
        let failed = audio.status == .failed ? "1" : "0"
        print("GAPLESS path=\(name) buffers=\(all.count) brokenStamps=\(broken) samePCM=\(same ? 1 : 0) played=\(String(format: "%.2f", last))/\(String(format: "%.2f", wanted)) stalls=\(stalls) failed=\(failed) error=\(audio.error?.localizedDescription ?? "-")")
        XCTAssertNotEqual(audio.status, .failed, name)
        XCTAssertNil(audio.error, name)
        audio.flush()
    }
}
