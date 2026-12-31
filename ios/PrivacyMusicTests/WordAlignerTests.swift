import AVFoundation
import XCTest
@testable import PrivacyMusic

/// The real model on two spoken lines. The reviewer checks in the CI log that this was not skipped.
final class WordAlignerTests: XCTestCase {
    private let first = "one two three four five six seven eight nine ten"
    private let second = "eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty"

    func testFindsTheSpokenWords() async throws {
        #if targetEnvironment(simulator) && arch(x86_64)
        // Run 51795735235: on the Intel simulator the fp16 model gives only NaN, with plain WhisperKit too.
        throw XCTSkip("the model does not compute on the Intel simulator")
        #endif
        let (file, starts) = try await spoken([first, second])
        defer { try? FileManager.default.removeItem(at: file) }
        let lines = [PhoneLyrics.Line(text: first, start: starts[0]), PhoneLyrics.Line(text: second, start: starts[1])]
        let result = await WordAligner.shared.align(lines: lines, file: file, expectedLength: nil)
        guard case .found(let found) = result else { return XCTFail("nothing was found: \(result)") }
        let times = try XCTUnwrap(found.first ?? nil, "the first line got no times")
        XCTAssertEqual(times.starts.count, 10)
        XCTAssertLessThan(times.starts[0], 1)
        XCTAssertTrue(zip(times.starts, times.starts.dropFirst()).allSatisfy { $1 >= $0 })
        XCTAssertTrue(zip(times.starts, times.ends).allSatisfy { $1 > $0 })
        XCTAssertGreaterThan(times.starts[9], times.starts[0])
    }

    func testTheGateLetsNoModelStayInTheBackground() {
        XCTAssertEqual(WordAlignQueue.gate(lowPower: false, thermal: .fair, inactive: false), .go)
        XCTAssertEqual(WordAlignQueue.gate(lowPower: false, thermal: .nominal, inactive: true), .stop("background"))
        XCTAssertEqual(WordAlignQueue.gate(lowPower: false, thermal: .serious, inactive: true), .stop("background"))
        XCTAssertEqual(WordAlignQueue.gate(lowPower: false, thermal: .serious, inactive: false), .wait("heat"))
        XCTAssertEqual(WordAlignQueue.gate(lowPower: true, thermal: .nominal, inactive: false), .stop("lowPower"))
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

    func testTurningTheSwitchOnLetsTheWordsShow() throws {
        let name = "word-align-switch-test"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        let lighting = "phone.lyrics.progressive"
        defaults.set(false, forKey: lighting)
        defaults.set(1, forKey: WordAlignQueue.unfinishedKey)
        WordAlignQueue.prepareSwitchOn(defaults)
        XCTAssertNil(defaults.object(forKey: lighting), "«Рядками» would hide the words")
        XCTAssertEqual(defaults.integer(forKey: WordAlignQueue.unfinishedKey), 0)
        defaults.set(true, forKey: lighting)
        WordAlignQueue.prepareSwitchOn(defaults)
        XCTAssertTrue(defaults.bool(forKey: lighting), "«Поступово» stays")
    }

    /// The lines said one after another into one file, and the second each begins at.
    private func spoken(_ lines: [String]) async throws -> (URL, [Double]) {
        guard let voice = AVSpeechSynthesisVoice(language: "en-US") else { throw XCTSkip("no en-US voice") }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        var file: AVAudioFile?
        var frames = 0.0
        var rate = 0.0
        var starts: [Double] = []
        for line in lines {
            starts.append(rate > 0 ? frames / rate : 0)
            let utterance = AVSpeechUtterance(string: line)
            utterance.voice = voice
            let synthesizer = AVSpeechSynthesizer()
            let done = XCTestExpectation(description: "spoken")
            var finished = false
            synthesizer.write(utterance) { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer, !finished else { return }
                if pcm.frameLength == 0 {
                    finished = true
                    done.fulfill()
                    return
                }
                if file == nil {
                    file = try? AVAudioFile(forWriting: url, settings: pcm.format.settings,
                                            commonFormat: pcm.format.commonFormat,
                                            interleaved: pcm.format.isInterleaved)
                }
                try? file?.write(from: pcm)
                rate = pcm.format.sampleRate
                frames += Double(pcm.frameLength)
            }
            let outcome = await XCTWaiter().fulfillment(of: [done], timeout: 60)
            withExtendedLifetime(synthesizer) {}
            guard outcome == .completed else { throw XCTSkip("the en-US voice gave no sound") }
        }
        file = nil // closes the file
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("the en-US voice gave no sound") }
        return (url, starts)
    }
}
