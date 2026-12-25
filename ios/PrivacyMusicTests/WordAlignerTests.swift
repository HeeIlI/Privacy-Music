import AVFoundation
import XCTest
@testable import PrivacyMusic

/// The real model on a spoken line. The reviewer checks in the CI log that this was not skipped.
final class WordAlignerTests: XCTestCase {
    private let text = "one two three four five six"

    func testFindsSixSpokenWords() async throws {
        #if targetEnvironment(simulator) && arch(x86_64)
        // Run 51795735235: on the Intel simulator the fp16 model gives only NaN, with plain WhisperKit too.
        throw XCTSkip("the model does not compute on the Intel simulator")
        #endif
        let file = try await spoken(text)
        defer { try? FileManager.default.removeItem(at: file) }
        let result = await WordAligner.shared.align(lines: [PhoneLyrics.Line(text: text, start: 0)], file: file,
                                                    expectedLength: nil)
        let lines = try XCTUnwrap(result, "the model did not run: is WordModel in the bundle?")
        let words = try XCTUnwrap(lines.first ?? nil, "the spoken line was not accepted")
        XCTAssertEqual(words.count, 6)
        XCTAssertEqual(words.map(\.text).joined(), text)
        XCTAssertLessThan(words[0].start, 1)
        XCTAssertTrue(zip(words, words.dropFirst()).allSatisfy { $1.start >= $0.start })
        XCTAssertGreaterThan(words[5].start, words[0].start)
    }

    func testTheSwitchTurnsOffAfterTwoRunsThatNeverEnded() throws {
        let name = "word-align-test"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: WordAlignQueue.enabledKey)
        defaults.set(1, forKey: WordAlignQueue.unfinishedKey)
        XCTAssertTrue(WordAlignQueue.mayRun(defaults))
        defaults.set(2, forKey: WordAlignQueue.unfinishedKey)
        XCTAssertFalse(WordAlignQueue.mayRun(defaults))
        XCTAssertFalse(defaults.bool(forKey: WordAlignQueue.enabledKey))
        XCTAssertTrue(WordAlignQueue.mayRun(defaults))
    }

    private func spoken(_ text: String) async throws -> URL {
        guard let voice = AVSpeechSynthesisVoice(language: "en-US") else { throw XCTSkip("no en-US voice") }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        let synthesizer = AVSpeechSynthesizer()
        let done = XCTestExpectation(description: "spoken")
        var file: AVAudioFile?
        var finished = false
        synthesizer.write(utterance) { buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer, !finished else { return }
            if pcm.frameLength == 0 {
                finished = true
                file = nil // closes the file
                done.fulfill()
                return
            }
            if file == nil {
                file = try? AVAudioFile(forWriting: url, settings: pcm.format.settings,
                                        commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved)
            }
            try? file?.write(from: pcm)
        }
        let outcome = await XCTWaiter().fulfillment(of: [done], timeout: 60)
        withExtendedLifetime(synthesizer) {}
        guard outcome == .completed, FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("the en-US voice gave no sound")
        }
        return url
    }
}
