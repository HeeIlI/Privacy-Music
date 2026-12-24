import XCTest
@testable import PrivacyMusic

/// Many kinds of songs through the whole way, sound to plan. Which style wins is not asked here; what every plan has
/// to keep is, and above all: two beats are only laid over each other when they are one beat (by the song's truth,
/// not by what the analysis found). Each line goes to the CI log (grep "MIXSWEEP").
final class MixSweepTests: XCTestCase {
    private typealias Heard = (map: TrackMap, truth: SynthSong.Truth)
    private let full: [(SynthSong.Part, Int)] = [(.intro, 4), (.verse, 8), (.chorus, 8), (.outro, 8)]
    private let entry: [(SynthSong.Part, Int)] = [(.intro, 8), (.verse, 8), (.chorus, 8), (.outro, 4)]

    private func hear(_ song: SynthSong) throws -> Heard {
        let (samples, truth) = song.make()
        var features = AudioFeatures.of(mono: samples)
        let bar = 240 / song.bpm
        features.voice = stride(from: 0, to: truth.end, by: 0.75).map { start in
            let voiced = truth.voicedBars.contains(Int((start + 0.75) / bar))
            return VoiceWindow(start: start, end: start + 1.5, confidence: voiced ? 0.9 : 0)
        }
        return (try XCTUnwrap(TrackAnalyzer.map(features)), truth)
    }

    private func check(_ name: String, _ a: Heard, _ b: Heard) throws {
        let plan = try XCTUnwrap(MixPlanner.plan(a: a.map, b: b.map), name)
        print("MIXSWEEP \(name): \(plan.style.rawValue) bars \(plan.bars) why \(plan.reason) rates \(plan.aRate) "
              + "\(plan.bRate) tempo \(a.map.exitTempo) \(b.map.entryTempo) \(plan.parts)")
        XCTAssertGreaterThanOrEqual(plan.aStart, 0, name)
        XCTAssertLessThan(plan.aStart, plan.aEnd + 0.001, name)
        XCTAssertLessThanOrEqual(plan.aEnd, a.map.lastSound + 1, name)
        // The song that leaves is not cut short by more than its quiet tail.
        XCTAssertGreaterThan(plan.aEnd, a.map.lastSound * 0.6, name)
        XCTAssertGreaterThanOrEqual(plan.bEntry, 0, name)
        XCTAssertLessThan(plan.bEntry, b.map.duration * 0.8, name)
        XCTAssertEqual(plan.aRate, 1, accuracy: 0.06, name)
        XCTAssertEqual(plan.bRate, 1, accuracy: 0.06, name)
        XCTAssertLessThanOrEqual(plan.bGainDb, 2, name)
        XCTAssertGreaterThanOrEqual(plan.bGainDb, -9, name)
        guard plan.style == .beatMix || plan.style == .rise else { return }
        func clock(_ times: [Double], _ from: Double, _ rate: Double) -> [Double] {
            times.map { plan.aStart + ($0 - from) / rate }.filter { $0 >= plan.aStart - 0.03 && $0 <= plan.aEnd - 0.05 }
        }
        let one = clock(a.truth.beats, plan.aStart, plan.aRate), two = clock(b.truth.beats, plan.bEntry, plan.bRate)
        let few = one.count <= two.count ? one : two, many = one.count <= two.count ? two : one
        let apart = few.map { beat in many.map { abs($0 - beat) }.min() ?? 1 }.sorted()
        XCTAssertFalse(apart.isEmpty, name)
        guard !apart.isEmpty else { return }
        XCTAssertLessThanOrEqual(apart[apart.count / 2], 0.015, "median \(name)")
        // The same bound the planner holds its own beats to.
        XCTAssertLessThanOrEqual(apart[apart.count - 1], 0.045, "max \(name)")
    }

    private func song(_ bpm: Double, _ parts: [(SynthSong.Part, Int)], _ change: (inout SynthSong) -> Void = { _ in })
        -> SynthSong {
        var song = SynthSong(bpm: bpm, parts: parts)
        change(&song)
        return song
    }

    /// From slow to very fast, each into itself and into a neighbour.
    func testTempos() throws {
        for (one, two) in [(70.0, 72.0), (85, 88), (95, 92), (110, 112), (128, 124), (140, 140), (174, 170)] {
            try check("\(Int(one))to\(Int(two))", try hear(song(one, full)), try hear(song(two, entry)))
        }
    }

    func testHalfAndDoubleTempo() throws {
        for (one, two) in [(70.0, 140.0), (140, 70), (87, 174), (174, 87)] {
            try check("\(Int(one))to\(Int(two))", try hear(song(one, full)), try hear(song(two, entry)))
        }
    }

    /// Swing, a backbeat, a shaky and a drifting tempo, noise.
    func testHardRhythms() throws {
        let calm = try hear(song(100, entry))
        let changes: [(String, (inout SynthSong) -> Void)] = [
            ("swing", { $0.swing = 0.16 }), ("backbeat", { $0.backbeat = true }), ("jitter", { $0.jitter = 0.03 }),
            ("drift", { $0.ramp = 0.08 }), ("slowing", { $0.ramp = -0.08 }), ("noise", { $0.noise = 0.08 }),
        ]
        for (name, change) in changes {
            let hard = try hear(song(100, full, change))
            try check("\(name)-out", hard, calm)
            try check("\(name)-in", calm, try hear(song(100, entry, change)))
        }
    }

    /// Quiet and beatless intros, short songs, voice against voice, very different loudness.
    func testShapes() throws {
        let plain = try hear(song(120, full)), coming = try hear(song(120, entry))
        try check("quietIntro", plain, try hear(song(120, [(.intro, 24), (.chorus, 8)]) { $0.gain = 0.3 }))
        try check("short", try hear(song(120, [(.verse, 8)])), try hear(song(120, [(.chorus, 8)])))
        try check("tiny", try hear(song(120, [(.verse, 3)])), coming)
        try check("voices", try hear(song(120, [(.verse, 24)])), try hear(song(120, [(.verse, 24)])))
        try check("louder", try hear(song(120, full) { $0.gain = 0.25 }), coming)
        try check("quieter", plain, try hear(song(120, entry) { $0.gain = 0.2 }))
        try check("noDrums", try hear(song(120, full) { $0.drums = false }), coming)
        try check("longTail", try hear(song(120, full) { $0.silenceAfter = 12 }), coming)
    }
}
