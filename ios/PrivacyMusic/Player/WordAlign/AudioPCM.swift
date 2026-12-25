import AVFoundation
import Foundation

/// A saved song as the model hears it: mono, 16 kHz.
enum AudioPCM {
    static let rate = 16_000.0

    /// The models hear a whole file at once: past this length (an hour-long set) iOS would end the app for its
    /// memory, so such a file is left alone.
    static let longest = 900.0

    static func tooLong(_ seconds: Double) -> Bool { seconds.isFinite && seconds > longest }

    /// What the file's header says; nil when it cannot be read.
    static func headerSeconds(_ url: URL) async -> Double? {
        guard let time = try? await AVURLAsset(url: url).load(.duration), time.seconds.isFinite else { return nil } // length-ok: only keeps very long files from the models, never shown or saved
        return time.seconds
    }

    /// nil when the file has no readable sound, is too long, or the work was cancelled.
    static func read16k(_ url: URL) async -> [Float]? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else { return nil }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        let seconds = await headerSeconds(url) ?? 0
        guard !tooLong(seconds) else { return nil }
        var all: [Float] = []
        // One allocation: a growing array holds its old and new copy at once.
        all.reserveCapacity(Int(max(0, seconds) * rate) + Int(rate))
        while let buffer = output.copyNextSampleBuffer() {
            if Task.isCancelled { reader.cancelReading(); return nil }
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            guard length >= MemoryLayout<Float>.size else { continue }
            var samples = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
            let status = samples.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
            }
            if status == kCMBlockBufferNoErr { all += samples }
        }
        return reader.status == .completed && !all.isEmpty ? all : nil
    }
}
