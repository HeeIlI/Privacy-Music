import AVFoundation
import XCTest
@testable import PrivacyMusic

/// The bundled tone is 4 s long; `container` makes AVFoundation "claim" twice the song, as it does for YouTube audio.
@MainActor
final class PlayerLengthTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)

    private func tone(_ name: String) throws -> URL {
        let source = try XCTUnwrap(Track.testTone.fileURL, "TestTone.wav missing from the app bundle")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let copy = directory.appendingPathComponent(name + ".wav")
        if !FileManager.default.fileExists(atPath: copy.path) { try FileManager.default.copyItem(at: source, to: copy) }
        return copy
    }

    private func makePlayer(url: URL, downloaded: Bool = false, container: Double, stated: Double? = nil) -> PlayerController {
        var deps = PlayerController.Dependencies(
            resolve: { _ in url },
            prefetch: { _ in },
            downloadedFile: { _ in downloaded ? url : nil },
            stateFile: nil,
            systemIntegration: false)
        deps.container = { _ in container }
        deps.resolvedLength = stated
        let player = PlayerController(library: LibraryStore(loadFromDisk: false), dependencies: deps)
        let dir = directory
        addTeardownBlock {
            await player.shutdown()
            try? FileManager.default.removeItem(at: dir)
        }
        return player
    }

    private func track(_ id: String, duration: Double?) -> Track {
        Track(id: "yt:" + id, title: id, artist: nil, album: nil, duration: duration, fileName: "", hasCover: false,
              addedAt: Date(timeIntervalSince1970: 0), videoId: id)
    }

    private func ready(_ player: PlayerController) async throws {
        for _ in 0..<1500 {
            if player.phase == .ready { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("the item never became ready")
    }

    func testStreamShowsAndEndsAtYouTubesLength() async throws {
        let id = UUID().uuidString
        let player = makePlayer(url: try tone("stated"), container: 4, stated: 2)
        player.play([track(id, duration: nil)], startAt: 0)
        try await ready(player)
        XCTAssertEqual(player.duration, 2, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(player.itemEndTime), 2, accuracy: 0.01)
    }

    /// The track carries a doubled number from history and the resolver states nothing.
    func testHistoryNumberNeverBeatsTheBook() async throws {
        let id = UUID().uuidString
        LengthBook.shared.note(id, 2, .catalogue)
        let player = makePlayer(url: try tone("history"), container: 4)
        player.play([track(id, duration: 4)], startAt: 0)
        try await ready(player)
        XCTAssertEqual(player.duration, 2, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(player.itemEndTime), 2, accuracy: 0.01)
        XCTAssertEqual(LengthBook.shared.seconds(for: player.queue[0]), player.duration)
    }

    /// The next song starts where YouTube says this one ends, not after the doubled container.
    func testQueueMovesOnAtYouTubesLength() async throws {
        let player = makePlayer(url: try tone("queue"), container: 4, stated: 2)
        player.play([track(UUID().uuidString, duration: nil), track(UUID().uuidString, duration: nil)], startAt: 0)
        for _ in 0..<1000 {
            if player.index == 1 { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("the queue did not move on")
    }

    func testSavedFileWithoutAnyNumberIsNotRemembered() async throws {
        let id = UUID().uuidString
        let player = makePlayer(url: try tone("unknown"), downloaded: true, container: 4)
        player.play([track(id, duration: nil)], startAt: 0)
        try await ready(player)
        XCTAssertEqual(player.duration, 4, accuracy: 0.01)
        XCTAssertNil(LengthBook.shared.get(id))
    }

    /// Forty seconds as a saved file: `tone` seconds of sound, the rest silent.
    private func silentTailed(tone: Int = 30) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("tailed.caf")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1))
        let writer = try AVAudioFile(forWriting: url, settings: format.settings)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 320_000))
        buffer.frameLength = 320_000
        let samples = try XCTUnwrap(buffer.floatChannelData)[0]
        for i in 0..<320_000 { samples[i] = i < tone * 8000 ? 0.2 * sin(Float(i) * 0.3) : 0 }
        try writer.write(from: buffer)
        return url
    }

    func testOneReadShortensTheSongAndSetsItsTail() async throws {
        let player = makePlayer(url: try silentTailed(), downloaded: true, container: 40)
        player.play([track(UUID().uuidString, duration: nil), track(UUID().uuidString, duration: nil)], startAt: 0)
        try await ready(player)
        player.debugCheckEnd()
        for _ in 0..<500 {
            if player.duration < 35 { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(player.duration, 30.4, accuracy: 0.5)
        // The song now ends at the silence: a tail there would add nothing.
        XCTAssertNil(player.debugTailEnd)
        XCTAssertEqual(player.endScans, 1)
    }

    /// Four silent seconds are too few to shorten the song, enough for the next one to start early.
    func testAShortQuietTailKeepsTheLengthAndSetsTheTail() async throws {
        let player = makePlayer(url: try silentTailed(tone: 36), downloaded: true, container: 40)
        player.play([track(UUID().uuidString, duration: nil), track(UUID().uuidString, duration: nil)], startAt: 0)
        try await ready(player)
        player.debugCheckEnd()
        for _ in 0..<500 {
            if player.debugTailEnd != nil { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(try XCTUnwrap(player.debugTailEnd), 36.4, accuracy: 0.5)
        XCTAssertEqual(player.duration, 40, accuracy: 0.01)
    }

    func testARememberedSilenceIsNotReadAgain() async throws {
        let id = UUID().uuidString
        LengthBook.shared.note(id, 40, .catalogue)
        LengthBook.shared.noteSilence(id, from: 30.4)
        let player = makePlayer(url: try silentTailed(), downloaded: true, container: 40)
        player.play([track(id, duration: nil)], startAt: 0)
        try await ready(player)
        player.debugCheckEnd()
        XCTAssertEqual(player.endScans, 0)
    }
}
