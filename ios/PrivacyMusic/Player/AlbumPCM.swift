import AVFoundation

/// Path C of FIX-ios-073-gapless: the songs of one record decoded here, the encoder's own additions taken off, and
/// handed to the renderer one after another on one timeline.

/// Which frames of a decoded file are the song. `keep` nil: everything from `skip` on.
struct AlbumTrim: Equatable, Sendable {
    var skip = 0
    var keep: Int?
    /// "elst" (the reader obeyed the file's edit list), "smpb", "guess" or "none".
    var source = "none"

    /// §7.1(c): the additions worked out from the packets the file holds and the stated length in frames. nil: what
    /// is left over is no AAC encoder's.
    static func guess(total: Int, stated: Int) -> AlbumTrim? {
        let extra = total - stated
        guard stated > 0, (0...4096).contains(extra) else { return nil }
        let priming = extra >= 2112 ? 2112 : min(1024, extra)
        return AlbumTrim(skip: priming, keep: stated, source: "guess")
    }

    /// The text of iTunSMPB: a zero, the priming, the padding and the song's frames, in hexadecimal.
    static func smpb(_ text: String) -> AlbumTrim? {
        let fields = text.split(separator: " ").map { Int($0, radix: 16) }
        guard fields.count >= 4, let priming = fields[1], let frames = fields[3], priming >= 0, priming <= 8192,
              frames > 0 else { return nil }
        return AlbumTrim(skip: priming, keep: frames, source: "smpb")
    }
}

/// One file, read a block at a time as stereo Float32 at its own rate: never decoded whole. Not thread-safe.
final class AlbumReader: @unchecked Sendable {
    static let channels = 2
    let url: URL
    let rate: Double
    let trim: AlbumTrim
    let expectedFrames: Int?
    private let reader: AVAssetReader
    private let output: AVAssetReaderTrackOutput
    /// Frames still to drop, and still to give; nil: all there are.
    private var dropping: Int
    private var left: Int?

    /// Frames of the song that come before `from` are not given. `stated`: the song's length to the millisecond,
    /// when it is known.
    init(url: URL, stated: Double? = nil, from: Double = 0) async throws {
        self.url = url
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = try await asset.loadTracks(withMediaType: .audio).first,
              let format = try await track.load(.formatDescriptions).first,
              let stored = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
              stored.mSampleRate >= 8000, stored.mSampleRate <= 96_000 else { throw CocoaError(.fileReadCorruptFile) }
        rate = stored.mSampleRate
        var cut = try await AlbumReader.trim(asset, track, stored: stored, stated: stated)
        // Packet metadata wins. For grossly inflated files check that the supposed tail really is quiet.
        if cut.keep == nil || cut.source == "stated", let stated, stated.isFinite, stated > 0,
           let container = await MediaLength.container(asset), container > stated + 1 {
            let end = QuietTail.scan(url)
            let last = end?.quiet80 ?? end?.quiet60
            if let last, last > stated + 0.1 {
                // A hidden song or a wrong duration. Retain sound through the last audible sample.
                cut.keep = Int((last * stored.mSampleRate).rounded(.up))
                cut.source = "audible"
            } else {
                let stop = min(stated, end.flatMap(QuietTail.silence) ?? stated)
                cut.keep = Int((stop * stored.mSampleRate).rounded())
                cut.source = "inflated"
            }
        }
        trim = cut
        expectedFrames = stated.flatMap { seconds in
            guard seconds.isFinite, seconds > from, seconds < 1e8 else { return nil }
            return Int(((seconds - from) * stored.mSampleRate).rounded())
        }
        reader = try AVAssetReader(asset: asset)
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32,
                                       AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
                                       AVLinearPCMIsBigEndianKey: false, AVSampleRateKey: rate,
                                       AVNumberOfChannelsKey: AlbumReader.channels]
        output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw CocoaError(.fileReadCorruptFile) }
        reader.add(output)
        let asked = max(0, Int((from * rate).rounded()))
        if asked > 0 {
            let start = CMTime(value: CMTimeValue(trim.skip + asked), timescale: CMTimeScale(rate))
            reader.timeRange = CMTimeRange(start: start, duration: .positiveInfinity)
            dropping = 0
            left = trim.keep.map { max(0, $0 - asked) }
        } else {
            dropping = trim.skip
            left = trim.keep
        }
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
    }

    /// The edit list first (the reader obeys it), then iTunSMPB, then the stated length; else nothing is cut: the
    /// additions are not silence, so they cannot be found by listening.
    private static func trim(_ asset: AVURLAsset, _ track: AVAssetTrack, stored: AudioStreamBasicDescription,
                             stated: Double?) async throws -> AlbumTrim {
        let segments = try await track.load(.segments)
        let metadata = try await asset.load(.metadata)
        var smpb: AlbumTrim?
        for item in metadata where (item.key as? String)?.hasSuffix("iTunSMPB") == true {
            if let text = try await item.load(.stringValue), let found = AlbumTrim.smpb(text) { smpb = found }
        }
        // A whole number of seconds is the catalogue's, too coarse to cut by.
        let exact = stated.flatMap { $0 > 0 && $0 != $0.rounded() ? $0 : nil }
        if let first = segments.first, first.timeMapping.source.start.seconds > 0 {
            // The reader takes the priming off itself, also one it only assumes for AAC that names none: then the
            // padding is still on the end.
            if let frames = smpb?.keep { return AlbumTrim(keep: frames, source: "elst") }
            if let exact {
                let wanted = Int((exact * stored.mSampleRate).rounded())
                let edit = first.timeMapping.source
                let given = CMTimeSubtract(edit.end, edit.start).seconds * stored.mSampleRate
                // More than the rounding of a millisecond is padding.
                if given.isFinite, given - Double(wanted) > 45 { return AlbumTrim(keep: wanted, source: "stated") }
            }
            return AlbumTrim(source: "elst")
        }
        if let smpb { return smpb }
        guard let stated = exact else { return AlbumTrim() }
        let perPacket = Int(stored.mFramesPerPacket)
        guard perPacket > 0 else { return AlbumTrim() }
        let packets = try packetCount(asset, track)
        return AlbumTrim.guess(total: packets * perPacket, stated: Int((stated * stored.mSampleRate).rounded()))
            ?? AlbumTrim()
    }

    /// The packets as stored, counted without decoding.
    private static func packetCount(_ asset: AVURLAsset, _ track: AVAssetTrack) throws -> Int {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
        var count = 0
        while let buffer = output.copyNextSampleBuffer() { count += CMSampleBufferGetNumSamples(buffer) }
        return count
    }

    /// The next block, interleaved; nil at the end. Throws when the file cannot be read further.
    func next() throws -> [Float]? {
        while left != 0 {
            guard let buffer = output.copyNextSampleBuffer() else {
                if reader.status == .failed { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
                return nil
            }
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            var samples = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
            let status = samples.withUnsafeMutableBytes { bytes -> OSStatus in
                guard let base = bytes.baseAddress else { return noErr }
                return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes.count, destination: base)
            }
            guard status == noErr else { throw CocoaError(.fileReadCorruptFile) }
            let channels = AlbumReader.channels
            var head = marked(buffer, kCMSampleBufferAttachmentKey_TrimDurationAtStart)
            let tail = marked(buffer, kCMSampleBufferAttachmentKey_TrimDurationAtEnd)
            var frames = max(0, samples.count / channels - head - tail)
            let skipped = min(dropping, frames)
            dropping -= skipped
            head += skipped
            frames -= skipped
            if let wanted = left {
                frames = min(frames, wanted)
                left = wanted - frames
            }
            guard frames > 0 else { continue }
            return Array(samples[head * channels..<(head + frames) * channels])
        }
        return nil
    }

    private func marked(_ buffer: CMSampleBuffer, _ key: CFString) -> Int {
        guard let value = CMGetAttachment(buffer, key: key, attachmentModeOut: nil),
              CFGetTypeID(value) == CFDictionaryGetTypeID() else { return 0 }
        let time = CMTimeMakeFromDictionary((value as! CFDictionary))
        return time.isNumeric ? max(0, Int((time.seconds * rate).rounded())) : 0
    }
}

/// The songs of a run as one stream of buffers: each starts to sound exactly where the one before stops. Used from
/// one queue.
final class AlbumTimeline: @unchecked Sendable {
    /// Where a song of the run begins to sound, and how it met the one before it.
    struct Mark: Equatable {
        var song: Int
        var frame: Int
        var trim: AlbumTrim
        /// The step from the last sample before the joint to the first after it.
        var step: Float
        var silentMs = 0
        var measuringHead = true
        var extraMs: Int?
    }

    let rate: Double
    private var readers: [AlbumReader]
    private var current = 0
    private var last: Float = 0
    private var fresh = true
    private var quietFrames = 0
    private var boundaryQuiet = 0
    /// Frames handed out so far: the next buffer's place on the timeline.
    private(set) var frames = 0
    private(set) var marks: [Mark] = []
    private(set) var ended = false
    /// The equalizer's processor, already prepared for this format; nil: the sound as it is.
    private let process: ((inout [Float]) -> Void)?

    init(first: AlbumReader, process: ((inout [Float]) -> Void)? = nil) {
        rate = first.rate
        readers = [first]
        self.process = process
    }

    /// false: another rate, which one stream cannot take without a pause.
    @discardableResult
    func append(_ reader: AlbumReader) -> Bool {
        guard reader.rate == rate else { return false }
        readers.append(reader)
        // One that arrives after the last was read is still in time when its sound is not due yet.
        ended = false
        return true
    }

    /// Songs begun or waiting.
    var count: Int { readers.count }

    func nextBuffer() throws -> CMSampleBuffer? {
        while current < readers.count {
            guard var samples = try readers[current].next() else {
                current += 1
                fresh = true
                continue
            }
            if fresh {
                fresh = false
                var mark = Mark(song: current, frame: frames, trim: readers[current].trim,
                                step: frames > 0 ? abs(samples[0] - last) : 0)
                if let previous = marks.last, let expected = readers[previous.song].expectedFrames {
                    let extra = max(0, frames - previous.frame - expected)
                    mark.extraMs = Int((Double(extra) * 1000 / rate).rounded())
                }
                marks.append(mark)
                boundaryQuiet = quietFrames
                quietFrames = 0
            }
            // Inspect only the edges of a block. Count both channels before EQ, including all-zero blocks.
            let n = samples.count / AlbumReader.channels
            func quiet(_ i: Int) -> Bool { abs(samples[2 * i]) < 0.0001 && abs(samples[2 * i + 1]) < 0.0001 }
            let k = marks.count - 1
            if marks[k].measuringHead {
                var head = 0
                while head < n && quiet(head) { head += 1 }
                boundaryQuiet += head
                marks[k].silentMs = Int((Double(boundaryQuiet) * 1000 / rate).rounded())
                marks[k].measuringHead = head == n
            }
            var tail = n
            while tail > 0 && quiet(tail - 1) { tail -= 1 }
            quietFrames = tail == 0 ? quietFrames + n : n - tail
            last = samples[samples.count - AlbumReader.channels]
            process?(&samples)
            let count = samples.count / AlbumReader.channels
            let buffer = try AlbumTimeline.buffer(samples, rate: rate, at: time(frames))
            frames += count
            return buffer
        }
        ended = true
        return nil
    }

    func time(_ frame: Int) -> CMTime { CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(rate)) }

    /// Interleaved stereo Float32 as a buffer that starts to sound at `time`.
    static func buffer(_ samples: [Float], rate: Double, at time: CMTime) throws -> CMSampleBuffer {
        let channels = AlbumReader.channels
        var description = AudioStreamBasicDescription.album(rate)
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
        guard let format, let block else { throw CocoaError(.fileReadUnknown) }
        let copied = samples.withUnsafeBytes { bytes -> OSStatus in
            guard let base = bytes.baseAddress else { return noErr }
            return CMBlockBufferReplaceDataBytes(with: base, blockBuffer: block, offsetIntoDestination: 0,
                                                 dataLength: length)
        }
        var made: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
            sampleCount: samples.count / channels, presentationTimeStamp: time, packetDescriptions: nil,
            sampleBufferOut: &made)
        guard copied == noErr, let made else { throw CocoaError(.fileReadUnknown) }
        return made
    }
}

extension AudioStreamBasicDescription {
    /// What a run is handed over as.
    static func album(_ rate: Double) -> AudioStreamBasicDescription {
        let bytes = UInt32(4 * AlbumReader.channels)
        return AudioStreamBasicDescription(
            mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: bytes,
            mFramesPerPacket: 1, mBytesPerFrame: bytes, mChannelsPerFrame: UInt32(AlbumReader.channels),
            mBitsPerChannel: 32, mReserved: 0)
    }
}
