import AVFoundation
import XCTest
@testable import PrivacyMusic

final class MixTests: XCTestCase {
    private func eligible(sameAlbum: Bool = false, length: Double = 200, position: Double = 10,
                          external: Bool = false, repeatOne: Bool = false, canMix: Bool = true) -> Bool {
        MixSettings.eligible(sameAlbum: sameAlbum, externalRoute: external, repeatOne: repeatOne, canMix: canMix,
                             length: length, position: position)
    }

    func testSongsOverlapOnlyWhenNothingSpeaksAgainstIt() {
        XCTAssertTrue(eligible())
        XCTAssertFalse(eligible(sameAlbum: true))
        XCTAssertFalse(eligible(length: 11))
        XCTAssertFalse(eligible(length: .nan))
        XCTAssertFalse(eligible(position: 193))
        XCTAssertFalse(eligible(external: true))
        XCTAssertFalse(eligible(repeatOne: true))
        XCTAssertFalse(eligible(canMix: false))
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
    /// A flat equalizer means no tap, until a transition ahead asks for one.
    /// With the mix off and a flat equalizer no song gets a tap (the phone does no extra work); with the mix on
    /// it is there from the song's start.
    func testTapOnlyWithTheMixOnOrAnEqualizer() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "MixTests"))
        defaults.removePersistentDomain(forName: "MixTests")
        let before = UserDefaults.standard.object(forKey: MixSettings.onKey)
        defer { UserDefaults.standard.set(before, forKey: MixSettings.onKey) }
        let url = URL(fileURLWithPath: "/dev/null")
        let equalizer = Equalizer(defaults: defaults)

        UserDefaults.standard.set(false, forKey: MixSettings.onKey)
        let waiting = AVPlayerItem(url: url), playing = AVPlayerItem(url: url)
        equalizer.prepare(waiting, song: "next")
        XCTAssertNil(equalizer.bind(playing, song: "now"))
        XCTAssertNil(equalizer.tap(for: waiting))
        XCTAssertNil(equalizer.tap(for: playing))

        // As a launch argument gives it: a string.
        UserDefaults.standard.set("YES", forKey: MixSettings.onKey)
        XCTAssertTrue(MixSettings.on)
        let mixed = AVPlayerItem(url: url)
        _ = equalizer.bind(mixed, song: "mixed")
        XCTAssertNotNil(equalizer.tap(for: mixed))
    }
}

final class MixResetTests: XCTestCase {
    func testAnOldMixerChoiceIsDroppedOnceOnly() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "MixReset"))
        defaults.removePersistentDomain(forName: "MixReset")
        defaults.set(true, forKey: MixSettings.onKey)
        // The earlier one-time switch-off has already run on this phone: it does not count.
        defaults.set(true, forKey: "phone.mix.reset073")
        MixSettings.switchOldOff(defaults)
        XCTAssertNil(defaults.object(forKey: MixSettings.onKey))
        // Switched on again by the person: it stays.
        defaults.set(true, forKey: MixSettings.onKey)
        MixSettings.switchOldOff(defaults)
        XCTAssertTrue(defaults.bool(forKey: MixSettings.onKey))
        defaults.removePersistentDomain(forName: "MixReset")
    }
}
