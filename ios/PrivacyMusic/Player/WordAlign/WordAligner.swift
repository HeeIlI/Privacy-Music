import CoreML
import Foundation
import WhisperKit

/// Finds when each word of an already known line is sung, with Whisper tiny on the phone. Nothing leaves the device:
/// model and tokenizer come from the app bundle and downloads are off.
actor WordAligner {
    static let shared = WordAligner()
    private var kit: WhisperKit?
    private var idle: Task<Void, Never>?
    private var busy = 0
    /// How long the last loading of the model took, for diagnostics; 0 when it was already in memory.
    private(set) var loadMilliseconds = 0

    /// Words for each line (nil: the line stays as it was), or nil for the whole song: no model, unreadable or
    /// half-saved file, cancelled, or the phone got warm. Then nothing is to be kept.
    func align(lines: [PhoneLyrics.Line], file: URL, expectedLength: Double?) async -> [[PhoneLyrics.Word]?]? {
        busy += 1
        idle?.cancel()
        defer {
            busy -= 1
            if busy == 0 { unloadLater() }
        }
        loadMilliseconds = 0
        guard let kit = await loaded(), let tokenizer = kit.tokenizer,
              let samples = await AudioPCM.read16k(file) else { return nil }
        let length = Double(samples.count) / AudioPCM.rate
        // Some containers claim twice their length; a file still being written is shorter.
        if let expectedLength, expectedLength > 0, abs(length - expectedLength) > 3 { return nil }
        let language = WordAlignMath.whisperLanguage(lines.map(\.text))
        var result: [[PhoneLyrics.Word]?] = []
        for (index, line) in lines.enumerated() {
            guard !Task.isCancelled, ProcessInfo.processInfo.thermalState == .nominal else { return nil }
            result.append(nil)
            guard let start = line.start, line.words == nil,
                  !line.text.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let next = (index + 1 < lines.count ? lines[index + 1].start : nil) ?? start + 10
            guard let window = WordAlignMath.window(start: start, next: next, songEnd: length) else { continue }
            let from = max(0, Int(window.lowerBound * AudioPCM.rate))
            let to = min(samples.count, Int(window.upperBound * AudioPCM.rate))
            guard to > from else { continue }

            let split = WordAlignMath.split(line.text)
            let begin = tokenizer.specialTokens.specialTokenBegin
            let tokens = split.map { word in
                tokenizer.encode(text: " " + word.trimmingCharacters(in: .whitespaces)).filter { $0 < begin }
            }
            let padding = tokenizer.encode(text: WordAlignMath.gapPadding).filter { $0 < begin }
            let fed = WordAlignMath.fed(split, tokens: tokens, padding: padding)
            let prefix = fed.tokens
            // The decoder keeps at most 112 tokens of a prefix.
            guard !prefix.isEmpty, prefix.count <= 100 else { continue }
            let probe = ProbeFilter(WordTokenProbe(prefix: prefix, noTimestamps: tokenizer.specialTokens.noTimestampsToken,
                                                   vocabulary: tokenizer.specialTokens.endToken))
            kit.textDecoder.logitsFilters = [probe]
            let options = DecodingOptions(task: .transcribe, language: language, temperature: 0,
                                          temperatureFallbackCount: 0, sampleLength: 4, usePrefillPrompt: true,
                                          detectLanguage: false, skipSpecialTokens: true, withoutTimestamps: true,
                                          wordTimestamps: true, prefixTokens: prefix, compressionRatioThreshold: nil,
                                          logProbThreshold: nil, noSpeechThreshold: nil)
            let part = Array(samples[from..<to])
            print("WADBG file samples=\(samples.count) rms=\(sqrt(part.reduce(Float(0)) { $0 + $1 * $1 } / Float(part.count))) peak=\(part.map { abs($0) }.max() ?? 0)")
            kit.textDecoder.logitsFilters = []
            do {
                let plain = try await kit.transcribe(audioArray: part, decodeOptions: DecodingOptions(language: "en", temperatureFallbackCount: 0))
                print("WADBG plain results=\(plain.count) text=\(plain.map(\.text)) segments=\(plain.flatMap(\.segments).map(\.tokens))")
            } catch { print("WADBG plain threw \(error)") }
            kit.textDecoder.logitsFilters = [probe]
            print("WADBG window=\(window) samples=\(samples.count) language=\(language ?? "nil") prefix=\(prefix) tokens=\(tokens)")
            do {
                let raw = try await kit.transcribe(audioArray: Array(samples[from..<to]), decodeOptions: options)
                for segment in raw.flatMap({ $0.segments }) {
                    print("WADBG segment tokens=\(segment.tokens) text=\(segment.text)")
                    for w in segment.words ?? [] { print("WADBG word '\(w.word)' \(w.start)-\(w.end) p=\(w.probability)") }
                }
            } catch { print("WADBG transcribe threw \(error)") }
            print("WADBG done first")
            print("WADBG probe \(probe.probe)")
            kit.textDecoder.logitsFilters = [ProbeFilter(WordTokenProbe(prefix: prefix, noTimestamps: tokenizer.specialTokens.noTimestampsToken,
                                                                       vocabulary: tokenizer.specialTokens.endToken))]
            let probe2 = kit.textDecoder.logitsFilters?.first as? ProbeFilter
            defer { print("WADBG second probe \(String(describing: probe2?.probe))") }
            guard let answers = try? await kit.transcribe(audioArray: Array(samples[from..<to]), decodeOptions: options),
                  let probabilities = probe2?.probe.probabilities,
                  let byWord = WordAlignMath.wordProbabilities(zip(probabilities, fed.spoken).filter { $0.1 }.map { $0.0 },
                                                              counts: tokens.map(\.count))
            else { continue }
            let heard = answers.flatMap { $0.segments.flatMap { $0.words ?? [] } }.map {
                WordAlignMath.Timed(word: $0.word, start: Double($0.start) + window.lowerBound,
                                    probability: Double($0.probability))
            }
            print("WADBG byWord=\(byWord) heard=\(heard)")
            guard let matched = WordAlignMath.match(split, whisper: WordAlignMath.trim(heard, to: split)),
                  matched.count == byWord.count else { continue }
            let timed = zip(matched, byWord).map {
                WordAlignMath.Timed(word: $0.0.word, start: $0.0.start, probability: $0.1)
            }
            print("WADBG timed=\(timed) next=\(next)")
            guard WordAlignMath.accept(timed, lineStart: start, nextStart: next) else { continue }
            result[index] = timed.map { PhoneLyrics.Word(text: $0.word, start: $0.start) }
        }
        return Task.isCancelled ? nil : result
    }

    private func loaded() async -> WhisperKit? {
        if let kit { return kit }
        // Checked first: without a readable local tokenizer the library would go to the network for one.
        guard let folder = Bundle.main.url(forResource: "WordModel", withExtension: nil),
              ["tokenizer.json", "AudioEncoder.mlmodelc", "TextDecoder.mlmodelc", "MelSpectrogram.mlmodelc"]
                .allSatisfy({ FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) })
        else { return nil }
        let began = Date()
        let config = WhisperKitConfig(model: "tiny", modelFolder: folder.path, tokenizerFolder: folder,
                                      computeOptions: ModelComputeOptions(audioEncoderCompute: .cpuAndNeuralEngine,
                                                                          textDecoderCompute: .cpuAndNeuralEngine),
                                      verbose: false, logLevel: .none, prewarm: false, load: true, download: false)
        guard let loaded = try? await WhisperKit(config) else { return nil }
        loadMilliseconds = Int(Date().timeIntervalSince(began) * 1000)
        kit = loaded
        return loaded
    }

    /// The model leaves memory a minute after the last song.
    private func unloadLater() {
        idle = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { return }
            await self?.unload()
        }
    }

    private func unload() {
        if busy == 0 { kit = nil }
    }
}

/// Watches the decoder's logits and changes nothing. The decoder calls it from one task, step after step.
private final class ProbeFilter: LogitsFiltering, @unchecked Sendable {
    private(set) var probe: WordTokenProbe
    private var said = false

    init(_ probe: WordTokenProbe) { self.probe = probe }

    func filterLogits(_ logits: MLMultiArray, withTokens tokens: [Int]) -> MLMultiArray {
        if !said {
            said = true
            let all = MLShapedArray<Float>(converting: logits).scalars
            let finite = all.filter { $0.isFinite }
            print("WADBG logits type=\(logits.dataType.rawValue) shape=\(logits.shape) strides=\(logits.strides) count=\(all.count) finite=\(finite.count) nan=\(all.filter { $0.isNaN }.count) min=\(finite.min() ?? 0) max=\(finite.max() ?? 0) head=\(all.prefix(6))")
        }
        probe.observe(tokens: tokens) { MLShapedArray<Float>(converting: logits).scalars }
        return logits
    }
}
