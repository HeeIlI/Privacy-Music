import AVFoundation
import CryptoKit

/// Loudness of the low, middle and high band of a saved song every 10 ms, each 0…255 of its own loudest moment:
/// what the editor's waves are drawn from (PLAN-ios-073-manualmix step 4).
struct MixBands: Codable, Sendable, Equatable {
    var low: [UInt8] = []
    var mid: [UInt8] = []
    var high: [UInt8] = []
    var count: Int { low.count }
}

/// Counted once per file, off the main thread, and kept on disk. Only the editor asks for them.
enum MixBandsStore {
    static let rate = 11025.0
    private static let step = 110

    private final class Box {
        let bands: MixBands
        init(_ bands: MixBands) { self.bands = bands }
    }

    private static let memory: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.countLimit = 4
        return cache
    }()

    /// nil: the file cannot be read, the wait was given up, or the phone is too hot to count.
    static func bands(_ url: URL) async -> MixBands? {
        let key = name(url)
        if let box = memory.object(forKey: key as NSString) { return box.bands }
        let work = Task.detached(priority: .utility) { () -> MixBands? in
            let file = cacheFile(key)
            if let data = try? Data(contentsOf: file),
               let saved = try? PropertyListDecoder().decode(MixBands.self, from: data) { return saved }
            guard !Task.isCancelled, !PhonePolicy.hot, let made = await count(url) else { return nil }
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try? encoder.encode(made).write(to: file, options: .atomic)
            return made
        }
        let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        if let result { memory.setObject(Box(result), forKey: key as NSString) }
        return result
    }

    /// Where the bands of this very file are kept: a changed file gets another name.
    static func cacheFile(for url: URL) -> URL { cacheFile(name(url)) }

    private static func cacheFile(_ key: String) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("mixbands", isDirectory: true).appendingPathComponent(key + ".bin")
    }

    private static func name(_ url: URL) -> String {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        let changed = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let digest = SHA256.hash(data: Data("\(url.path)|\(size)|\(changed)".utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Read buffer by buffer: the whole song is never held in memory.
    static func readBlocks(_ url: URL, consume: (ArraySlice<Float>) -> Void) async -> Bool {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else { return false }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        guard reader.canAdd(output) else { return false }
        reader.add(output)
        guard reader.startReading() else { return false }
        var part: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            if Task.isCancelled || PhonePolicy.hot { reader.cancelReading(); return false }
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let frames = CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size
            guard frames > 0 else { continue }
            if part.count < frames { part = [Float](repeating: 0, count: frames) }
            let status = part.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: frames * MemoryLayout<Float>.size,
                                           destination: $0.baseAddress!)
            }
            guard status == kCMBlockBufferNoErr else { continue }
            consume(part.prefix(frames))
        }
        return reader.status == .completed
    }

    private static func count(_ url: URL) async -> MixBands? {
        let aLow = Float(1 - exp(-2 * Double.pi * 250 / rate))
        let aHigh = Float(1 - exp(-2 * Double.pi * 2500 / rate))
        var first: Float = 0, second: Float = 0
        var energy: (low: Float, mid: Float, high: Float) = (0, 0, 0)
        var filled = 0
        var low: [Float] = [], mid: [Float] = [], high: [Float] = []
        func close() {
            low.append((energy.low / Float(filled)).squareRoot())
            mid.append((energy.mid / Float(filled)).squareRoot())
            high.append((energy.high / Float(filled)).squareRoot())
            energy = (0, 0, 0)
            filled = 0
        }
        let finished = await readBlocks(url) { samples in
            for x in samples {
                first += aLow * (x - first)
                second += aHigh * (x - second)
                let l = first, m = second - first, h = x - second
                energy.low += l * l
                energy.mid += m * m
                energy.high += h * h
                filled += 1
                if filled == step { close() }
            }
        }
        if filled > 0 { close() }
        guard finished, !low.isEmpty else { return nil }
        return MixBands(low: levels(low), mid: levels(mid), high: levels(high))
    }

    private static func levels(_ values: [Float]) -> [UInt8] {
        let top = max(values.max() ?? 0, 0.001)
        return values.map { UInt8(max(0, min(255, ($0 / top * 255).rounded()))) }
    }
}
