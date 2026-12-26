import AVFoundation
import XCTest
@testable import PrivacyMusic

/// A song's end that arrives while a stitch holds it back must not be lost if the stitch is dropped.
@MainActor
final class StitchEndTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)

    /// Two songs of a stated 2 s each, on the bundled 4 s tone.
    private func playing() async throws -> PlayerController {
        let source = try XCTUnwrap(Track.testTone.fileURL, "TestTone.wav missing from the app bundle")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("stitch.wav")
        try FileManager.default.copyItem(at: source, to: url)
        var deps = PlayerController.Dependencies(resolve: { _ in url }, prefetch: { _ in }, downloadedFile: { _ in nil },
                                                 stateFile: nil, systemIntegration: false)
        deps.container = { _ in 4 }
        deps.resolvedLength = 2
        let player = PlayerController(library: LibraryStore(loadFromDisk: false), dependencies: deps)
        let dir = directory
        addTeardownBlock {
            await player.shutdown()
            try? FileManager.default.removeItem(at: dir)
        }
        player.play([track(), track()], startAt: 0)
        for _ in 0..<1500 where player.phase != .ready { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(player.phase, .ready)
        return player
    }

    private func track() -> Track {
        let id = UUID().uuidString
        return Track(id: "yt:" + id, title: id, artist: nil, album: nil, duration: nil, fileName: "", hasCover: false,
                     addedAt: Date(timeIntervalSince1970: 0), videoId: id)
    }

    /// The end of the 2 s song passes while the stitch flag holds it back.
    private func endUnderStitch(_ player: PlayerController) async throws {
        let ended = XCTNSNotificationExpectation(name: .AVPlayerItemDidPlayToEndTime, object: nil)
        player.stitching = true
        await fulfillment(of: [ended], timeout: 20)
        try await Task.sleep(nanoseconds: 300_000_000) // the observer's own task
        XCTAssertEqual(player.index, 0)
    }

    func testEndIgnoredUnderADroppedStitchMovesTheQueueOnce() async throws {
        let player = try await playing()
        try await endUnderStitch(player)
        player.playNext(track()) // a queue change drops the stitch
        try await Task.sleep(nanoseconds: 900_000_000)
        XCTAssertEqual(player.index, 1)
    }

    func testPauseForgetsTheIgnoredEnd() async throws {
        let player = try await playing()
        try await endUnderStitch(player)
        player.pause(reason: "user")
        player.stitching = false
        try await Task.sleep(nanoseconds: 900_000_000)
        XCTAssertEqual(player.index, 0)
    }

    func testSleepAfterSongStillStopsOnTheNextSong() async throws {
        let player = try await playing()
        try await endUnderStitch(player)
        player.stopAfterSong()
        try await Task.sleep(nanoseconds: 900_000_000)
        XCTAssertEqual(player.index, 1)
        XCTAssertFalse(player.isPlaying)
    }

    func testAStitchNeedsAPrerollOfTheSameCandidate() {
        XCTAssertTrue(PlayerController.stitchAfterPreroll(ready: true, same: true))
        XCTAssertFalse(PlayerController.stitchAfterPreroll(ready: false, same: true))
        XCTAssertFalse(PlayerController.stitchAfterPreroll(ready: true, same: false))
    }

    func testCachedHeadIsGatedOnlyByAMeasuredLink() {
        XCTAssertFalse(PlayerController.instantNeedsGate(cached: true, measured: nil, mayStart: false))
        XCTAssertTrue(PlayerController.instantNeedsGate(cached: true, measured: 30_000, mayStart: false))
        XCTAssertTrue(PlayerController.instantNeedsGate(cached: false, measured: nil, mayStart: false))
        XCTAssertFalse(PlayerController.instantNeedsGate(cached: true, measured: 2_000_000, mayStart: true))
    }
}
