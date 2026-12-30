import AVFoundation
import XCTest
@testable import PrivacyMusic

/// The join of the instant start: a player on the head of a file, a second one on the whole file, both switched at
/// one host time (the steps of PlayerController.seamInstant).
final class InstantSeamTests: XCTestCase {
    /// YouTube's header states the whole song's length, so a head must be ended where its data does. AVFoundation
    /// takes this fixture's length from its fragments, so the end is set short of the data here: the player has to
    /// stop at the end it was given, not where the file runs out.
    @MainActor
    func testHeadEndsWhereItsDataDoes() async throws {
        let url = try XCTUnwrap(Bundle(for: InstantSeamTests.self)
            .url(forResource: "fmp4-sidx-40s", withExtension: "m4a", subdirectory: "Fixtures"))
        let made = try XCTUnwrap(Mp4Prefix.make(Array([UInt8](try Data(contentsOf: url)).prefix(120_000))))
        let head = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        try Data(made.bytes).write(to: head)
        defer { try? FileManager.default.removeItem(at: head) }

        let playable = made.seconds - 2
        let item = AVPlayerItem(url: head)
        PlayerController.stop(item, atEndOfPrefix: playable)
        let ended = XCTNSNotificationExpectation(name: .AVPlayerItemDidPlayToEndTime, object: item)
        let player = AVPlayer(playerItem: item)
        player.automaticallyWaitsToMinimizeStalling = false
        player.isMuted = true
        defer { player.pause() }
        for _ in 0..<250 where item.status != .readyToPlay { try await Task.sleep(nanoseconds: 20_000_000) }
        let from = playable - 1.5
        _ = await player.seek(to: CMTime(seconds: from, preferredTimescale: 48_000),
                              toleranceBefore: .zero, toleranceAfter: .zero)
        player.play()
        let result = await XCTWaiter().fulfillment(of: [ended], timeout: 8)
        if result != .completed, player.currentTime().seconds < from + 0.2 {
            throw XCTSkip("no audio clock on this simulator")
        }
        XCTAssertEqual(result, .completed, "stopped at \(player.currentTime().seconds)")
        XCTAssertLessThan(player.currentTime().seconds, made.seconds - 1)
    }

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

    func testBuild1387Seams() throws {
        // at in seconds, the other values in ms. An anchored timebase can start in the future.
        let cases: [(at: Double, lead: Double, stop: Double, diff: Double, jump: Int)] = [
            (0.59, 297, -253,    0, 253),
            (0.61, 296, -257,    0, 257),
            (1.08, 297, -268,    0, 268),
            (0.54, 296, -249, -173,  76),
            (0.30, 425,    0,    0,   0)
        ]
        let clock = CMClockGetHostTimeClock()
        var made: CMTimebase?
        CMTimebaseCreateWithSourceClock(allocator: nil, sourceClock: clock, timebaseOut: &made)
        let timebase = try XCTUnwrap(made)
        let now = CMClockGetTime(clock)
        for row in cases {
            let jump = PlayerController.seamJump(diff: row.diff, stop: row.stop)
            XCTAssertEqual(jump.ms, row.jump)
            XCTAssertEqual(jump.kind, row.jump == 0 ? "clean" : "skip")
            let origin = CMTimeAdd(now, CMTime(seconds: row.lead / 1000 - row.at, preferredTimescale: 48_000))
            CMTimebaseSetRateAndAnchorTime(timebase, rate: 1, anchorTime: .zero, immediateSourceTime: origin)
            let historical = CMTime(seconds: row.at, preferredTimescale: 48_000)
            let oldHost = PlayerController.seamHostTime(historical, from: timebase)
            XCTAssertEqual(CMTimeSubtract(oldHost, now).seconds * 1000, row.lead, accuracy: 0.1)

            // Same clock, but retain an example 2 s prefix's preinstalled end instead of moving it.
            let end = CMTime(seconds: PlayerController.prefixEnd(2), preferredTimescale: 48_000)
            let later = CMTime(seconds: 5, preferredTimescale: 48_000)
            let target = try XCTUnwrap(PlayerController.seamTarget(now: max(CMTime.zero, CMTimeSubtract(now, origin)),
                                                                  end: end, nextEnd: row.diff == 0 ? later : nil))
            XCTAssertEqual(target, end)
            let host = PlayerController.seamHostTime(target, from: timebase)
            XCTAssertEqual(CMTimeSubtract(host, oldHost).seconds, 1.92 - row.at, accuracy: 0.0001)
        }
    }

    func testSeamNeedsAValidFutureEndAndMoreData() {
        let end = CMTime(value: 3, timescale: 2)
        XCTAssertNil(PlayerController.seamTarget(now: .zero, end: .invalid, nextEnd: nil))
        XCTAssertNil(PlayerController.seamTarget(now: end, end: end, nextEnd: nil))
        XCTAssertNil(PlayerController.seamTarget(now: .zero, end: end, nextEnd: end))
        XCTAssertNil(PlayerController.seamTarget(now: .zero, end: end, nextEnd: .indefinite))
        XCTAssertEqual(PlayerController.seamTarget(now: .zero, end: end, nextEnd: nil), end)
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

        let first = AVPlayer(url: head)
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
        let prefix = try XCTUnwrap(first.currentItem)
        PlayerController.stop(prefix, atEndOfPrefix: 2.38)
        let originalEnd = prefix.forwardPlaybackEndTime
        first.playImmediately(atRate: 1)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        guard let playing = first.currentItem, let timebase = playing.timebase, playing.currentTime().seconds > 0.3 else {
            throw XCTSkip("no audio clock on this simulator")
        }
        let target = try XCTUnwrap(PlayerController.seamTarget(now: playing.currentTime(),
                                                              end: playing.forwardPlaybackEndTime, nextEnd: nil))
        XCTAssertEqual(target.seconds, 2.3, accuracy: 0.0001)
        let sought = await second.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        let rolled = await second.preroll(atRate: 1)
        XCTAssertTrue(sought && rolled)
        let clock = CMClockGetHostTimeClock()
        let host = CMSyncConvertTime(target, from: timebase, to: clock)
        let lead = CMTimeGetSeconds(CMTimeSubtract(host, CMClockGetTime(clock)))
        XCTAssertGreaterThan(lead, 0.03)
        PlayerController.handOver(to: second, at: target, host: host)
        XCTAssertEqual(playing.forwardPlaybackEndTime, originalEnd)
        try await Task.sleep(nanoseconds: UInt64((max(0, lead) + 0.25) * 1_000_000_000))

        let elapsed = CMTimeGetSeconds(CMTimeSubtract(CMClockGetTime(clock), host))
        let diff = (second.currentTime().seconds - target.seconds - elapsed) * 1000
        print("SEAMTEST diff=\(diff) lead=\(lead * 1000)")
        XCTAssertEqual(diff, 0, accuracy: 20)
        // The old player plays right up to the join: it used to stop at once, a quarter second early.
        let stop = (first.currentTime().seconds - target.seconds) * 1000
        print("SEAMTEST stop=\(stop)")
        XCTAssertEqual(stop, 0, accuracy: 40)
        XCTAssertEqual(first.rate, 0)
        XCTAssertEqual(second.rate, 1)
    }

    /// The copy the seam plays in place of the whole file: every sample, no `sidx` index.
    func testWholeCopyKeepsTheSongAndDropsTheIndex() throws {
        let url = try XCTUnwrap(Bundle(for: InstantSeamTests.self)
            .url(forResource: "fmp4-sidx-40s", withExtension: "m4a", subdirectory: "Fixtures"))
        let total = try Data(contentsOf: url).count
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let copy = try XCTUnwrap(InstantFetch.wholeCopy(of: url, total: total, in: dir))
        let bytes = try Data(contentsOf: copy)
        XCTAssertNil(bytes.range(of: Data("sidx".utf8)))
        XCTAssertEqual(try XCTUnwrap(Mp4Prefix.make([UInt8](bytes))).seconds, 40.02, accuracy: 0.05)
        XCTAssertNil(InstantFetch.wholeCopy(of: url, total: total + 1_000_000, in: dir), "a partly read file is not used")
    }

    /// The hole of build 1408: prefix → whole file. The join to the copy has to be on time. The file with its index
    /// is measured too and only printed: the phone was ~220 ms late on it, a simulator may not show that.
    @MainActor
    func testSeamToTheWholeCopyIsOnTime() async throws {
        let url = try XCTUnwrap(Bundle(for: InstantSeamTests.self)
            .url(forResource: "fmp4-sidx-40s", withExtension: "m4a", subdirectory: "Fixtures"))
        let all = [UInt8](try Data(contentsOf: url))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let head = dir.appendingPathComponent("head.m4a")
        try Data(try XCTUnwrap(Mp4Prefix.make(Array(all.prefix(120_000)))).bytes).write(to: head)
        let copy = try XCTUnwrap(InstantFetch.wholeCopy(of: url, total: all.count, in: dir))
        let indexed = try await lateness(from: head, to: url)
        let renamed = try await lateness(from: head, to: copy)
        print("SEAMTEST sidx=\(indexed) free=\(renamed)")
        XCTAssertEqual(renamed, 0, accuracy: 20)
    }

    /// Milliseconds the second player is late (negative) or early after a join at 2.3 s.
    @MainActor
    private func lateness(from head: URL, to next: URL) async throws -> Double {
        let first = AVPlayer(url: head)
        let second = AVPlayer(url: next)
        for player in [first, second] {
            player.automaticallyWaitsToMinimizeStalling = false
            player.isMuted = true
        }
        defer { first.pause(); second.pause() }
        for _ in 0..<250 where first.status != .readyToPlay || second.status != .readyToPlay
            || first.currentItem?.status != .readyToPlay || second.currentItem?.status != .readyToPlay {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        PlayerController.stop(try XCTUnwrap(first.currentItem), atEndOfPrefix: 2.38)
        first.playImmediately(atRate: 1)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        guard let playing = first.currentItem, let timebase = playing.timebase, playing.currentTime().seconds > 0.3 else {
            throw XCTSkip("no audio clock on this simulator")
        }
        let target = try XCTUnwrap(PlayerController.seamTarget(now: playing.currentTime(),
                                                              end: playing.forwardPlaybackEndTime, nextEnd: nil))
        let sought = await second.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        let rolled = await second.preroll(atRate: 1)
        XCTAssertTrue(sought && rolled)
        let clock = CMClockGetHostTimeClock()
        let host = CMSyncConvertTime(target, from: timebase, to: clock)
        let lead = CMTimeGetSeconds(CMTimeSubtract(host, CMClockGetTime(clock)))
        PlayerController.handOver(to: second, at: target, host: host)
        try await Task.sleep(nanoseconds: UInt64((max(0, lead) + 0.25) * 1_000_000_000))
        let elapsed = CMTimeGetSeconds(CMTimeSubtract(CMClockGetTime(clock), host))
        return (second.currentTime().seconds - target.seconds - elapsed) * 1000
    }
}
