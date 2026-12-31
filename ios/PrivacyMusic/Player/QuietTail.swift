import AVFoundation

/// Only local media can be sampled without fetching extra audio. Keep natural fades,
/// albums and silent interludes intact. Do not infer a cut from duration in the catalogue.
enum QuietTail {
    /// Where the sound of a file stops, at about -80 dB and at about -60 dB, found in one backwards read.
    struct SoundEnd: Equatable {
        let fileSeconds: Double
        /// The last sample above 1e-4; nil when there is none in what was read, or a broken sample came first.
        let quiet80: Double?
        /// The last sample above 1e-3.
        let quiet60: Double?
    }

    /// Reads from the end, two seconds at a time, until the louder level is found, so a hidden track after a long
    /// silence stays. `within`: only that many seconds of the end. nil: unreadable or cancelled.
    static func scan(_ url: URL, within: Double? = nil) -> SoundEnd? {
        guard url.isFileURL, let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        let rate = format.sampleRate
        guard (8000...192000).contains(rate), (1...2).contains(format.channelCount), !format.isInterleaved else { return nil }
        let block = Int64(rate * 2)
        guard let samples = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(block)),
              let part = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(block)) else { return nil }
        let seconds = Double(file.length) / rate
        let floor = within.map { max(0, file.length - Int64(rate * $0)) } ?? 0
        var quiet80: Double?
        var end = file.length
        while end > floor {
            guard !Task.isCancelled else { return nil }
            let start = max(floor, end - block)
            file.framePosition = start
            guard fill(samples, frames: AVAudioFrameCount(end - start), from: file, through: part),
                  let data = samples.floatChannelData else { break }
            for i in (0..<Int(samples.frameLength)).reversed() {
                if i % 4096 == 0 && Task.isCancelled { return nil }
                for channel in 0..<Int(format.channelCount) {
                    let sample = data[channel][i]
                    let time = Double(start + Int64(i + 1)) / rate
                    // A broken sample counts as sound for the length and gives no quiet tail.
                    guard sample.isFinite else { return SoundEnd(fileSeconds: seconds, quiet80: quiet80, quiet60: time) }
                    if quiet80 == nil, abs(sample) > 0.0001 { quiet80 = time }
                    if abs(sample) > 0.001 { return SoundEnd(fileSeconds: seconds, quiet80: quiet80, quiet60: time) }
                }
            }
            end = start
        }
        return SoundEnd(fileSeconds: seconds, quiet80: quiet80, quiet60: nil)
    }

    /// One read may give fewer frames than asked for, and what it leaves out would count as silence: read on until
    /// the whole block is in. false: nothing could be read.
    private static func fill(_ block: AVAudioPCMBuffer, frames: AVAudioFrameCount, from file: AVAudioFile,
                             through part: AVAudioPCMBuffer) -> Bool {
        guard let out = block.floatChannelData, let read = part.floatChannelData else { return false }
        var got: AVAudioFrameCount = 0
        while got < frames {
            part.frameLength = 0
            guard (try? file.read(into: part, frameCount: frames - got)) != nil, part.frameLength > 0 else { break }
            for channel in 0..<Int(block.format.channelCount) {
                (out[channel] + Int(got)).update(from: read[channel], count: Int(part.frameLength))
            }
            got += part.frameLength
        }
        block.frameLength = got
        return got > 0
    }

    /// A quiet tail within the last twelve seconds: the next song may start there.
    static func tail(_ found: SoundEnd, duration: Double) -> Double? {
        guard duration.isFinite, duration > 5, abs(found.fileSeconds - duration) < 0.2,
              let last = found.quiet80, last > found.fileSeconds - 12 else { return nil }
        return cut(duration: duration, lastSound: last)
    }

    /// F29: silence that lasts to the very end of the file is not part of the song, however long it is.
    static func silence(_ found: SoundEnd) -> Double? {
        guard found.fileSeconds > 10, let last = found.quiet60 else { return nil }
        return silentCut(duration: found.fileSeconds, lastSound: last)
    }

    static func end(of url: URL, duration: Double) -> Double? {
        scan(url, within: 12).flatMap { tail($0, duration: duration) }
    }

    static func silentFrom(url: URL) -> Double? { scan(url).flatMap(silence) }

    /// Long silence only: eight seconds, or a fifth of the song. A fade-out or an album's gap is shorter.
    static func silentCut(duration: Double, lastSound: Double) -> Double? {
        let silent = duration - lastSound
        guard lastSound >= 2, silent >= 8 || (silent >= 4.5 && silent >= duration * 0.2) else { return nil }
        return lastSound + 0.4
    }

    static func cut(duration: Double, lastSound: Double) -> Double? {
        guard lastSound >= 2, duration - lastSound >= 1.5 else { return nil }
        return lastSound + 0.4
    }
}

extension QuietTail {
    /// Where a file's sound starts, in 10 ms steps from its head, at about -50 dB; never later than `within`.
    /// nil: unreadable.
    static func firstSound(_ url: URL, within: Double = 4, threshold: Double = 0.003) -> Double? {
        guard let head = envelope(url, tail: false) else { return nil }
        let first = head.firstIndex { $0 >= threshold } ?? head.count
        return min(within, Double(first) / 100)
    }

    static func envelope(_ url: URL, tail: Bool) -> [Double]? {
        guard url.isFileURL, let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        guard (8000...96000).contains(format.sampleRate), !format.isInterleaved,
              (1...2).contains(format.channelCount) else { return nil }
        let step = Int(format.sampleRate / 100)
        let frames = step * 800
        guard file.length > Int64(frames * 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let part = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return nil }
        if tail { file.framePosition = file.length - Int64(frames) }
        // One read can come back short.
        guard fill(buffer, frames: AVAudioFrameCount(frames), from: file, through: part),
              Int(buffer.frameLength) == frames, let data = buffer.floatChannelData else { return nil }
        var values = [Double]()
        for i in 0..<800 {
            guard !Task.isCancelled else { return nil }
            var sum = 0.0
            for j in (i * step)..<((i + 1) * step) {
                let sample = max(abs(data[0][j]), abs(data[Int(format.channelCount)-1][j]))
                sum += Double(sample * sample)
            }
            values.append(sqrt(sum / Double(step)))
        }
        return values
    }
}
