import AVFoundation
import SoundAnalysis

/// One window of the classifier: how sure it is that someone sings or speaks there.
struct VoiceWindow: Equatable, Sendable {
    var start: Double
    var end: Double
    var confidence: Float
}

/// Apple's built-in sound classifier, on the phone.
final class VocalFinder: NSObject, SNResultsObserving {
    private static let voices = ["singing", "speech", "choir_singing", "rapping"]
    private let analyzer: SNAudioStreamAnalyzer
    private let format: AVAudioFormat
    private var found: [VoiceWindow] = []
    private var failed = false

    /// Added to every reported time: where in the song this finder's first sample is.
    private let offset: Double

    init?(rate: Double = AudioFeatures.rate, offset: Double = 0) {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate,
                                         channels: 1, interleaved: false),
              let request = try? SNClassifySoundRequest(classifierIdentifier: .version1) else { return nil }
        request.windowDuration = CMTime(seconds: 1.5, preferredTimescale: 48000)
        request.overlapFactor = 0.5
        self.format = format
        self.offset = offset
        analyzer = SNAudioStreamAnalyzer(format: format)
        super.init()
        do { try analyzer.add(request, withObserver: self) } catch { return nil }
    }

    func add(_ samples: [Float], at position: AVAudioFramePosition) {
        guard !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let data = buffer.floatChannelData else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { data[0].update(from: $0.baseAddress!, count: samples.count) }
        analyzer.analyze(buffer, atAudioFramePosition: position)
    }

    /// nil when the classifier gave no answer at all: then the voice is unknown, not absent.
    func finish() -> [VoiceWindow]? {
        analyzer.completeAnalysis()
        return failed || found.isEmpty ? nil : found
    }

    func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let result = result as? SNClassificationResult else { return }
        let range = result.timeRange
        guard range.start.isNumeric, range.duration.isNumeric else { return } // length-ok: a classifier window
        let sure = Self.voices.compactMap { result.classification(forIdentifier: $0)?.confidence }.max() ?? 0
        found.append(VoiceWindow(start: offset + range.start.seconds,
                                 end: offset + range.start.seconds + range.duration.seconds, // length-ok: a classifier window
                                 confidence: Float(sure)))
    }

    func request(_ request: SNRequest, didFailWithError error: Error) { failed = true }
}

/// The voice is only looked for where a transition can be: the first and the last 75 seconds (16 bars of the
/// slowest song are 64). The classifier is the dearest part of the analysis, so the middle is left unheard; its
/// bars read as "no voice", which the planner never asks about.
struct VocalEnds {
    static let reach = 75.0
    private let head: VocalFinder?
    private let tail: VocalFinder?
    private let headEnd: Int
    private let tailStart: Int
    private var heard = 0

    /// `seconds` is the length of the song; unknown or short = all of it is heard.
    init(seconds: Double, rate: Double = AudioFeatures.rate) {
        let split = seconds.isFinite && seconds > 2 * Self.reach
        headEnd = split ? Int(Self.reach * rate) : Int.max
        tailStart = split ? Int((seconds - Self.reach) * rate) : Int.max
        head = VocalFinder(rate: rate)
        tail = split ? VocalFinder(rate: rate, offset: seconds - Self.reach) : nil
    }

    mutating func add(_ samples: [Float]) {
        let from = heard
        heard += samples.count
        if from < headEnd {
            head?.add(Array(samples.prefix(headEnd - from)), at: AVAudioFramePosition(from))
        }
        if heard > tailStart {
            let skip = max(0, tailStart - from)
            tail?.add(Array(samples.dropFirst(skip)), at: AVAudioFramePosition(from + skip - tailStart))
        }
    }

    /// nil when the classifier gave no answer at all.
    func finish() -> [VoiceWindow]? {
        let found = (head?.finish() ?? []) + (tail?.finish() ?? [])
        return found.isEmpty ? nil : found
    }
}
