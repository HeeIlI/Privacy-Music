// Word timing ported from desktop/src/align.rs of Privacy Music 3.5.0 (commit 13f3d70) by CEOofFameIndustry,
// licensed GPL-3.0-or-later like this repository. Swift port for iOS.
import CoreML
import Foundation
import WhisperKit

/// Feeds known words to the decoder over one window of sound and keeps where it looked and how sure it was.
/// The loop is that of WhisperKit 1.2.0 `TextDecoder.decodeText`, with every token forced and nothing sampled.
enum ForcedLook {
    struct Look {
        /// One row per piece and one more for what comes after them, over the columns that hold real sound; ln().
        let rows: SongAlign.Mat
        let sure: [Float]
        let encodeMs: Double
        let decodeMs: Double
    }

    /// The model does not compute on this device.
    struct NotANumber: Error {}

    /// nil: there is too little sound here, or the model gave nothing to read.
    static func look(kit: WhisperKit, samples: [Float], from: Double, language: String,
                     pieces: [Int]) async throws -> Look? {
        let start = Int(from * AudioPCM.rate)
        guard start >= 0, start < samples.count, !pieces.isEmpty, pieces.count <= SongAlign.maxPieces,
              let tokenizer = kit.tokenizer, let decoder = kit.textDecoder as? TextDecoder else { return nil }
        // 320 samples make one column of what the decoder looks at.
        let columns = min(1500, (samples.count - start) / 320)
        guard columns >= 4 else { return nil }

        var began = Date()
        guard let audio = kit.audioProcessor.padOrTrim(fromArray: samples, startAt: start, toLength: 480_000),
              let mel = try await kit.featureExtractor.logMelSpectrogram(fromAudio: audio),
              let encoded = try await kit.audioEncoder.encodeFeatures(mel) as? MLMultiArray else { return nil }
        let encodeMs = Date().timeIntervalSince(began) * 1000

        began = Date()
        let special = tokenizer.specialTokens
        let spoken = tokenizer.convertTokenToId("<|\(language)|>") ?? special.englishToken
        let ids = [special.startOfTranscriptToken, spoken, special.transcribeToken, special.noTimestampsToken] + pieces
        guard ids.count < (decoder.kvCacheMaxSequenceLength ?? 0),
              let inputs = try decoder.prepareDecoderInputs(withPrompt: [ids[0]]) as? DecodingInputs else { return nil }
        var v: [Float] = []
        v.reserveCapacity((pieces.count + 1) * columns)
        var sure: [Float] = []
        for i in 0..<ids.count {
            try Task.checkCancellation()
            inputs.inputIds[0] = NSNumber(value: ids[i])
            inputs.cacheLength[0] = NSNumber(value: i)
            guard let out = try await decoder.predictLogits(
                inputIds: inputs.inputIds, cacheLength: inputs.cacheLength, keyCache: inputs.keyCache,
                valueCache: inputs.valueCache, kvCacheUpdateMask: inputs.kvCacheUpdateMask,
                encoderOutputEmbeds: encoded, decoderKeyPaddingMask: inputs.decoderKeyPaddingMask),
                  let cache = out.cache, let keys = cache.keyCache, let values = cache.valueCache else { return nil }
            // A piece is said by the row before it: rows from the no-timestamps token on.
            if i >= 3 {
                guard let weights = cache.alignmentWeights else { return nil }
                let row = MLShapedArray<Float>(converting: weights).scalars
                guard row.count >= columns else { return nil }
                for x in row[0..<columns] {
                    if x.isNaN { throw NotANumber() }
                    v.append(log(x + 1e-9))
                }
                if i - 3 < pieces.count {
                    guard let logits = out.logits else { return nil }
                    let scalars = MLShapedArray<Float>(converting: logits).scalars
                    if scalars.contains(where: { $0.isNaN }) { throw NotANumber() }
                    sure.append(Float(WordAlignMath.probability(of: pieces[i - 3], in: scalars,
                                                               vocabulary: special.endToken)))
                }
            }
            TextDecoder.updateKVCache(keyTensor: inputs.keyCache, keySlice: keys,
                                      valueTensor: inputs.valueCache, valueSlice: values, insertAtIndex: i)
            inputs.decoderKeyPaddingMask[i + 1] = 0
            inputs.kvCacheUpdateMask[i] = 0
            inputs.kvCacheUpdateMask[i + 1] = 1
        }
        return Look(rows: SongAlign.Mat(rows: pieces.count + 1, cols: columns, v: v), sure: sure,
                    encodeMs: encodeMs, decodeMs: Date().timeIntervalSince(began) * 1000)
    }
}
