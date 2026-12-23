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
}
