import AVFoundation
import XCTest
@testable import PrivacyMusic

final class MixTests: XCTestCase {
    private func overlap(sameAlbum: Bool = false, gapless: Bool = true, seconds: Double = 6, length: Double = 200,
                         position: Double = 10, external: Bool = false, repeatOne: Bool = false,
                         canMix: Bool = true) -> Double? {
        MixSettings.overlap(sameAlbum: sameAlbum, gapless: gapless, seconds: seconds, length: length,
                            position: position, externalRoute: external, repeatOne: repeatOne, canMix: canMix)
    }

    func testSongsOverlapOnlyWhenNothingSpeaksAgainstIt() {
        XCTAssertEqual(overlap(), 6)
        XCTAssertEqual(overlap(sameAlbum: true, gapless: false), 6)
        XCTAssertNil(overlap(sameAlbum: true))
        XCTAssertNil(overlap(seconds: 0))
        XCTAssertNil(overlap(length: 11))
        XCTAssertNil(overlap(length: .nan))
        XCTAssertNil(overlap(position: 193))
        XCTAssertNil(overlap(external: true))
        XCTAssertNil(overlap(repeatOne: true))
        XCTAssertNil(overlap(canMix: false))
    }

    func testSoftCurvesStartAndEndAtFullAndSilent() {
        let curves = MixCurves.soft(aExit: 100, length: 6)
        XCTAssertEqual(curves.a.params(at: 0).gain, 1)
        XCTAssertEqual(curves.a.params(at: 100).gain, 1, accuracy: 0.001)
        XCTAssertEqual(curves.a.params(at: 106).gain, 0)
        XCTAssertEqual(curves.b.params(at: 0).gain, 0, accuracy: 0.001)
        XCTAssertEqual(curves.b.params(at: 6).gain, 1)
        XCTAssertEqual(curves.b.params(at: 60).gain, 1)
        // Both heard together never add up to more than full scale in power.
        for step in 0...60 {
            let t = Double(step) / 10
            let a = curves.a.params(at: 100 + t).gain, b = curves.b.params(at: t).gain
            XCTAssertLessThanOrEqual(a * a + b * b, 1.001)
        }
    }

    private func run(_ processor: MixProcessor, at time: Double?, frames: Int = 100) -> [Float] {
        var samples = [Float](repeating: 0.5, count: frames)
        samples.withUnsafeMutableBytes { bytes in
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: 1, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress))
            withUnsafeMutablePointer(to: &list) {
                processor.process(UnsafeMutableAudioBufferListPointer($0), frames: frames, rate: 100, itemTime: time)
            }
        }
        return samples
    }

    func testProcessorLeavesSoundAloneUntilArmedAndRampsPerSample() {
        let processor = MixProcessor()
        XCTAssertEqual(run(processor, at: 5), [Float](repeating: 0.5, count: 100))
        XCTAssertEqual(processor.lastRenderedTime, 5)
        processor.arm(MixAutomation(points: [.init(time: 10, params: MixParams(gain: 1)),
                                             .init(time: 11, params: MixParams(gain: 0))]))
        let faded = run(processor, at: 10)
        XCTAssertEqual(faded.first, 0.5)
        XCTAssertEqual(faded[50], 0.25, accuracy: 0.01)
        XCTAssertLessThan(faded[99], 0.01)
        processor.arm(nil)
        // One block back to full, then untouched.
        _ = run(processor, at: 11)
        XCTAssertEqual(run(processor, at: 12), [Float](repeating: 0.5, count: 100))
    }

    @MainActor
    func testTheMixerKeepsATapWithAFlatEqualizer() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "MixTests"))
        defaults.removePersistentDomain(forName: "MixTests")
        let item = AVPlayerItem(url: URL(fileURLWithPath: "/dev/null"))
        let mixing = Equalizer(defaults: defaults, mixTaps: { true })
        mixing.prepare(item, song: "next")
        XCTAssertNotNil(mixing.tap(for: item))
        // A flat tap is only for the mixer: the song does not wait for it.
        XCTAssertNil(mixing.bind(item, song: "next"))
        let other = AVPlayerItem(url: URL(fileURLWithPath: "/dev/null"))
        let plain = Equalizer(defaults: defaults)
        plain.prepare(other, song: "next")
        XCTAssertNil(plain.tap(for: other))
    }
}
