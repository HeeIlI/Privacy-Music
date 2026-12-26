import CoreML
import Foundation

struct LearnedBeatsResult: Sendable, Equatable {
    var beats: [Double]
    var downbeats: [Double]
}

/// A straight line through beat times against their numbers.
enum BeatLine {
    /// Seconds a beat by least squares; 0 with fewer than two beats.
    static func slope(_ beats: [Double]) -> Double {
        let count = Double(beats.count)
        guard count > 1 else { return 0 }
        let middle = (count - 1) / 2
        let mean = beats.reduce(0, +) / count
        var over = 0.0, under = 0.0
        for (i, beat) in beats.enumerated() {
            over += (Double(i) - middle) * (beat - mean)
            under += (Double(i) - middle) * (Double(i) - middle)
        }
        return over / under
    }

    /// The share of intervals within a tenth of the line's.
    static func steady(_ beats: [Double]) -> Double {
        let step = slope(beats)
        guard step > 0 else { return 0 }
        let near = zip(beats, beats.dropFirst()).filter { abs(($1 - $0) / step - 1) < 0.10 }.count
        return Double(near) / Double(beats.count - 1)
    }
}

/// PLAN-ios-mix4: beats and downbeats from Beat This (small), with the same chunking and peak picking as its own
/// inference, then placed between the 20 ms frames by a parabola.
enum LearnedBeats {
    /// Frames a second, frames a piece of the model's fixed input, and frames thrown away at each side of a piece.
    static let fps = 50.0, chunk = 1500, border = 6
    static let inputName = "spect", beatName = "beat", downbeatName = "downbeat"

    /// Whether so many samples are a song short enough for the model.
    static func fits(_ samples: Int) -> Bool {
        Double(samples) <= MixAnalysisQueue.learnedLongest * MelSpectrogram.rate
    }

    /// nil: the model is missing, the work was cancelled, the song is too long, or the sound cannot be read.
    static func analyse(_ url: URL) async -> LearnedBeatsResult? {
        guard let model = MixModels.beats(),
              // One second past the limit at most: enough to see that a song is over it.
              let samples = await MixSound.read(url, from: 0, length: MixAnalysisQueue.learnedLongest + 1,
                                                rate: MelSpectrogram.rate, channels: 1),
              fits(samples.count), !Task.isCancelled else { return nil }
        let began = Date()
        let spect = MelSpectrogram.compute(samples)
        guard spect.frames > 0 else { return nil }
        let result = try? analyse(spect: spect.values, frames: spect.frames, model: model)
        Diag.model(since: began)
        Diag.log("mixBeats", ["ms": "\(Int(Date().timeIntervalSince(began) * 1000))", "frames": "\(spect.frames)",
                              "thermal": "\(ProcessInfo.processInfo.thermalState.rawValue)"])
        return result
    }

    static func analyse(spect: [Float], frames: Int, model: MLModel) throws -> LearnedBeatsResult {
        let logits = try logits(spect: spect, frames: frames, model: model)
        var beats = times(logits.beat)
        var downbeats = times(logits.downbeat)
        // A downbeat is a beat: put each on the nearest one, and keep it once.
        if !beats.isEmpty {
            beats.sort()
            var snapped: [Double] = []
            for down in downbeats {
                let near = beats.min { abs($0 - down) < abs($1 - down) } ?? down
                if snapped.last != near { snapped.append(near) }
            }
            downbeats = snapped
        }
        return LearnedBeatsResult(beats: beats, downbeats: downbeats)
    }

    /// The model's two outputs for every frame of the song.
    static func logits(spect: [Float], frames: Int, model: MLModel) throws -> (beat: [Float], downbeat: [Float]) {
        let mels = MelSpectrogram.mels
        var starts = Array(stride(from: -border, to: frames - border, by: chunk - 2 * border))
        if frames > chunk - 2 * border, !starts.isEmpty { starts[starts.count - 1] = frames - (chunk - border) }
        var beat = [Float](repeating: -1000, count: frames), downbeat = beat
        // Backwards, so that where two pieces overlap the earlier one stays.
        for start in starts.reversed() {
            try Task.checkCancellation()
            var input = [Float](repeating: 0, count: chunk * mels)
            let from = max(0, start), to = min(frames, start + chunk)
            if to > from {
                input.replaceSubrange((from - start) * mels..<(to - start) * mels, with: spect[from * mels..<to * mels])
            }
            let shaped = MLShapedArray<Float>(scalars: input, shape: [1, chunk, mels])
            let features = try MLDictionaryFeatureProvider(dictionary: [inputName: MLFeatureValue(multiArray: MLMultiArray(shaped))])
            let output = try model.prediction(from: features)
            guard let first = output.featureValue(for: beatName)?.multiArrayValue,
                  let second = output.featureValue(for: downbeatName)?.multiArrayValue else {
                throw CocoaError(.featureUnsupported)
            }
            let one = MLShapedArray<Float>(converting: first).scalars
            let two = MLShapedArray<Float>(converting: second).scalars
            for k in border..<(chunk - border) {
                let t = start + k
                guard t >= 0, t < frames, k < one.count, k < two.count else { continue }
                beat[t] = one[k]
                downbeat[t] = two[k]
            }
        }
        return (beat, downbeat)
    }

    /// Frames that are above zero and the highest within three frames to each side.
    static func peaks(_ logits: [Float]) -> [Int] {
        logits.indices.filter { t in
            let value = logits[t]
            guard value > 0 else { return false }
            for n in max(0, t - 3)...min(logits.count - 1, t + 3) where logits[n] > value { return false }
            return true
        }
    }

    /// The peaks in seconds: neighbouring frames of one peak become one, and each is refined between the frames.
    static func times(_ logits: [Float]) -> [Double] {
        var result: [Double] = []
        var group: [Int] = []
        func close() {
            guard !group.isEmpty else { return }
            let refined = group.map { t -> Double in
                guard t > 0, t + 1 < logits.count else { return Double(t) }
                let before = Double(logits[t - 1]), middle = Double(logits[t]), after = Double(logits[t + 1])
                let bend = before - 2 * middle + after
                guard bend < 0 else { return Double(t) }
                return Double(t) + max(-0.5, min(0.5, 0.5 * (before - after) / bend))
            }
            result.append(refined.reduce(0, +) / Double(refined.count) / fps)
            group = []
        }
        for t in peaks(logits) {
            if let last = group.last, t - last > 1 { close() }
            group.append(t)
        }
        close()
        return result
    }
}
