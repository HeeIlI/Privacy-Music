import XCTest
@testable import PrivacyMusic

final class MixFactsTests: XCTestCase {
    private func map(bpm: Double, key: Int?) -> TrackMap {
        TrackMap(duration: 180, firstSound: 0.1, lastSound: 179, beats: [0.5, 1], downbeatPhase: 0, bpm: bpm,
                 beatConfidence: 0.9, downbeatConfidence: 0.8, phraseStarts: [0, 4],
                 sections: [.init(firstBar: 0, barCount: 4, kind: .intro)],
                 bars: [.init(start: 0.5, energy: -12, bass: -18, vocal: -1)], loudness: -11, key: key,
                 vocalsKnown: false, endsWithFade: false)
    }

    func testTheNumbersOfAMap() {
        // A minor shares C major's place on the wheel.
        XCTAssertEqual(MixFacts.read(map(bpm: 121.6, key: 21)), MixFacts.Facts(bpm: 122, camelot: "8A"))
        XCTAssertEqual(MixFacts.read(map(bpm: 100, key: 0)), MixFacts.Facts(bpm: 100, camelot: "8B"))
        XCTAssertEqual(MixFacts.read(map(bpm: 100, key: nil)), MixFacts.Facts(bpm: 100, camelot: nil))
        XCTAssertNil(MixFacts.read(map(bpm: 0, key: 0)))
        XCTAssertNil(MixFacts.read(nil))
    }

    @MainActor func testAMapSavedLaterIsSeen() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = TrackMapStore(folder: folder)
        let facts = MixFacts(store: store)
        await facts.load("song")
        XCTAssertNil(facts.facts(for: "song"))
        store.save(map(bpm: 122, key: 21), for: "song")
        facts.forget("song")
        await facts.load("song")
        XCTAssertEqual(facts.facts(for: "song")?.bpm, 122)
    }

    func testFillingInStopsForHeatSavingBatteryAndATransition() {
        func stop(_ state: WorkState = WorkState(), charging: Bool = false, battery: Float = 0.9,
                  busy: Bool = false) -> String? {
            MixAnalysisQueue.fillStop(state, charging: charging, battery: battery, busy: busy)
        }
        XCTAssertNil(stop())
        var warm = WorkState()
        warm.thermal = .fair
        XCTAssertEqual(stop(warm, charging: true), "hot")
        var low = WorkState()
        low.lowPower = true
        XCTAssertEqual(stop(low), "lowPower")
        var eco = WorkState()
        eco.eco = true
        XCTAssertEqual(stop(eco), "saving")
        XCTAssertEqual(stop(battery: 0.4), "battery")
        XCTAssertNil(stop(charging: true, battery: 0.4))
        XCTAssertEqual(stop(busy: true), "transition")
    }

    func testAStopAsksForNothing() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let queue = MixAnalysisQueue(store: TrackMapStore(folder: folder), models: { false }, read: { _ in
            XCTFail("nothing may be read on a warm phone")
            return nil
        })
        let result = await queue.fill([(key: "a", file: folder)], stop: { "hot" }, pause: 0)
        XCTAssertEqual(result.queued, 1)
        XCTAssertEqual(result.done, 0)
        XCTAssertEqual(result.why, "hot")
    }
}
