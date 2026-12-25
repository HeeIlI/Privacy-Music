import XCTest
@testable import PrivacyMusic

/// PLAN-ios-mix4 step 10: the rendered bridge, on made-up stems (no models).
final class BridgeRendererTests: XCTestCase {
    private let rate = 44100.0

    private func tone(_ frequency: Double, _ amplitude: Float, seconds: Double = 48) -> [Float] {
        var result = [Float](repeating: 0, count: Int(seconds * rate) * 2)
        for i in 0..<result.count / 2 {
            let value = amplitude * Float(sin(2 * Double.pi * frequency * Double(i) / rate))
            result[i * 2] = value
            result[i * 2 + 1] = value
        }
        return result
    }

    /// Short 2 kHz bursts every `period` seconds from `first`.
    private func clicks(first: Double, period: Double, seconds: Double = 48) -> [Float] {
        var result = [Float](repeating: 0, count: Int(seconds * rate) * 2)
        var time = first.truncatingRemainder(dividingBy: period)
        while time < seconds - 0.02 {
            let start = Int((time * rate).rounded())
            for n in 0..<441 {
                let value = Float(0.5 * sin(2 * Double.pi * 2000 * Double(n) / rate) * exp(-Double(n) / 100))
                result[(start + n) * 2] = value
                result[(start + n) * 2 + 1] = value
            }
            time += period
        }
        return result
    }

    private func silence(_ seconds: Double = 48) -> [Float] { [Float](repeating: 0, count: Int(seconds * rate) * 2) }

    private func beats(_ first: Double, _ period: Double, _ count: Int) -> [Double] {
        (0..<count).map { first + Double($0) * period }
    }

    private func plan(_ style: MixStyle4, voiceA: Float = 0, voiceB: Float = 0, gain: Float = 0) -> MixPlan4 {
        var plan = MixPlan4(style: style, aStart: 10, aEnd: 26, bEntry: 4, gainDb: gain, bar: 2, barB: 2,
                            mapOut: beats(10, 0.5, 33), mapIn: beats(4, 0.5, 33), voiceA: voiceA, voiceB: voiceB,
                            score: 1, diff: 0, reason: "test", bFrom: 4, bDrop: 4)
        switch style {
        case .mashupWords:
            plan.bEntry = 20
            plan.bDrop = 20
        case .mashupMusic:
            plan.bEntry = 20
            plan.bDrop = 20
            plan.mapOut = beats(4, 0.5, 33)
            plan.mapIn = beats(10, 0.5, 33)
        case .acapella:
            plan.aEnd = 18
            plan.barB = 1.8
            plan.mapOut = beats(4, 0.45, 17)
            plan.mapIn = beats(10, 0.5, 17)
        case .soft:
            plan.aEnd = 16
            plan.mapOut = []
            plan.mapIn = []
        case .beatMix, .voiceOverBeat:
            break
        }
        return plan
    }

    /// RMS of each block of `seconds`, in dB.
    private func levels(_ samples: [Float], _ seconds: Double = 0.01) -> [Float] {
        let block = Int(seconds * rate) * 2
        return stride(from: 0, to: samples.count - block + 1, by: block).map { start in
            var sum: Float = 0
            for i in start..<start + block { sum += samples[i] * samples[i] }
            return 10 * log10(max(1e-12, sum / Float(block)))
        }
    }

    private func longest(_ flags: [Bool]) -> Int {
        var best = 0, run = 0
        for flag in flags {
            run = flag ? run + 1 : 0
            best = max(best, run)
        }
        return best
    }

    private func stems(voice: [Float], music: [Float]) -> Stems { Stems(voice: voice, music: music, start: 0) }

    func testNeverTwoVoicesAtOnce() throws {
        let a = stems(voice: tone(440, 0.2), music: tone(220, 0.2))
        let sung = stems(voice: tone(660, 0.2), music: tone(330, 0.2))
        let bare = stems(voice: silence(), music: tone(330, 0.2))
        let cases: [(MixPlan4, Stems)] = [
            (plan(.mashupWords, voiceB: 1), sung), (plan(.mashupMusic, voiceA: 1), sung),
            (plan(.voiceOverBeat, voiceA: 1), sung), (plan(.beatMix, voiceA: 0.5, voiceB: 0.5), sung),
            (plan(.beatMix, voiceA: 1), bare), (plan(.acapella, voiceA: 1), sung),
        ]
        for (plan, b) in cases {
            let out = try XCTUnwrap(BridgeRenderer.mix(plan: plan, a: a, b: b))
            let one = levels(out.aVoice), two = levels(out.bVoice)
            XCTAssertLessThanOrEqual(longest(zip(one, two).map { $0 > -30 && $1 > -30 }), 5, plan.style.rawValue)
        }
    }

    func testTheJointsAreTheSongsThemselves() throws {
        let a = stems(voice: tone(440, 0.2), music: tone(220, 0.2))
        let b = stems(voice: tone(660, 0.2), music: tone(330, 0.2))
        for style in [MixStyle4.mashupWords, .mashupMusic, .voiceOverBeat, .beatMix, .acapella, .soft] {
            let out = try XCTUnwrap(BridgeRenderer.mix(plan: plan(style, voiceA: 1, voiceB: 1, gain: -4), a: a, b: b))
            let count = out.samples.count
            let from = Int((out.aFrom * rate).rounded()) * 2
            let to = Int((out.bTo * rate).rounded()) * 2
            for i in 0..<BridgeRenderer.joint * 2 {
                XCTAssertEqual(out.samples[i], a.voice[from + i] + a.music[from + i], accuracy: 0.003, style.rawValue)
                let back = BridgeRenderer.joint * 2 - i
                XCTAssertEqual(out.samples[count - back], b.voice[to - back] + b.music[to - back], accuracy: 0.003,
                               style.rawValue)
            }
        }
    }

    func testBeatMixKeepsTheBeatsTogether() throws {
        var mix = plan(.beatMix)
        mix.mapIn = beats(4, 60 / 123, 33)
        let a = stems(voice: silence(), music: silence())
        let b = stems(voice: silence(), music: clicks(first: 4, period: 60 / 123))
        let out = try XCTUnwrap(BridgeRenderer.mix(plan: mix, a: a, b: b))
        var apart: [Double] = []
        for beat in beats(14.5, 0.5, 22) {
            let centre = Int(((beat - out.aFrom) * rate).rounded())
            let reach = Int(0.05 * rate)
            var first = centre - reach
            var top: Float = 0
            for i in (centre - reach)..<(centre + reach) { top = max(top, abs(out.samples[i * 2])) }
            while first < centre + reach && abs(out.samples[first * 2]) < top / 2 { first += 1 }
            apart.append(abs(Double(first - centre) / rate))
        }
        apart.sort()
        XCTAssertLessThanOrEqual(apart[apart.count / 2], 0.005)
        XCTAssertLessThanOrEqual(apart[apart.count - 1], 0.010)
    }

    func testLoudSongsStayUnderTheCeilingWithoutHoles() throws {
        let a = stems(voice: tone(440, 0.4), music: tone(220, 0.4))
        let b = stems(voice: silence(), music: tone(330, 0.7))
        let out = try XCTUnwrap(BridgeRenderer.mix(plan: plan(.beatMix, voiceA: 0.5, gain: 4), a: a, b: b))
        let inner = out.samples[BridgeRenderer.joint * 4..<out.samples.count - BridgeRenderer.joint * 4]
        XCTAssertLessThanOrEqual(inner.map { abs($0) }.max() ?? 1, 0.8913)
        let seconds = levels(out.samples, 1)
        let body = seconds.sorted()[seconds.count / 2]
        XCTAssertGreaterThanOrEqual(seconds.min() ?? -99, body - 6)
    }

    func testMashupWordsCutsToTheDrop() throws {
        let a = stems(voice: tone(440, 0.2), music: tone(220, 0.2))
        let b = stems(voice: tone(660, 0.2), music: tone(330, 0.3))
        let out = try XCTUnwrap(BridgeRenderer.mix(plan: plan(.mashupWords, voiceB: 1), a: a, b: b))
        let one = levels(out.aVoice)
        let start = Int((10 - out.aFrom) * 100)
        XCTAssertGreaterThan(one[start - 40], -30)
        XCTAssertLessThan(one[(start + 52)...].max() ?? 0, -50)
        // From the drop it is B and nothing else.
        let drop = Int(((26 - out.aFrom) * rate).rounded())
        for i in stride(from: drop + 2000, to: out.samples.count / 2, by: 7) {
            let place = Int(((20 - 26 + out.aFrom) * rate).rounded()) + i
            XCTAssertEqual(out.samples[i * 2], b.voice[place * 2] + b.music[place * 2], accuracy: 0.003)
        }
        let blocks = levels(out.samples, 1.0 / 10)
        let cut = Int((26 - out.aFrom) * 10)
        XCTAssertGreaterThanOrEqual(blocks[cut + 1], blocks[cut - 3])
    }

    func testSoftHasOneBassAtATime() throws {
        let a = stems(voice: silence(), music: tone(60, 0.3))
        let b = stems(voice: silence(), music: tone(90, 0.3))
        let out = try XCTUnwrap(BridgeRenderer.mix(plan: plan(.soft), a: a, b: b))
        let block = Int(0.1 * rate)
        func strength(_ frequency: Double, _ start: Int) -> Double {
            var re = 0.0, im = 0.0
            for n in 0..<block {
                let value = Double(out.samples[(start + n) * 2])
                re += value * cos(2 * Double.pi * frequency * Double(n) / rate)
                im += value * sin(2 * Double.pi * frequency * Double(n) / rate)
            }
            return 20 * log10(max(1e-9, 2 * (re * re + im * im).squareRoot() / Double(block)))
        }
        let both = stride(from: 0, to: out.samples.count / 2 - block, by: block)
            .map { strength(60, $0) > -20 && strength(90, $0) > -20 }
        XCTAssertLessThanOrEqual(longest(both), 5)
    }

    func testTheLimiterHoldsPeaks() {
        var samples = tone(100, 1.4, seconds: 2)
        BridgeRenderer.limit(&samples)
        XCTAssertLessThanOrEqual(samples.map { abs($0) }.max() ?? 1, 0.8913)
        XCTAssertGreaterThan(samples.map { abs($0) }.max() ?? 0, 0.8)
    }
}
