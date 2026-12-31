import AVFoundation
import XCTest
@testable import PrivacyMusic

/// The stitch of the two players is armed a second before the end, and a pause or a seek inside that second takes
/// it back.
@MainActor
final class StitchLeadTests: XCTestCase {
    nonisolated private static let length = 6.0

    private func tone() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).caf")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let frames = AVAudioFrameCount(44_100 * Self.length)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let data = try XCTUnwrap(buffer.floatChannelData)
        for i in 0..<Int(frames) {
            data[0][i] = Float(0.2 * sin(Double(i) * 0.06))
            data[1][i] = data[0][i]
        }
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        return url
    }

    private func track() -> Track {
        let id = UUID().uuidString
        return Track(id: "yt:" + id, title: id, artist: nil, album: nil, duration: nil, fileName: "", hasCover: false,
                     addedAt: Date(timeIntervalSince1970: 0), videoId: id)
    }

    /// The first of two songs sounding with the second one armed to follow it, and the waiting player.
    private func armed() async throws -> (PlayerController, AVPlayer) {
        let url = try tone()
        let oldMix = UserDefaults.standard.object(forKey: MixSettings.onKey)
        let oldFade = UserDefaults.standard.object(forKey: "phone.transition")
        UserDefaults.standard.set(false, forKey: MixSettings.onKey)
        UserDefaults.standard.set(0.0, forKey: "phone.transition")
        var deps = PlayerController.Dependencies(resolve: { _ in url }, prefetch: { _ in }, downloadedFile: { _ in nil },
                                                 stateFile: nil, systemIntegration: false)
        deps.container = { _ in Self.length }
        deps.resolvedLength = Self.length
        let player = PlayerController(library: LibraryStore(loadFromDisk: false), dependencies: deps)
        addTeardownBlock {
            await player.shutdown()
            UserDefaults.standard.set(oldMix, forKey: MixSettings.onKey)
            UserDefaults.standard.set(oldFade, forKey: "phone.transition")
            try? FileManager.default.removeItem(at: url)
        }
        player.play([track(), track()], startAt: 0)
        for _ in 0..<1000 where !(player.phase == .ready && time(player) > 1) {
            try await Task.sleep(for: .milliseconds(10))
        }
        try XCTSkipUnless(time(player) > 1, "no audio output here")
        player.debugBuffer(url: url, duration: Self.length)
        let waiting = try XCTUnwrap(player.debugStandby)
        for _ in 0..<1000 where !player.stitching { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(player.stitching)
        // A second before the end, not the last third of one.
        XCTAssertLessThan(time(player), Self.length - 0.6)
        return (player, waiting)
    }

    private func time(_ player: PlayerController) -> Double {
        player.debugPlayer.currentItem?.currentTime().seconds ?? 0
    }

    func testPauseInTheLastSecondTakesTheStitchBackAndTheEndStillComes() async throws {
        let (player, waiting) = try await armed()
        player.pause(reason: "user")
        XCTAssertFalse(player.stitching)
        try await Task.sleep(for: .milliseconds(1500))
        XCTAssertEqual(waiting.rate, 0)
        XCTAssertEqual(player.index, 0)
        player.resume()
        for _ in 0..<500 where player.index == 0 { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(player.index, 1)
    }

    func testSeekInTheLastSecondTakesTheStitchBack() async throws {
        let (player, waiting) = try await armed()
        player.seek(to: 1)
        XCTAssertFalse(player.stitching)
        try await Task.sleep(for: .milliseconds(1500))
        XCTAssertEqual(waiting.rate, 0)
        XCTAssertEqual(player.index, 0)
    }
}
