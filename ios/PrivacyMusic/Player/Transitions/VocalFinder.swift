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

    init?(rate: Double = AudioFeatures.rate) {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate,
                                         channels: 1, interleaved: false),
              let request = try? SNClassifySoundRequest(classifierIdentifier: .version1) else { return nil }
        request.windowDuration = CMTime(seconds: 1.5, preferredTimescale: 48000)
        request.overlapFactor = 0.5
        self.format = format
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
        found.append(VoiceWindow(start: range.start.seconds,
                                 end: range.start.seconds + range.duration.seconds, // length-ok: a classifier window
                                 confidence: Float(sure)))
    }

    func request(_ request: SNRequest, didFailWithError error: Error) { failed = true }
}
