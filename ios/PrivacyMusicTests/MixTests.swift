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

final class MixResetTests: XCTestCase {
    func testAnOldMixerChoiceIsDroppedOnceOnly() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "MixReset"))
        defaults.removePersistentDomain(forName: "MixReset")
        defaults.set(true, forKey: MixSettings.onKey)
        MixSettings.switchOldOff(defaults)
        XCTAssertNil(defaults.object(forKey: MixSettings.onKey))
        // Switched on again by the person: it stays.
        defaults.set(true, forKey: MixSettings.onKey)
        MixSettings.switchOldOff(defaults)
        XCTAssertTrue(defaults.bool(forKey: MixSettings.onKey))
        defaults.removePersistentDomain(forName: "MixReset")
    }
}

final class MixChooserTests: XCTestCase {
    private func zone(end: Bool, level: Float = -14, fade: Double = 0, abrupt: Bool = false, confidence: Float = 0,
                      voice: [ClosedRange<Double>]? = []) -> MixZone {
        MixZone(firstSound: end ? 155 : 0.5, lastSound: end ? 200 : 30, level: level, fade: fade,
                abruptStart: abrupt, abruptEnd: abrupt, period: confidence > 0 ? 0.5 : 0, beat: end ? 160 : 0.5,
                confidence: confidence, voice: voice)
    }

    private func style(_ a: MixZone, _ b: MixZone, recent: [MixStyle] = []) -> MixStyle {
        MixChooser.choose(a: a, b: b, length: 200, seconds: 6, recent: recent).style
    }

    func testEffectsNeedWhatTheyClaim() {
        XCTAssertEqual(style(zone(end: true, confidence: 0.9), zone(end: false, confidence: 0.9)), .beatMix)
        XCTAssertEqual(style(zone(end: true, abrupt: true, confidence: 0.82),
                             zone(end: false, abrupt: true, confidence: 0.6)), .filterDown)
        XCTAssertEqual(style(zone(end: true, level: -20, confidence: 0.6), zone(end: false, level: -12)), .rise)
        XCTAssertEqual(style(zone(end: true, confidence: 0.6), zone(end: false, level: -22)), .echo)
        XCTAssertEqual(style(zone(end: true, fade: 5), zone(end: false)), .soft)
    }

    func testSingingOrDoubtLeavesThePlainOverlap() {
        let b = zone(end: false, confidence: 0.9)
        XCTAssertEqual(style(zone(end: true, confidence: 0.9, voice: [180...199]), b), .soft)
        XCTAssertEqual(style(zone(end: true, confidence: 0.9, voice: nil), b), .soft)
    }

    func testAStyleIsNotRepeatedThreeTimes() {
        XCTAssertNotEqual(style(zone(end: true, confidence: 0.9), zone(end: false, confidence: 0.9),
                                recent: [.beatMix, .beatMix]), .beatMix)
    }

    func testEveryPlanStartsInsideTheSongAndEndsNeutralForTheComingOne() {
        for level in [Float(-22), -14, -8] {
            for confidence in [Float(0), 0.6, 0.9] {
                let plan = MixChooser.choose(a: zone(end: true, confidence: confidence),
                                             b: zone(end: false, level: level, confidence: confidence),
                                             length: 200, seconds: 6, recent: [])
                XCTAssertLessThanOrEqual(plan.begin, plan.start)
                XCTAssertLessThanOrEqual(plan.start + plan.tail, 200.2)
                XCTAssertEqual(plan.b.params(at: plan.bEntry + 60), .neutral)
            }
        }
    }

    func testClicksGiveTheirTempo() {
        // 120 beats a minute: a click every half second.
        var energy = [Float](repeating: 0.001, count: 3000)
        for i in stride(from: 20, to: 3000, by: 50) { energy[i] = 0.5 }
        let found = MixAnalysis.beats(energy: energy, bass: energy)
        XCTAssertEqual(found.period, 0.5, accuracy: 0.005)
        XCTAssertEqual(found.phase.truncatingRemainder(dividingBy: 0.5), 0.2, accuracy: 0.02)
        XCTAssertGreaterThan(found.confidence, 0.8)
        XCTAssertEqual(MixAnalysis.beats(energy: [Float](repeating: 0.2, count: 3000),
                                         bass: [Float](repeating: 0.1, count: 3000)).confidence, 0)
    }
}
