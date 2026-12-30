import AVFoundation
import XCTest
@testable import PrivacyMusic

/// What an album joint really does on Apple's players (FIX-ios-073-gapless §8). A continuous synthesized signal is
/// cut in two, encoded as AAC, and played across the cut. Path A is AVQueuePlayer, path C is our own decoding into
/// AVSampleBufferAudioRenderer, "stitch" is the two players the app uses now. `meta=0` is the same files with the
/// trimming data taken out. Each run prints one GAPLESS line; the numbers decide the engine.
@MainActor
final class GaplessQueueTests: XCTestCase {
    /// The cut, deliberately not a multiple of the 1024 samples of an AAC packet.
    private static let cut = 441_337
    private static let seconds = 20.0
    private static let lead = 4.0

    /// The signal at time `t`: a sine of continuous phase, and a quiet chirp so that every stretch is unlike the others.
    nonisolated private static func value(_ t: Double) -> Float {
        Float(0.4 * sin(2 * .pi * 997 * t) + 0.05 * sin(2 * .pi * (300 * t + 40 * t * t)))
    }

    private struct Part {
        var url: URL
        /// The rate it was encoded at, and the samples of the signal it holds.
        var rate: Double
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

    func testGaplessProbe() async throws {
        let joint = Double(Self.cut) / 44_100
        let a = try write("a", rate: 44_100, from: 0, count: Self.cut)
        let b = try write("b", rate: 44_100, from: joint, count: Int(Self.seconds * 44_100) - Self.cut)
        let b48 = try write("b48", rate: 48_000, from: joint, count: Int((Self.seconds - joint) * 48_000))
        let bareA = try stripped(a), bareB = try stripped(b)
        for part in [a, b, b48, bareA, bareB] { try await describe(part) }

        let cutA = try await guess(bareA), cutB = try await guess(bareB)
        try await queue("A meta=1 cut=0", a, b)
        try await queue("A meta=0 cut=1", bareA, bareB,
                        trimA: Trim(end: cutA.end), trimB: Trim(start: cutB.start))
        try await queue("A meta=0 cut=0", bareA, bareB)
        try await queue("A meta=1 cut=0 rate=44to48", a, b48)
        try await queue("A meta=1 cut=0 eq=6", a, b, gains: [0, 0, 0, 0, 0, 6, 0, 0, 0, 0])
        try await renderer("C meta=1", a, b)
        try await renderer("C meta=0 cut=1", bareA, bareB,
                           trimA: Trim(end: cutA.end), trimB: Trim(start: cutB.start))
        try await renderer("C meta=1 rate=44to48", a, b48)
        try await stitch("stitch meta=1", a, b)
    }

    // MARK: files

    private func write(_ name: String, rate: Double, from: Double, count: Int) throws -> Part {
        let url = directory.appendingPathComponent("\(name).m4a")
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate,
                                       AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000]
        // The file is closed, and so complete, when `file` goes out of scope.
        do {
            let file = try AVAudioFile(forWriting: url, settings: settings)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                        frameCapacity: AVAudioFrameCount(count)))
            buffer.frameLength = AVAudioFrameCount(count)
            let channels = try XCTUnwrap(buffer.floatChannelData)
            for i in 0..<count {
                let sample = Self.value(from + Double(i) / rate)
                channels[0][i] = sample
                channels[1][i] = sample
            }
            try file.write(from: buffer)
        }
        return Part(url: url, rate: rate, samples: count)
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
        return Part(url: url, rate: part.rate, samples: part.samples)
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
        let milliseconds = (Double(part.samples) / part.rate * 1000).rounded()
        let stated = Int((milliseconds * part.rate / 1000).rounded())
        let extra = total - stated
        let priming = extra >= 2112 ? 2112 : 1024
        print("GAPLESS guess file=\(part.url.lastPathComponent) total=\(total) extra=\(extra) priming=\(priming)")
        guard extra >= 0, extra <= 4096 else { return (0, Double(total) / part.rate) }
        return (Double(priming) / part.rate, Double(priming + stated) / part.rate)
    }

    // MARK: what the taps heard

    private final class Recorder: @unchecked Sendable {
        struct Heard {
            var samples: [Float] = []
            var rate = 0.0
            var firstTime: Double?
            var endTime: Double?
        }

        private let lock = NSLock()
        private var heard: [Int: Heard] = [:]
        private var lastItem = 0
        private var returns = 0

        /// The block of item `index`, its first channel.
        func block(_ index: Int) -> @Sendable (UnsafeMutableAudioBufferListPointer, Int, Double, Double?) -> Void {
            { [self] buffers, frames, rate, time in
                guard let first = buffers.first, let data = first.mData else { return }
                let step = max(1, Int(first.mNumberChannels))
                let samples = data.assumingMemoryBound(to: Float.self)
                lock.lock()
                defer { lock.unlock() }
                if index < lastItem { returns += 1 }
                lastItem = index
                var item = heard[index] ?? Heard()
                item.rate = rate
                if item.firstTime == nil { item.firstTime = time }
                if let time { item.endTime = time + Double(frames) / rate }
                for i in 0..<frames { item.samples.append(samples[i * step]) }
                heard[index] = item
            }
        }

        func item(_ index: Int) -> Heard {
            lock.lock()
            defer { lock.unlock() }
            return heard[index] ?? Heard()
        }

        /// Blocks of the first item that came after blocks of the second.
        var outOfOrder: Int {
            lock.lock()
            defer { lock.unlock() }
            return returns
        }
    }

    private func item(_ part: Part, index: Int, recorder: Recorder, gains: [Float]?) async -> AVPlayerItem {
        let item = AVPlayerItem(url: part.url)
        let tap = EqualizerAudioTap()
        tap.set(gains)
        tap.record = recorder.block(index)
        await Equalizer.attach(to: item, processor: tap)
        XCTAssertNotNil(item.audioMix, "no tap on \(part.url.lastPathComponent)")
        return item
    }

    private func ready(_ item: AVPlayerItem) async throws {
        for _ in 0..<500 {
            if item.status == .readyToPlay { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTFail("not ready: \(String(describing: item.error))")
    }

    /// Where `samples` sit in the signal: the offset, near `expected`, with the least squared difference. Sample `i`
    /// then stands for the signal at (i + offset) / rate.
    nonisolated private static func offset(_ samples: [Float], window: Int, rate: Double, expected: Int) -> Int? {
        let count = 4096, reach = 6000
        guard window >= 0, window + count <= samples.count, rate > 0 else { return nil }
        let first = expected - reach + window
        let reference = (first..<first + 2 * reach + count).map { value(Double($0) / rate) }
        var best = (error: Float.greatestFiniteMagnitude, offset: expected)
        for shift in 0..<2 * reach {
            var error: Float = 0
            for i in 0..<count {
                let difference = samples[window + i] - reference[shift + i]
                error += difference * difference
                if error >= best.error { break }
            }
            if error < best.error { best = (error, expected - reach + shift) }
        }
        return best.offset
    }

    nonisolated private static func decibels(_ samples: ArraySlice<Float>) -> Double {
        guard !samples.isEmpty else { return -120 }
        let power = samples.reduce(0.0) { $0 + Double($1 * $1) } / Double(samples.count)
        return 10 * log10(max(power, 1e-12))
    }

    /// Inserted and lost samples, the quietest 5 ms within 100 ms of the joint, and the step across it.
    private func compare(_ first: [Float], _ second: [Float], rateA: Double, rateB: Double, startA: Int) -> String {
        guard first.count > 24_000, second.count > 16_000 else {
            XCTFail("too little was heard: \(first.count), \(second.count)")
            return "heardA=\(first.count) heardB=\(second.count)"
        }
        let joint = Double(Self.cut) / 44_100
        let cutA = Int((joint * rateA).rounded()), cutB = Int((joint * rateB).rounded())
        guard let offsetA = Self.offset(first, window: first.count - 16_384, rate: rateA, expected: startA),
              let offsetB = Self.offset(second, window: 8192, rate: rateB, expected: cutB) else { return "noMatch" }
        let extraA = first.count + offsetA - cutA, extraB = cutB - offsetB
        let inserted = max(0, extraA) + max(0, extraB), lost = max(0, -extraA) + max(0, -extraB)
        let around = Array(first.suffix(Int(rateA / 10))) + Array(second.prefix(Int(rateB / 10)))
        let five = Int(rateA / 200)
        let quietest = stride(from: 0, through: around.count - five, by: five / 4)
            .map { Self.decibels(around[$0..<$0 + five]) }.min() ?? -120
        let near = Array(first.suffix(Int(rateA / 100))) + Array(second.prefix(Int(rateB / 100)))
        let steps = zip(near, near.dropFirst()).map { abs($1 - $0) }.sorted()
        let typical = max(steps[steps.count / 2], 1e-6)
        let jump = abs(second[0] - first[first.count - 1]) / typical
        return String(format: "insertedSamples=%d lostSamples=%d extraA=%d extraB=%d jump=%.2f minDb=%.1f",
                      inserted, lost, extraA, extraB, jump, quietest)
    }

    // MARK: when the items sounded

    /// The host time at which an item was, or will be, at `position`, from its timebase while it runs.
    private func host(of item: AVPlayerItem, at position: Double) -> Double? {
        guard let base = item.timebase, CMTimebaseGetRate(base) > 0.9 else { return nil }
        let now = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        return now + position - CMTimebaseGetTime(base).seconds
    }

    private static func median(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.sorted()[values.count / 2]
    }

    private func report(_ name: String, _ numbers: String, ends: [Double], starts: [Double], extra: String = "") {
        var gap = "nil"
        if let end = Self.median(ends), let start = Self.median(starts) {
            gap = String(format: "%.1f", (start - end) * 1000)
        }
        print("GAPLESS path=\(name) \(numbers) gapMs=\(gap)\(extra)")
    }

    // MARK: path A

    private func queue(_ name: String, _ a: Part, _ b: Part, trimA: Trim = Trim(), trimB: Trim = Trim(),
                       gains: [Float]? = nil) async throws {
        let recorder = Recorder()
        let first = await item(a, index: 0, recorder: recorder, gains: gains)
        let second = await item(b, index: 1, recorder: recorder, gains: gains)
        if let end = trimA.end { first.forwardPlaybackEndTime = CMTime(seconds: end, preferredTimescale: 44_100) }
        let player = AVQueuePlayer(items: [first])
        try await ready(first)
        let joint = Double(Self.cut) / 44_100
        let from = joint - Self.lead + trimB.start
        await first.seek(to: CMTime(seconds: from, preferredTimescale: 44_100),
                         toleranceBefore: .zero, toleranceAfter: .zero)
        let whole = try await first.asset.load(.duration).seconds
        let endA = trimA.end ?? whole
        if trimB.start > 0 {
            second.seek(to: CMTime(seconds: trimB.start, preferredTimescale: 44_100),
                        toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: nil)
        }
        player.insert(second, after: first)
        player.play()
        var ends: [Double] = [], starts: [Double] = []
        for _ in 0..<1500 {
            if player.currentItem === first, first.currentTime().seconds > endA - 1,
               first.currentTime().seconds < endA - 0.05, let at = host(of: first, at: endA) {
                ends.append(at)
            }
            if player.currentItem === second {
                let time = second.currentTime().seconds
                if time > trimB.start + 0.1, let at = host(of: second, at: trimB.start) { starts.append(at) }
                if time > trimB.start + 2 { break }
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        player.pause()
        let heardA = recorder.item(0), heardB = recorder.item(1)
        var extra = String(format: " order=%d rateA=%.0f rateB=%.0f firstB=%.4f endA=%.4f",
                           recorder.outOfOrder, heardA.rate, heardB.rate,
                           heardB.firstTime ?? -1, heardA.endTime ?? -1)
        if gains != nil {
            let before = Self.decibels(heardA.samples.suffix(Int(heardA.rate / 10)))
            let after = Self.decibels(heardB.samples.prefix(Int(heardB.rate / 10)))
            extra += String(format: " eqStepDb=%.2f", after - before)
        }
        let startA = Int(((heardA.firstTime ?? from) * heardA.rate).rounded())
        let numbers = gains == nil
            ? compare(heardA.samples, heardB.samples, rateA: heardA.rate, rateB: heardB.rate, startA: startA) : ""
        report(name, numbers, ends: ends, starts: starts, extra: extra)
    }

    // MARK: the two players of today

    private func stitch(_ name: String, _ a: Part, _ b: Part) async throws {
        let recorder = Recorder()
        let first = await item(a, index: 0, recorder: recorder, gains: nil)
        let second = await item(b, index: 1, recorder: recorder, gains: nil)
        let leaving = AVPlayer(playerItem: first), coming = AVPlayer(playerItem: second)
        coming.automaticallyWaitsToMinimizeStalling = false
        try await ready(first)
        try await ready(second)
        let from = Double(Self.cut) / 44_100 - Self.lead
        await first.seek(to: CMTime(seconds: from, preferredTimescale: 44_100),
                         toleranceBefore: .zero, toleranceAfter: .zero)
        let length = try await first.asset.load(.duration).seconds
        _ = await coming.preroll(atRate: 1)
        leaving.play()
        var armed = false
        var ends: [Double] = [], starts: [Double] = []
        for _ in 0..<1500 {
            let time = first.currentTime().seconds
            if !armed, time >= length - TransitionPlan.lead {
                armed = true
                let at = TransitionPlan.stitchHostTime(nowHost: CMClockGetTime(CMClockGetHostTimeClock()),
                                                       position: time, length: length)
                coming.setRate(1, time: .invalid, atHostTime: at)
            }
            if time > length - 1, time < length - 0.05, let at = host(of: first, at: length) { ends.append(at) }
            if armed, second.currentTime().seconds > 0.1, let at = host(of: second, at: 0) { starts.append(at) }
            if second.currentTime().seconds > 2 { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        leaving.pause()
        coming.pause()
        let heardA = recorder.item(0), heardB = recorder.item(1)
        let startA = Int(((heardA.firstTime ?? from) * heardA.rate).rounded())
        report(name, compare(heardA.samples, heardB.samples, rateA: heardA.rate, rateB: heardB.rate, startA: startA),
               ends: ends, starts: starts)
    }

    // MARK: path C

    /// The file decoded by us, the buffer's own trim marks obeyed.
    private func decode(_ part: Part, trim: Trim) async throws -> [Float] {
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
            return time.isNumeric ? Int((time.seconds * part.rate).rounded()) : 0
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
        let start = Int((trim.start * part.rate).rounded())
        let end = trim.end.map { Int(($0 * part.rate).rounded()) } ?? samples.count
        return Array(samples[min(start, samples.count)..<max(min(start, samples.count), min(end, samples.count))])
    }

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

    /// Both files decoded, cut and put on one timeline of the renderer, through the app's equalizer processing.
    private func renderer(_ name: String, _ a: Part, _ b: Part, trimA: Trim = Trim(),
                          trimB: Trim = Trim()) async throws {
        let first = try await decode(a, trim: trimA), second = try await decode(b, trim: trimB)
        let startA = max(0, first.count - Int(Self.lead * a.rate))
        let audio = AVSampleBufferAudioRenderer()
        let clock = AVSampleBufferRenderSynchronizer()
        clock.addRenderer(audio)
        let head = Array(first[startA...]), tail = Array(second.prefix(Int(2.5 * b.rate)))
        let joint = CMTime(value: CMTimeValue(head.count), timescale: CMTimeScale(a.rate))
        audio.enqueue(try sampleBuffer(head, rate: a.rate, at: .zero))
        audio.enqueue(try sampleBuffer(tail, rate: b.rate, at: joint))
        clock.setRate(1, time: .zero)
        let wanted = joint.seconds + 2
        for _ in 0..<1000 {
            if clock.currentTime().seconds >= wanted { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let reached = clock.currentTime().seconds
        clock.rate = 0
        let failed = audio.status == .failed ? "1" : "0"
        let numbers = compare(Array(head), second, rateA: a.rate, rateB: b.rate, startA: startA)
        print("GAPLESS path=\(name) \(numbers) played=\(String(format: "%.2f", reached))/\(String(format: "%.2f", wanted)) failed=\(failed)")
    }
}
