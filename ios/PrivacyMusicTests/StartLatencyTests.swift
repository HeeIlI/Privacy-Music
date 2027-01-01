import AVFoundation
import XCTest
@testable import PrivacyMusic

/// How long a waiting, prerolled player needs from "play" to its first sound, by what is changed at that moment.
/// The numbers go to the CI log (grep "STARTLAT"): they decide how `soundEarly` starts a chosen song.
@MainActor
final class StartLatencyTests: XCTestCase {
    private struct Way {
        var name: String
        var mutedUntilStart = true
        var pausesOld = true
        var tapped = true
        var onHostClock = false
    }

    private static let ways = [
        Way(name: "asNow"),
        Way(name: "unmutedBefore", mutedUntilStart: false),
        Way(name: "oldGoesOn", pausesOld: false),
        Way(name: "noTap", tapped: false),
        Way(name: "hostClock", onHostClock: true),
        Way(name: "unmutedHostClock", mutedUntilStart: false, onHostClock: true),
        Way(name: "unmutedOldGoesOn", mutedUntilStart: false, pausesOld: false),
    ]

    private func tone(_ pitch: Double) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).caf")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
        let frames = AVAudioFrameCount(44100 * 20)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let data = try XCTUnwrap(buffer.floatChannelData)
        for i in 0..<Int(frames) {
            let value = Float(0.2 * sin(2 * Double.pi * pitch * Double(i) / 44100))
            data[0][i] = value
            data[1][i] = value
        }
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        return url
    }

    func testHowLongAHeldSongNeedsToSound() async throws {
        let a = try tone(440), b = try tone(660)
        defer { for url in [a, b] { try? FileManager.default.removeItem(at: url) } }
        for round in 0..<4 {
            for way in Self.ways {
                let taken = try await measure(way, old: a, coming: b)
                print(String(format: "STARTLAT %@ round=%d %.3f", way.name, round, taken ?? -1))
            }
        }
    }

    private func measure(_ way: Way, old: URL, coming: URL) async throws -> Double? {
        let first = AVPlayer(playerItem: AVPlayerItem(url: old))
        let item = AVPlayerItem(url: coming)
        let processor = EqualizerAudioTap()
        if way.tapped { await Equalizer.attach(to: item, processor: processor) }
        let second = AVPlayer()
        second.isMuted = way.mutedUntilStart
        second.replaceCurrentItem(with: item)
        first.play()
        defer { first.pause(); second.pause() }
        for _ in 0..<500 where first.currentTime().seconds < 0.5 || second.status != .readyToPlay
            || item.status != .readyToPlay { try await Task.sleep(nanoseconds: 10_000_000) }
        guard second.status == .readyToPlay, item.status == .readyToPlay else { return nil }
        second.automaticallyWaitsToMinimizeStalling = false
        _ = await second.preroll(atRate: 1)
        try await Task.sleep(nanoseconds: 300_000_000)

        let asked = CACurrentMediaTime()
        first.volume = 0
        second.isMuted = false
        second.volume = 0.9
        if way.onHostClock {
            second.setRate(1, time: .invalid, atHostTime: CMClockGetTime(CMClockGetHostTimeClock()))
        } else {
            second.playImmediately(atRate: 1)
        }
        if way.pausesOld { first.pause() }
        // The song's own clock, once it runs, says when it began.
        for _ in 0..<400 {
            try await Task.sleep(nanoseconds: 5_000_000)
            let at = second.currentTime().seconds
            if at > 0.05 { return CACurrentMediaTime() - at - asked }
        }
        return nil
    }
}
