import XCTest
@testable import PrivacyMusic

/// PLAN-ios-mix2 T: synthetic pairs, analysed, planned, rendered and measured. Numbers: grep "MIXREPORT".
final class MixAcceptanceTests: XCTestCase {
    private typealias Pair = (name: String, a: SynthSong, b: SynthSong, style: MixStyle?)

    private var pairs: [Pair] {
        let full: [(SynthSong.Part, Int)] = [(.intro, 4), (.verse, 8), (.chorus, 8), (.outro, 8)]
        let entry: [(SynthSong.Part, Int)] = [(.intro, 8), (.verse, 8), (.chorus, 8), (.outro, 4)]
        func song(_ bpm: Double = 120, parts: [(SynthSong.Part, Int)], key: Int = 0) -> SynthSong {
            SynthSong(bpm: bpm, parts: parts, key: key)
        }
        let a = song(parts: full), b = song(parts: entry)
        var fading = a
        fading.ending = .fade
        var silent = a
        silent.silenceAfter = 6
        let loud = a
        var quiet = b
        quiet.gain = 0.45
        var swung = a
        swung.swing = 0.1
        var pad = song(parts: [(.intro, 16)])
        pad.drums = false
        var noisy = a, noisyEntry = b
        noisy.noise = 0.03
        noisyEntry.noise = 0.03
        var pairs: [Pair] = [
            ("classic", a, b, nil),
            ("tempo3", song(124, parts: full), b, nil),
            ("tempo5", song(126, parts: full), b, nil),
            ("tempo8", song(128, parts: full), song(118, parts: entry), nil),
            ("far", song(100, parts: full), song(140, parts: entry), nil),
            ("double", song(85, parts: full), song(170, parts: entry), nil),
            ("noOutro", song(parts: [(.intro, 4), (.verse, 8), (.chorus, 16)]), song(parts: [(.intro, 4), (.chorus, 16)]), nil),
            ("fade", fading, b, nil),
            ("noIntro", a, song(parts: [(.verse, 16), (.chorus, 8)]), nil),
            ("voices", song(parts: [(.intro, 4), (.verse, 16)]), song(parts: [(.verse, 16)]), nil),
            ("keys", a, song(parts: entry, key: 6), nil),
            ("long", song(128, parts: [(.intro, 16), (.chorus, 16), (.outro, 16)]),
             song(128, parts: [(.intro, 16), (.chorus, 16)]), nil),
            ("silence", silent, b, nil),
            ("loudness", loud, quiet, nil),
            ("noisy", noisy, noisyEntry, nil),
            ("swing", swung, b, nil),
            ("ambientA", pad, b, nil),
            ("ambientB", a, pad, nil),
        ]
        var shaky = a
        shaky.jitter = 0.015
        var speeding = a
        // (+4 % on these 112 beats leaves the ends only 1.4 % from the mean, under the planner's 1.5 %.)
        speeding.ramp = 0.06
        var rock = song(100, parts: full), rockEntry = song(100, parts: entry)
        rock.backbeat = true
        rockEntry.backbeat = true
        // PLAN-ios-mix3: the pairs where the beats drifted apart, and pop with a backbeat.
        pairs += [
            ("t128to126", song(128, parts: full), song(126, parts: entry), nil),
            ("t124to128", song(124, parts: full), song(128, parts: entry), nil),
            ("jitter", shaky, b, nil),
            ("ramp", speeding, b, nil),
            ("backbeat", rock, rockEntry, nil),
        ]
        for style in [MixStyle.rise, .echo, .cut, .filterDown, .soft] { pairs.append(("classic", a, b, style)) }
        return pairs
    }

    /// The map as the phone would make it; the classifier does not know synthetic voices, so the truth stands in.
    private func analyse(_ song: SynthSong) throws -> (samples: [Float], map: TrackMap, truth: SynthSong.Truth) {
        let (samples, truth) = song.make()
        var features = AudioFeatures.of(mono: samples)
        let bar = 240 / song.bpm
        features.voice = stride(from: 0, to: truth.end, by: 0.75).map { start in
            let voiced = truth.voicedBars.contains(Int((start + 0.75) / bar))
            return VoiceWindow(start: start, end: start + 1.5, confidence: voiced ? 0.9 : 0)
        }
        return (samples, try XCTUnwrap(TrackAnalyzer.map(features)), truth)
    }

    func testEveryPairSoundsAsATransition() throws {
        for pair in pairs {
            let a = try analyse(pair.a), b = try analyse(pair.b)
            let plan = try XCTUnwrap(MixPlanner.plan(a: a.map, b: b.map, style: pair.style))
            let render = MixRender.make(a: a.samples, b: b.samples, plan: plan)
            let usualA = MixMetrics.typical(MixMetrics.levels(a.samples))
            let usualB = MixMetrics.typical(MixMetrics.levels(b.samples))
            let overlap = MixMetrics.overlap(render, from: plan.aStart - 1, to: plan.aEnd + 4, usualA: usualA, usualB: usualB)
            let hole = MixMetrics.hole(render, from: plan.aStart, to: plan.aEnd + 1, usualA: usualA, usualB: usualB)
            let dip = MixMetrics.dip(render, from: plan.aStart - 2, to: plan.aEnd + 4)
            let peak = MixMetrics.peak(render.mix)
            let basses = MixMetrics.twoBasses(render, from: plan.aStart, to: plan.aEnd)
            let name = "\(pair.name)-\(pair.style?.rawValue ?? "auto")"
            print("MIXREPORT \(name): \(plan.style.rawValue) bars \(plan.bars) conf \(plan.confidence) "
                  + "aEnd \(plan.aEnd) bEntry \(plan.bEntry) overlap \(overlap) hole \(hole) dip \(dip) peak \(peak) basses \(basses)")

            let barLength = 240 / pair.a.bpm
            if plan.style == .echo || plan.style == .cut {
                XCTAssertLessThanOrEqual(hole, 0.1, "M1 \(name)")
            } else if plan.reason != "safe" {
                XCTAssertGreaterThanOrEqual(overlap, (plan.style == .rise ? 1 : 2) * barLength - 0.3, "M1 \(name)")
                XCTAssertLessThanOrEqual(basses, 60 / pair.a.bpm + 0.1, "M5 \(name)")
            }
            // M7: the last chorus is heard whole before anything goes over it or takes its place.
            var bar = 0, chorusEnd = 0.0
            for (part, count) in pair.a.parts {
                bar += count
                if part == .chorus { chorusEnd = bar < a.truth.downbeats.count ? a.truth.downbeats[bar] : a.truth.end }
            }
            if plan.reason != "safe" && chorusEnd > 0 {
                let leaves = plan.style == .echo || plan.style == .cut ? plan.aEnd : plan.aStart
                XCTAssertGreaterThanOrEqual(leaves, chorusEnd - 0.1, "M7 \(name)")
            }
            XCTAssertLessThanOrEqual(dip, 10, "M2 \(name)")
            XCTAssertLessThanOrEqual(peak, -0.5, "M4 \(name)")
            // M6: on a true downbeat of each song.
            if plan.reason != "safe" {
                XCTAssertLessThanOrEqual(a.truth.downbeats.map { abs($0 - plan.aEnd) }.min().map { min($0, abs(a.truth.end - plan.aEnd)) } ?? 1,
                                         0.02, "M6 aEnd \(name)")
                XCTAssertLessThanOrEqual(b.truth.downbeats.map { abs($0 - plan.bEntry) }.min() ?? 1, 0.02, "M6 bEntry \(name)")
            }
            // M3: where two beats sound together they are one beat.
            if plan.style == .beatMix || plan.style == .rise {
                let under = a.truth.beats.map { plan.aStart + ($0 - plan.aStart) / plan.aRate }
                let over = b.truth.beats.map { plan.bStart + ($0 - plan.bEntry) / plan.bRate }
                func inside(_ times: [Double]) -> [Double] {
                    times.filter { $0 >= plan.aStart - 0.05 && $0 <= plan.aEnd - 0.05 }
                }
                // At half and double tempo every second beat of the faster song has none to meet: the slower
                // song's beats are held against the faster one's.
                let one = inside(under), two = inside(over)
                let few = two.count <= one.count ? two : one, many = two.count <= one.count ? one : two
                let apart = few.map { beat in many.map { abs($0 - beat) }.min() ?? 1 }.sorted()
                let median = apart.isEmpty ? 1 : apart[apart.count / 2], worst = apart.last ?? 1
                print(String(format: "MIXBEAT %@ median %.1f ms, max %.1f ms", name, median * 1000, worst * 1000))
                XCTAssertLessThanOrEqual(median, 0.015, "M3 median \(name)")
                XCTAssertLessThanOrEqual(worst, 0.030, "M3 max \(name)")
            }
            if pair.name == "ramp" { XCTAssertFalse(plan.style == .beatMix || plan.style == .rise, "M3 \(name)") }
            if pair.name == "backbeat" {
                // The downbeat of this one is found surely; the short mix for an unsure one is in MixPlannerTests.
                XCTAssertEqual(plan.style, .beatMix, "\(name)")
            }
            // M10: without a beat nothing is promised beyond the safe overlap.
            if pair.name.hasPrefix("ambient") { XCTAssertEqual(plan.reason, "safe", "M10 \(name)") }
        }
    }
}
