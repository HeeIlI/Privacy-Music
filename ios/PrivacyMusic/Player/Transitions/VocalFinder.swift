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
        // Windows side by side: overlapping ones cost twice and bars are longer than a window anyway.
        request.overlapFactor = 0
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

/// The voice is only looked for where a transition can be: the first and the last 45 seconds (16 bars at 90 are
/// 43; a longer overlap is not planned there). The classifier is the dearest part of the analysis, so the middle is
/// left unheard; its bars read as "no voice", which the planner never asks about.
struct VocalEnds {
    static let reach = 45.0
    private let head: VocalFinder?
    private let rate: Double
    private let span: Int
    private var heard = 0
    /// What came after the head: the last `span` samples of it are the song's end. The length of the song is not
    /// asked for (the file may claim another), so it is only known when the last sample has passed.
    private var last: [Float] = []

    init(rate: Double = AudioFeatures.rate) {
        self.rate = rate
        span = Int(Self.reach * rate)
        head = VocalFinder(rate: rate)
    }

    mutating func add(_ samples: [Float]) {
        let from = heard
        heard += samples.count
        if from < span {
            head?.add(Array(samples.prefix(span - from)), at: AVAudioFramePosition(from))
        }
        if heard > span {
            last.append(contentsOf: samples.dropFirst(max(0, span - from)))
            if last.count >= 2 * span { last.removeFirst(last.count - span) }
        }
    }

    /// nil when the classifier gave no answer at all.
    mutating func finish() -> [VoiceWindow]? {
        var found: [VoiceWindow] = []
        if heard <= 2 * span {
            // A short song: the head hears all of it.
            Self.feed(last, to: head, from: span)
            found = head?.finish() ?? []
        } else {
            let tail = VocalFinder(rate: rate, offset: Double(heard - span) / rate)
            Self.feed(Array(last.suffix(span)), to: tail, from: 0)
            found = (head?.finish() ?? []) + (tail?.finish() ?? [])
        }
        last = []
        return found.isEmpty ? nil : found
    }

    private static func feed(_ samples: [Float], to finder: VocalFinder?, from position: Int) {
        for start in stride(from: 0, to: samples.count, by: 8192) {
            finder?.add(Array(samples[start..<min(samples.count, start + 8192)]),
                        at: AVAudioFramePosition(position + start))
        }
    }
}
