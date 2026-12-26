import XCTest
@testable import PrivacyMusic

/// The editor's grid is the song's own: here its beats get 2 % longer from the first to the last.
final class MixGridTests: XCTestCase {
    private func drifting() -> (a: TrackMap, plan: MixPlan2) {
        let summary = MixFixture.summary()!
        var a = summary.a
        var time = 0.0
        a.beats = (0..<128).map { i -> Double in
            defer { time += 0.5 * (1 + 0.02 * Double(i) / 127) }
            return time
        }
        a.bars = stride(from: 0, to: 128, by: 4).map { TrackMap.Bar(start: a.beats[$0], energy: -12, bass: -18, vocal: 0) }
        a.lastSound = time
        var plan = summary.automatic
        plan.aStart = a.bars[16].start
        plan.aEnd = a.bars[24].start
        plan.aRate = 1
        // Echo and cut have no frame to move.
        plan.style = .soft
        return (a, plan)
    }

    func testAPointSnapsToARealBeat() {
        let (a, plan) = drifting()
        XCTAssertEqual(MixGrid.snapped(a.beats[81] + 0.2, a: a, plan: plan), a.beats[81], accuracy: 0.0001)
        var unsure = a
        unsure.beatConfidence = 0.2
        XCTAssertEqual(MixGrid.snapped(a.beats[81] + 0.2, a: unsure, plan: plan), a.beats[81] + 0.2)
    }

    func testTheFrameMovesByTheSongsOwnBar() {
        let (a, plan) = drifting()
        let moved = MixEdit.apply(MixOverride(shift: 1), to: plan, a: a, b: a)
        XCTAssertEqual(moved.aEnd, a.bars[25].start, accuracy: 0.0001)
        XCTAssertEqual(moved.aEnd - plan.aEnd, a.bars[25].start - a.bars[24].start, accuracy: 0.0001)
    }

    func testAChangeForAPlaylistComesBeforeThePairsOwn() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = MixOverrides(file: file)
        let pair = MixOverrides.pair("one", "two")
        store[pair] = MixOverride(bars: 4)
        XCTAssertEqual(store[pair, in: "p"].bars, 4)
        store[pair, in: "p"] = MixOverride(bars: 16)
        store.flush()
        XCTAssertEqual(MixOverrides(file: file)[pair, in: "p"].bars, 16)
        XCTAssertEqual(store[pair, in: nil].bars, 4)
        XCTAssertEqual(store[pair, in: "other"].bars, 4)
        // «Авто» in the playlist stays «Авто», though the pair has a change of its own.
        store[pair, in: "p"] = MixOverride()
        XCTAssertTrue(store[pair, in: "p"].isEmpty)
        store.flush()
        XCTAssertTrue(MixOverrides(file: file)[pair, in: "p"].isEmpty)
        XCTAssertEqual(store[pair].bars, 4)
        // With no change of its own there is nothing to say «Авто» against: the playlist follows the pair again.
        store[pair] = MixOverride()
        store[pair, in: "p"] = MixOverride()
        store[pair] = MixOverride(bars: 8)
        XCTAssertEqual(store[pair, in: "p"].bars, 8)
    }
}
