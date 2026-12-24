import AVFoundation
import XCTest
@testable import PrivacyMusic

/// The join of the instant start: a player on the head of a file, a second one on the whole file, both switched at
/// one host time (the steps of PlayerController.seamInstant).
final class InstantSeamTests: XCTestCase {
    func testJoinWaitsForFadesAndTransitions() {
        XCTAssertFalse(PlayerController.seamWaits(fading: false, fadingIn: false, stitching: false, planned: false))
        XCTAssertTrue(PlayerController.seamWaits(fading: true, fadingIn: false, stitching: false, planned: false))
        XCTAssertTrue(PlayerController.seamWaits(fading: false, fadingIn: true, stitching: false, planned: false))
        XCTAssertTrue(PlayerController.seamWaits(fading: false, fadingIn: false, stitching: true, planned: false))
        XCTAssertTrue(PlayerController.seamWaits(fading: false, fadingIn: false, stitching: false, planned: true))
    }

    /// A timebase set by hand, so it needs no audio clock: 10 s now, running. 10.3 s is 0.3 s of host time away.
    func testHostTimeOfTheJoin() throws {
        let clock = CMClockGetHostTimeClock()
        var made: CMTimebase?
        CMTimebaseCreateWithSourceClock(allocator: nil, sourceClock: clock, timebaseOut: &made)
        let timebase = try XCTUnwrap(made)
        let now = CMClockGetTime(clock)
        CMTimebaseSetRateAndAnchorTime(timebase, rate: 1, anchorTime: CMTime(seconds: 10, preferredTimescale: 48_000),
                                       immediateSourceTime: now)
        let host = PlayerController.seamHostTime(CMTime(seconds: 10.3, preferredTimescale: 48_000), from: timebase)
        XCTAssertEqual(CMTimeGetSeconds(CMTimeSubtract(host, now)), 0.3, accuracy: 0.002)
    }

    func testWhatTheEarGot() {
        XCTAssertEqual(PlayerController.seamJump(diff: 2, stop: 0).kind, "clean")
        XCTAssertEqual(PlayerController.seamJump(diff: 0, stop: 30).kind, "repeat")
        XCTAssertEqual(PlayerController.seamJump(diff: 0, stop: -30).kind, "skip")
        XCTAssertEqual(PlayerController.seamJump(diff: 25, stop: 25).ms, 0)
    }

    @MainActor
    func testHeadHandsOverToTheWholeFile() async throws {
        let url = try XCTUnwrap(Bundle(for: InstantSeamTests.self)
            .url(forResource: "fmp4-sidx-40s", withExtension: "m4a", subdirectory: "Fixtures"))
        let all = [UInt8](try Data(contentsOf: url))
        let made = try XCTUnwrap(Mp4Prefix.make(Array(all.prefix(120_000))))
        let head = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        try Data(made.bytes).write(to: head)
        defer { try? FileManager.default.removeItem(at: head) }

        let first = AVPlayer(playerItem: AVPlayerItem(asset: InstantFetch.asset(head)))
        let second = AVPlayer(url: url)
        for player in [first, second] {
            player.automaticallyWaitsToMinimizeStalling = false
            player.isMuted = true
        }
        defer { first.pause(); second.pause() }
        for _ in 0..<250 where first.status != .readyToPlay || second.status != .readyToPlay
            || first.currentItem?.status != .readyToPlay || second.currentItem?.status != .readyToPlay {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        first.playImmediately(atRate: 1)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        guard let playing = first.currentItem, let timebase = playing.timebase, playing.currentTime().seconds > 0.3 else {
            throw XCTSkip("no audio clock on this simulator")
        }
        let target = CMTimeAdd(playing.currentTime(), CMTime(value: 3, timescale: 10))
        let sought = await second.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        let rolled = await second.preroll(atRate: 1)
        XCTAssertTrue(sought && rolled)
        let clock = CMClockGetHostTimeClock()
        let host = CMSyncConvertTime(target, from: timebase, to: clock)
        let lead = CMTimeGetSeconds(CMTimeSubtract(host, CMClockGetTime(clock)))
        XCTAssertGreaterThan(lead, 0.03)
        second.setRate(1, time: target, atHostTime: host)
        first.setRate(0, time: .invalid, atHostTime: host)
        try await Task.sleep(nanoseconds: UInt64((max(0, lead) + 0.25) * 1_000_000_000))

        let elapsed = CMTimeGetSeconds(CMTimeSubtract(CMClockGetTime(clock), host))
        let diff = (second.currentTime().seconds - target.seconds - elapsed) * 1000
        print("SEAMTEST diff=\(diff) lead=\(lead * 1000)")
        XCTAssertEqual(diff, 0, accuracy: 20)
        XCTAssertEqual(first.rate, 0)
        XCTAssertEqual(second.rate, 1)
    }
}
