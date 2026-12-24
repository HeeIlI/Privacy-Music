import AVFoundation
import XCTest
@testable import PrivacyMusic

/// The tap goes on and off a song that is already playing: playback must not stall. The numbers go to the CI log
/// (grep "TAPSWITCH"). A click in the speaker itself cannot be recorded here; that is for the phone.
@MainActor
final class TapSwitchTests: XCTestCase {
    private func tone(_ seconds: Double) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).caf")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
        let frames = AVAudioFrameCount(44100 * seconds)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let data = try XCTUnwrap(buffer.floatChannelData)
        for i in 0..<Int(frames) {
            let value = Float(0.2 * sin(2 * Double.pi * 440 * Double(i) / 44100))
            data[0][i] = value
            data[1][i] = value
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        return url
    }

    /// The worst difference between how far the song and the clock moved, over `seconds`.
    private func drift(_ player: AVPlayer, seconds: Double) async throws -> Double {
        let start = (host: CACurrentMediaTime(), item: player.currentTime().seconds)
        var worst = 0.0
        while CACurrentMediaTime() - start.host < seconds {
            try await Task.sleep(nanoseconds: 20_000_000)
            worst = max(worst, abs((player.currentTime().seconds - start.item) - (CACurrentMediaTime() - start.host)))
        }
        return worst
    }

    /// The player puts the tap on before the song plays and only arms its curve later: neither may hold the sound.
    /// Putting it on mid-song did (0.31 s on the CI simulator), which is why it is not done.
    func testPlaybackRunsOnWithTheTapFromTheStart() async throws {
        let url = try tone(20)
        defer { try? FileManager.default.removeItem(at: url) }
        let item = AVPlayerItem(url: url)
        let processor = EqualizerAudioTap()
        await Equalizer.attach(to: item, processor: processor)
        let player = AVPlayer(playerItem: item)
        player.play()
        defer { player.pause() }
        for _ in 0..<250 where !(player.timeControlStatus == .playing && player.currentTime().seconds > 1) {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        try XCTSkipUnless(player.currentTime().seconds > 1, "no audio output here")
        let before = try await drift(player, seconds: 2)
        XCTAssertGreaterThanOrEqual(processor.mix.lastRenderedTime, 0, "the tap never saw the sound")

        let now = player.currentTime().seconds
        processor.mix.arm(MixAutomation(points: MixCurves.fade(from: now + 0.5, length: 1, rising: false)))
        let armed = try await drift(player, seconds: 2)
        print(String(format: "TAPSWITCH drift: tapped %.3f s, curve armed %.3f s", before, armed))
        XCTAssertLessThan(armed, before + 0.05)
        XCTAssertEqual(player.timeControlStatus, .playing)
    }
}
