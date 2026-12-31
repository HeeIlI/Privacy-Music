import AVFoundation
import XCTest
@testable import PrivacyMusic

private final class RecordingPlayer: AVPlayer, @unchecked Sendable {
    var armed = false
    var writes: [String] = []
    private func record(_ name: String) { if armed { writes.append(name) } }
    override var audiovisualBackgroundPlaybackPolicy: AVPlayerAudiovisualBackgroundPlaybackPolicy { didSet { record("audiovisualBackgroundPlaybackPolicy") } }
    override var allowsExternalPlayback: Bool { didSet { record("allowsExternalPlayback") } }
    override var isMuted: Bool { didSet { record("isMuted") } }
    override var volume: Float { didSet { record("volume") } }
    override var automaticallyWaitsToMinimizeStalling: Bool { didSet { record("automaticallyWaitsToMinimizeStalling") } }
    override var rate: Float { didSet { record("rate") } }
    override func pause() { record("pause"); super.pause() }
    override func play() { record("play"); super.play() }
    override func playImmediately(atRate rate: Float) { record("playImmediately"); super.playImmediately(atRate: rate) }
    override func cancelPendingPrerolls() { record("cancelPendingPrerolls"); super.cancelPendingPrerolls() }
    override func replaceCurrentItem(with item: AVPlayerItem?) {
        record("replace"); super.replaceCurrentItem(with: item)
    }
    override func seek(to time: CMTime) { record("seek"); super.seek(to: time) }
}

private final class RecordingItem: AVPlayerItem, @unchecked Sendable {
    var armed = false
    var writes: [String] = []
    private func record(_ name: String) { if armed { writes.append(name) } }
    override var forwardPlaybackEndTime: CMTime { didSet { record("forwardPlaybackEndTime") } }
    override var audioMix: AVAudioMix? { didSet { record("audioMix") } }
    override var preferredForwardBufferDuration: TimeInterval { didSet { record("preferredForwardBufferDuration") } }
}

@MainActor
final class HandOverTouchTests: XCTestCase {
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

    func testNoWritesAtPromotion() async throws { try await runPromotion(tapped: false) }
    func testClockAndTapSurvivePromotion() async throws { try await runPromotion(tapped: true) }

    private func runPromotion(tapped: Bool) async throws {
        let url = try tone(20)
        defer { try? FileManager.default.removeItem(at: url) }
        let old = UserDefaults.standard.object(forKey: MixSettings.onKey)
        UserDefaults.standard.set(tapped, forKey: MixSettings.onKey)
        defer { UserDefaults.standard.set(old, forKey: MixSettings.onKey) }
        let b = RecordingPlayer()
        let item = RecordingItem(asset: AVURLAsset(url: url))
        let deps = PlayerController.Dependencies(resolve: { _ in url }, prefetch: { _ in },
            downloadedFile: { _ in url }, stateFile: nil, systemIntegration: false, container: { _ in 20 },
            makeItem: { _ in item }, makePlayer: { b })
        let controller = PlayerController(library: LibraryStore(loadFromDisk: false), dependencies: deps)
        defer { b.armed = false; item.armed = false; controller.shutdown() }
        var steps: [String] = []
        controller.debugStep = { steps.append($0) }
        var host = 0.0, song = 0.0
        let ready = try await controller.testHandOver(next: Song(id: UUID().uuidString, title: "B").track,
                                                      url: url, tapped: tapped) {
            b.armed = true
            item.armed = true
            host = CACurrentMediaTime()
            song = b.currentTime().seconds
        }
        if tapped { try XCTSkipUnless(ready, "no audio output here") }
        guard ready else { return XCTFail("B never started") }
        try await Task.sleep(for: .seconds(1))
        let elapsed = CACurrentMediaTime() - host
        XCTAssertTrue(controller.debugPlayer === b)
        XCTAssertEqual(b.writes + item.writes, [])
        XCTAssertFalse(steps.contains("notPlaying"))
        // R1: nothing caps the sounding song; its stated end is watched instead.
        XCTAssertFalse(item.forwardPlaybackEndTime.isNumeric)
        XCTAssertEqual(try XCTUnwrap(controller.debugEndBoundary), 10, accuracy: 0.01)
        // A longer length learned after the hand-over moves the watched end and still writes nothing.
        controller.debugLearnLength(12)
        XCTAssertEqual(try XCTUnwrap(controller.debugEndBoundary), 12, accuracy: 0.01)
        XCTAssertFalse(item.forwardPlaybackEndTime.isNumeric)
        XCTAssertEqual(b.writes + item.writes, [])
        if tapped {
            let tap = try XCTUnwrap(Equalizer.shared.tap(for: item))
            let report = tap.mix.gapReport()
            XCTAssertGreaterThan(report.blocks, 0)
            XCTAssertFalse(report.rewound)
            XCTAssertEqual(report.prepared, 0)
            XCTAssertLessThan(abs(b.currentTime().seconds - song - elapsed), 0.05)
        }
    }

    func testProbeIndividualWrites() async throws {
        let url = try tone(20)
        defer { try? FileManager.default.removeItem(at: url) }
        for name in ["policy", "end", "flags", "volume", "prerolls", "buffer", "audioMix"] {
            let item = AVPlayerItem(url: url)
            let tap = EqualizerAudioTap()
            await Equalizer.attach(to: item, processor: tap)
            let player = AVPlayer(playerItem: item)
            player.play()
            defer { player.pause() }
            for _ in 0..<300 where player.currentTime().seconds < 2 {
                try await Task.sleep(for: .milliseconds(20))
            }
            try XCTSkipUnless(player.currentTime().seconds >= 2, "no audio output here")
            tap.mix.watchGap()
            let start = CACurrentMediaTime(), before = player.currentTime().seconds
            switch name {
            case "policy": player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
            case "end": item.forwardPlaybackEndTime = CMTime(seconds: 10, preferredTimescale: 600)
            case "flags": player.allowsExternalPlayback = true; player.isMuted = false
            case "volume": player.volume = 1
            case "prerolls": player.cancelPendingPrerolls()
            case "buffer": item.preferredForwardBufferDuration = 30
            default:
                let mix = AVMutableAudioMix()
                mix.inputParameters = item.audioMix?.inputParameters ?? []
                item.audioMix = mix
            }
            try await Task.sleep(for: .seconds(1))
            let delta = CACurrentMediaTime() - start - (player.currentTime().seconds - before)
            let r = tap.mix.gapReport()
            print("TOUCHPROBE case=\(name) drift=\(delta) rewound=\(r.rewound) prepared=\(r.prepared)")
        }
    }
}
