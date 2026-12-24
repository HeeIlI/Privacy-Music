import AVFoundation
import SoundAnalysis

/// What the mixer needs to know about one end of a saved song. Times are seconds of the song.
struct MixZone: Equatable, Sendable {
    /// Where the sound starts and stops being heard inside the zone.
    var firstSound: Double
    var lastSound: Double
    /// Mean level of the audible part, decibels.
    var level: Float
    /// Seconds of the natural fade at the end of the zone; 0 = none.
    var fade: Double
    var abruptStart: Bool
    var abruptEnd: Bool
    /// Seconds per beat and the first beat of the zone; 0 confidence = no steady beat found.
    var period: Double
    var beat: Double
    var confidence: Float
    /// Where someone sings or speaks; nil = it could not be told, so effects stay away.
    var voice: [ClosedRange<Double>]?

    /// The beat closest to `time`, or `time` itself without a steady beat.
    func onBeat(_ time: Double) -> Double {
        guard period > 0, confidence >= 0.5 else { return time }
        return beat + ((time - beat) / period).rounded() * period
    }

    func sings(_ range: ClosedRange<Double>) -> Bool {
        guard let voice else { return true }
        return voice.contains { $0.overlaps(range) }
    }
}

enum MixAnalysis {
    /// Ten milliseconds per value.
    static let step = 0.01

    /// The last `seconds` of the file, or the first. nil when the file cannot be read.
    static func zone(of url: URL, tail: Bool, seconds: Double) -> MixZone? {
        guard url.isFileURL, let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        let rate = format.sampleRate
        guard (8000...192000).contains(rate), (1...2).contains(format.channelCount), !format.isInterleaved,
              file.length > 0 else { return nil }
        let wanted = min(file.length, Int64(rate * seconds))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192) else { return nil }
        let start = tail ? file.length - wanted : 0
        file.framePosition = start
        let frame = Int(rate * step)
        var energy: [Float] = [], bass: [Float] = []
        var sum: Float = 0, lowSum: Float = 0, low: Float = 0, filled = 0
        let smoothing = Float(1 - exp(-2 * Double.pi * 150 / rate))
        let voice = VoiceFinder(format: format)
        var read: Int64 = 0
        while read < wanted {
            guard !Task.isCancelled else { return nil }
            buffer.frameLength = 0
            do { try file.read(into: buffer, frameCount: AVAudioFrameCount(min(8192, wanted - read))) }
            catch { return nil }
            let count = Int(buffer.frameLength)
            guard count > 0, let data = buffer.floatChannelData else { break }
            voice?.add(buffer, at: read)
            let right = Int(format.channelCount) - 1
            for i in 0..<count {
                let sample = (data[0][i] + data[right][i]) / 2
                low += smoothing * (sample - low)
                sum += sample * sample
                lowSum += low * low
                filled += 1
                if filled == frame {
                    energy.append((sum / Float(frame)).squareRoot())
                    bass.append((lowSum / Float(frame)).squareRoot())
                    sum = 0; lowSum = 0; filled = 0
                }
            }
            read += Int64(count)
        }
        var result = measure(energy: energy, bass: bass, offset: Double(start) / rate)
        result?.voice = voice?.finish(offset: Double(start) / rate)
        return result
    }

    /// Everything but the voice, from the 10 ms loudness values of a zone. Pure, so that it can be tested.
    static func measure(energy: [Float], bass: [Float], offset: Double) -> MixZone? {
        guard energy.count >= 500, bass.count == energy.count else { return nil }
        let heard: Float = 0.003
        guard let first = energy.firstIndex(where: { $0 > heard }),
              let last = energy.lastIndex(where: { $0 > heard }), last > first else { return nil }
        let audible = energy[first...last]
        let mean = (audible.reduce(0) { $0 + $1 * $1 } / Float(audible.count)).squareRoot()
        let level = 20 * log10(max(mean, 1e-6))

        // A fade: half-second averages that only go down towards the end, by 12 dB or more.
        var blocks: [Float] = []
        var i = first
        while i + 50 <= last + 1 {
            let part = energy[i..<(i + 50)]
            blocks.append(20 * log10(max(part.reduce(0, +) / 50, 1e-6)))
            i += 50
        }
        var fade = 0.0
        if var index = blocks.indices.last {
            while index > 0 && blocks[index - 1] >= blocks[index] - 1.5 && blocks[index - 1] - blocks[index] < 12 {
                index -= 1
            }
            if blocks[index] - blocks[blocks.count - 1] >= 12 { fade = Double(blocks.count - index) * 0.5 }
        }
        func loud(_ range: Range<Int>) -> Bool {
            let part = energy[range]
            return 20 * log10(max(part.reduce(0, +) / Float(part.count), 1e-6)) > level - 6
        }
        let abruptEnd = fade == 0 && loud(max(first, last - 29)..<(last + 1))
        let abruptStart = loud(first..<min(last + 1, first + 30))
        let tempo = beats(energy: energy, bass: bass)
        return MixZone(firstSound: offset + Double(first) * step, lastSound: offset + Double(last + 1) * step,
                       level: level, fade: fade, abruptStart: abruptStart, abruptEnd: abruptEnd,
                       period: tempo.period, beat: offset + tempo.phase, confidence: tempo.confidence, voice: nil)
    }

    /// The period and phase (seconds) of a comb that best fits the onsets, 70…180 beats a minute.
    static func beats(energy: [Float], bass: [Float]) -> (period: Double, phase: Double, confidence: Float) {
        let none = (period: 0.0, phase: 0.0, confidence: Float(0))
        guard energy.count >= 500 else { return none }
        var onset = [Float](repeating: 0, count: energy.count)
        for i in 1..<energy.count {
            onset[i] = max(0, log(1 + 100 * energy[i]) - log(1 + 100 * energy[i - 1]))
                + max(0, log(1 + 100 * bass[i]) - log(1 + 100 * bass[i - 1]))
        }
        let total = onset.reduce(0, +)
        guard total > 0.5 else { return none }
        var best = 0, bestScore: Float = 0
        for lag in 33...86 {
            var dot: Float = 0
            for i in lag..<onset.count { dot += onset[i] * onset[i - lag] }
            // Leaning towards 120 beats a minute, so that half and double speed lose.
            let octaves = Float(log2(Double(lag) / 50))
            let score = dot / Float(onset.count - lag) * exp(-0.5 * octaves * octaves)
            if score > bestScore { bestScore = score; best = lag }
        }
        guard best > 0 else { return none }
        var period = Double(best), phase = 0.0, comb: Float = -1
        var candidate = Double(best) - 1
        while candidate <= Double(best) + 1 {
            var start = 0.0
            while start < candidate {
                var sum: Float = 0, count = 0
                var position = start
                while Int(position.rounded()) < onset.count {
                    let i = Int(position.rounded())
                    var peak = onset[i]
                    if i > 0 { peak = max(peak, onset[i - 1] * 0.7) }
                    if i + 1 < onset.count { peak = max(peak, onset[i + 1] * 0.7) }
                    sum += peak
                    count += 1
                    position += candidate
                }
                let value = count > 0 ? sum / Float(count) : 0
                if value > comb { comb = value; period = candidate; phase = start }
                start += 1
            }
            candidate += 0.02
        }
        // How far the beats stand out of an ordinary moment.
        let ordinary = total / Float(onset.count)
        let contrast = (comb - ordinary) / (comb + ordinary)
        return (period * step, phase * step, max(0, min(1, contrast)))
    }
}

/// Apple's built-in sound classifier, on the phone: where someone sings or speaks.
private final class VoiceFinder: NSObject, SNResultsObserving {
    private let analyzer: SNAudioStreamAnalyzer
    private var found: [ClosedRange<Double>] = []
    private var failed = false
    private var windows = 0
    private static let voices = ["singing", "speech", "choir_singing", "rapping"]

    init?(format: AVAudioFormat) {
        guard let request = try? SNClassifySoundRequest(classifierIdentifier: .version1) else { return nil }
        request.windowDuration = CMTime(seconds: 1, preferredTimescale: 48000)
        request.overlapFactor = 0.5
        analyzer = SNAudioStreamAnalyzer(format: format)
        super.init()
        do { try analyzer.add(request, withObserver: self) } catch { return nil }
    }

    func add(_ buffer: AVAudioPCMBuffer, at position: Int64) {
        analyzer.analyze(buffer, atAudioFramePosition: position)
    }

    /// nil when the classifier gave no answer at all.
    func finish(offset: Double) -> [ClosedRange<Double>]? {
        analyzer.completeAnalysis()
        guard !failed, windows > 0 else { return nil }
        return found.map { ($0.lowerBound + offset)...($0.upperBound + offset) }
    }

    func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let result = result as? SNClassificationResult else { return }
        windows += 1
        let range = result.timeRange
        guard range.start.isNumeric, range.duration.isNumeric, // length-ok: a classifier window, not a song
              Self.voices.contains(where: { (result.classification(forIdentifier: $0)?.confidence ?? 0) > 0.35 })
        else { return }
        found.append(range.start.seconds...(range.start.seconds + max(0, range.duration.seconds))) // length-ok: a classifier window
    }

    func request(_ request: SNRequest, didFailWithError error: Error) { failed = true }
}
