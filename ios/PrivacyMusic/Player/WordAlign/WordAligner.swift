// Word timing ported from desktop/src/align.rs of Privacy Music 3.5.0 (commit 13f3d70) by CEOofFameIndustry,
// licensed GPL-3.0-or-later like this repository. Swift port for iOS.
import CoreML
import Foundation
import WhisperKit

/// For every line: the start and end of each of its units (`SongAlign.units`), or nil.
enum AlignResult {
    case found([SongAlign.Times?])
    /// Why there is nothing: a fixed word for the diagnostics.
    case none(String)
}

/// Of one song, for diagnostics.
struct AlignStats {
    var tried = 0
    var accepted = 0
    var stepsWithNaN = 0
    var loadMilliseconds = 0
    var encodeMs = 0.0
    var decodeMs = 0.0
    var settleMs = 0
    var stretches = 0
    var sure = 0
    var peakMB = 0
    var language = "?"
}

/// Finds when each word of the already known lyrics is sung, with Whisper tiny on the phone: the song is heard in
/// stretches of 30 s and the model is told the words. Nothing leaves the device: `WordModel` has put the
/// model and tokenizer in place and the library's own downloads are off.
actor WordAligner {
    static let shared = WordAligner()
    private var kit: WhisperKit?
    private var busy = 0
    private(set) var stats = AlignStats()

    /// `wait` is asked before every stretch: it returns nil to go on (after waiting, if need be) or why to stop.
    func align(lines: [PhoneLyrics.Line], file: URL, expectedLength: Double?,
               wait: @Sendable () async -> String? = { nil },
               progress: @Sendable (Double) -> Void = { _ in }) async -> AlignResult {
        busy += 1
        // Out of memory right after the song, unless another one is being worked on.
        defer {
            busy -= 1
            if busy == 0 { self.kit = nil }
        }
        stats = AlignStats()
        // Asked before the model is loaded: a long set is not worth loading it for.
        if let seconds = await AudioPCM.headerSeconds(file), AudioPCM.tooLong(seconds) { return .none("tooLong") }
        let timed = lines.indices.filter { lines[$0].start != nil }
        guard timed.count >= 2 else { return .none("noLineTimes") }
        await ModelGate.shared.enter()
        let model = Task.isCancelled ? nil : await loaded()
        await ModelGate.shared.leave()
        if Task.isCancelled { return .none("songChanged") }
        guard let kit = model, let tokenizer = kit.tokenizer else { return .none("noModel") }
        guard let samples = await AudioPCM.read16k(file) else {
            return .none(Task.isCancelled ? "songChanged" : "unreadable")
        }
        let seconds = Double(samples.count) / AudioPCM.rate
        // Some containers claim twice their length; a file still being written is shorter.
        if let expectedLength, expectedLength > 0, abs(seconds - expectedLength) > 3 { return .none("lengthMismatch") }

        let starts = timed.map { lines[$0].start ?? 0 }
        let texts = timed.map { lines[$0].text }
        let language = SongAlign.writtenIn(texts.joined(separator: "\n"))
            ?? WordAlignMath.whisperLanguage(texts) ?? "en"
        stats.language = language
        stats.tried = texts.filter { !SongAlign.units($0).isEmpty }.count

        let special = tokenizer.specialTokens.specialTokenBegin
        let linePieces: [[(token: Int, word: Int)]] = texts.map { text in
            let characters = Array(text)
            return SongAlign.units(text).enumerated().flatMap { word, unit -> [(token: Int, word: Int)] in
                let spaced = unit.at == 0 || characters[unit.at - 1].isWhitespace
                return tokenizer.encode(text: spaced ? " " + unit.text : unit.text)
                    .filter { $0 < special }
                    .map { (token: $0, word: word) }
            }
        }
        let stretches = SongAlign.stretches(starts: starts, texts: texts, seconds: seconds) { linePieces[$0].count }

        var parts: [SongAlign.Part] = []
        var sure: [Float] = []
        for (number, stretch) in stretches.enumerated() {
            var pieces: [Int] = []
            var of: [(line: Int, word: Int)] = []
            for k in stretch.lines {
                for piece in linePieces[k] {
                    pieces.append(piece.token)
                    of.append((line: k < stretch.new ? Int.max : k, word: piece.word))
                }
            }
            if pieces.isEmpty || pieces.count > SongAlign.maxPieces || stretch.from + 1 >= seconds { continue }
            if let why = await wait() { return .none(why) }
            let from = (stretch.from * 100).rounded(.down) / 100
            // One stretch at a time through the gate, so the mixer never waits long.
            await ModelGate.shared.enter()
            let look: ForcedLook.Look?
            do {
                try Task.checkCancellation()
                look = try await ForcedLook.look(kit: kit, samples: samples, from: from, language: language,
                                                 pieces: pieces)
                await ModelGate.shared.leave()
            } catch {
                await ModelGate.shared.leave()
                if error is ForcedLook.NotANumber {
                    stats.stepsWithNaN += 1
                    return .none("nan")
                }
                return .none(Task.isCancelled ? "songChanged" : "noModel")
            }
            stats.peakMB = max(stats.peakMB, Diag.footprintMB())
            progress(Double(number + 1) / Double(stretches.count))
            guard let look else { continue }
            stats.stretches += 1
            stats.encodeMs += look.encodeMs
            stats.decodeMs += look.decodeMs
            sure += look.sure
            parts.append(SongAlign.Part(from: from, lines: stretch.new..<stretch.lines.upperBound, pieces: pieces,
                                        of: of, look: SongAlign.combine(look.rows)))
        }
        stats.sure = sure.filter { $0 > 0.1 }.count * 100 / max(sure.count, 1)
        guard SongAlign.heard(sure: sure, english: language == "en") else { return .none("notHeard") }

        let began = Date()
        let found = SongAlign.dropUnheard(SongAlign.settle(parts, starts: starts, texts: texts),
                                          parts: parts, sure: sure)
        stats.settleMs = Int(Date().timeIntervalSince(began) * 1000)
        var result = [SongAlign.Times?](repeating: nil, count: lines.count)
        for (j, index) in timed.enumerated() { result[index] = found[j] }
        stats.accepted = result.filter { $0 != nil }.count
        return .found(result)
    }

    private func loaded() async -> WhisperKit? {
        if let kit { return kit }
        // Checked first: without a readable local tokenizer the library would go to the network for one.
        let folder = WordModel.folder
        guard WordModel.complete(),
              ["tokenizer.json", "AudioEncoder.mlmodelc", "TextDecoder.mlmodelc", "MelSpectrogram.mlmodelc"]
                .allSatisfy({ FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) })
        else { return nil }
        let began = Date()
        let config = WhisperKitConfig(model: "tiny", modelFolder: folder.path, tokenizerFolder: folder,
                                      computeOptions: ModelComputeOptions(audioEncoderCompute: .cpuAndNeuralEngine,
                                                                          textDecoderCompute: .cpuAndNeuralEngine),
                                      verbose: false, logLevel: .none, prewarm: false, load: true, download: false)
        guard let loaded = try? await WhisperKit(config) else { return nil }
        stats.loadMilliseconds = Int(Date().timeIntervalSince(began) * 1000)
        kit = loaded
        return loaded
    }

    /// On a memory warning. A song being worked on keeps its model.
    func unload() {
        if busy == 0 { kit = nil }
    }
}
