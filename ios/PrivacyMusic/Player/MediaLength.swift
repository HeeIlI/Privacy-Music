import AVFoundation

/// The only place that asks AVFoundation how long media is. For YouTube audio the answer is twice the song
/// (FIX-lengths 2.1), so it may only limit a YouTube song, never define it.
enum MediaLength {
    static func container(_ item: AVPlayerItem) -> Double? {
        let seconds = item.duration.seconds
        return seconds.isFinite && seconds > 0 ? seconds : nil
    }

    static func container(_ asset: AVAsset) async -> Double? {
        guard let time = try? await asset.load(.duration), time.seconds.isFinite, time.seconds > 0 else { return nil }
        return time.seconds
    }

    /// Counted audio frames of a saved file (FIX step 0 checks it against YouTube's number).
    static func decodedSeconds(_ url: URL) -> Double? {
        guard url.isFileURL, let file = try? AVAudioFile(forReading: url) else { return nil }
        let rate = file.processingFormat.sampleRate
        guard rate > 0, file.length > 0 else { return nil }
        return Double(file.length) / rate
    }
}
