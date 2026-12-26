import AVFoundation

/// Sound read out of a saved song for the editor: its outline, and the transition as it will be heard.
enum MixSound {
    /// Loudness of every 10 ms, 0…1 of the song's own loudest moment.
    static func outline(_ url: URL) async -> [Float] {
        guard !PhonePolicy.hot, !Task.isCancelled else { return [] }
        var result: [Float] = []
        var energy: Float = 0
        var filled = 0
        // Carry an unfinished RMS window across decoder blocks, never the whole PCM.
        let finished = await MixBandsStore.readBlocks(url) { samples in
            for x in samples {
                energy += x * x
                filled += 1
                if filled == 110 {
                    result.append((energy / 110).squareRoot())
                    energy = 0
                    filled = 0
                }
            }
        }
        guard finished else { return [] }
        if filled > 0 { result.append((energy / Float(filled)).squareRoot()) }
        let top = max(result.max() ?? 0, 0.001)
        for i in result.indices { result[i] /= top }
        return result
    }

    /// Interleaved float samples of a part of the file. nil as well once there are more than `most` of them: a
    /// header may say twice the real length, so only the sound itself can tell.
    static func read(_ url: URL, from: Double, length: Double?, rate: Double, channels: Int,
                     most: Int = .max) async -> [Float]? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else { return nil }
        if let length {
            reader.timeRange = CMTimeRange(start: CMTime(seconds: max(0, from), preferredTimescale: 48000),
                                           duration: CMTime(seconds: length, preferredTimescale: 48000))
        }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        // Room for the whole part at once: an array that doubles as it grows holds up to three times the sound.
        var expected = length
        if expected == nil { expected = try? await asset.load(.duration).seconds } // length-ok: only sizes the buffer
        var result: [Float] = []
        if let expected, expected.isFinite, expected > 0 {
            result.reserveCapacity(min(Int((expected * rate * Double(channels)).rounded()), min(most, Int.max - 8192)) + 8192)
        }
        while let buffer = output.copyNextSampleBuffer() {
            if Task.isCancelled { reader.cancelReading(); return nil }
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            // Straight into the result, without a second copy of each block.
            let old = result.count, more = CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size
            guard more > 0 else { continue }
            result.append(contentsOf: repeatElement(0, count: more))
            let status = result.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: more * MemoryLayout<Float>.size,
                                           destination: $0.baseAddress! + old * MemoryLayout<Float>.size)
            }
            if status != kCMBlockBufferNoErr { result.removeLast(more) }
            if result.count > most { reader.cancelReading(); return nil }
        }
        return reader.status == .completed ? result : nil
    }

    static let previewRate = 44100.0

    /// Four bars before the transition, the transition and four bars after it, as a file that can be played.
    /// A changed tempo is plain resampling here.
    static func preview(plan: MixPlan2, a: URL, b: URL) async -> (file: URL, from: Double)? {
        let around = plan.beat * 16
        let from = max(0, plan.aStart - around), to = plan.aEnd + around
        let aLength = (to - from) * max(1, plan.aRate) + 1
        let bFrom = plan.bEntry + max(0, from - plan.bStart) * plan.bRate
        let bLength = max(1, (to - plan.bStart) * plan.bRate + 1)
        // One song at a time: what was read of the first is let go before the second is read.
        guard let left = await processed(a, plan.a, from: from, length: aLength),
              let right = await processed(b, plan.b, from: bFrom, length: bLength) else { return nil }
        let frames = Int((to - from) * previewRate)
        guard frames > 0, let format = AVAudioFormat(standardFormatWithSampleRate: previewRate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let data = buffer.floatChannelData else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        for channel in 0..<2 {
            for i in 0..<frames {
                let clock = from + Double(i) / previewRate
                let itemA = clock < plan.aStart ? clock : plan.aStart + (clock - plan.aStart) * plan.aRate
                var value = sample(left[channel], (itemA - from) * previewRate)
                // Where A is past its end the transition is over: its curve holds it silent.
                if clock >= plan.bStart {
                    let itemB = plan.bEntry + (clock - plan.bStart) * plan.bRate
                    value += sample(right[channel], (itemB - bFrom) * previewRate)
                }
                data[channel][i] = max(-1, min(1, value))
            }
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("mix-preview.caf")
        try? FileManager.default.removeItem(at: file)
        do {
            let output = try AVAudioFile(forWriting: file, settings: format.settings)
            try output.write(from: buffer)
        } catch { return nil }
        return (file, from)
    }

    private static func processed(_ url: URL, _ automation: MixAutomation, from: Double,
                                  length: Double) async -> [[Float]]? {
        guard let samples = await read(url, from: from, length: length, rate: previewRate, channels: 2) else { return nil }
        return through(automation, samples, from: from)
    }

    private static func sample(_ values: [Float], _ at: Double) -> Float {
        let i = Int(at)
        guard i >= 0, i + 1 < values.count else { return 0 }
        let f = Float(at - Double(i))
        return values[i] * (1 - f) + values[i + 1] * f
    }

    /// The same processor the player uses, over the two channels of one song.
    private static func through(_ automation: MixAutomation, _ interleaved: [Float], from: Double) -> [[Float]] {
        let frames = interleaved.count / 2
        var first = [Float](repeating: 0, count: frames), second = first
        for i in 0..<frames {
            first[i] = interleaved[i * 2]
            second[i] = interleaved[i * 2 + 1]
        }
        let processor = MixProcessor()
        processor.prepare(rate: previewRate)
        processor.arm(automation)
        let list = AudioBufferList.allocate(maximumBuffers: 2)
        defer { free(list.unsafeMutablePointer) }
        first.withUnsafeMutableBufferPointer { left in
            second.withUnsafeMutableBufferPointer { right in
                var start = 0
                while start < frames {
                    let count = min(1024, frames - start)
                    let bytes = UInt32(count * MemoryLayout<Float>.size)
                    list[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: bytes,
                                          mData: UnsafeMutableRawPointer(left.baseAddress! + start))
                    list[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: bytes,
                                          mData: UnsafeMutableRawPointer(right.baseAddress! + start))
                    processor.process(list, frames: count, rate: previewRate,
                                      itemTime: from + Double(start) / previewRate)
                    start += count
                }
            }
        }
        return [first, second]
    }
}
