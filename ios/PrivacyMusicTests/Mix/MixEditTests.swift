import XCTest
@testable import PrivacyMusic

final class MixEditTests: XCTestCase {
    private func fixture() throws -> MixSummary { try XCTUnwrap(MixFixture.summary()) }

    private func apply(_ change: MixOverride, _ summary: MixSummary) -> MixPlan2 {
        MixEdit.apply(change, to: summary.automatic, a: summary.a, b: summary.b)
    }

    func testNothingChangedKeepsTheAutomaticPlan() throws {
        let summary = try fixture()
        XCTAssertEqual(apply(MixOverride(), summary), summary.automatic)
    }

    func testLengthAndPlaceMoveWholeBars() throws {
        let summary = try fixture()
        let shorter = apply(MixOverride(bars: 4, shift: -2), summary)
        XCTAssertEqual(shorter.aEnd, summary.automatic.aEnd - 4, accuracy: 0.001)
        XCTAssertEqual(shorter.aEnd - shorter.aStart, 8, accuracy: 0.001)
        XCTAssertEqual(shorter.bars, 4)
        XCTAssertEqual(try XCTUnwrap(shorter.bassSwapAt), shorter.aStart + 4, accuracy: 0.001)
    }

    func testTheFrameCannotLeaveTheSong() throws {
        let summary = try fixture()
        let late = apply(MixOverride(shift: 50), summary)
        XCTAssertLessThanOrEqual(late.aEnd, summary.a.lastSound + 0.001)
    }

    func testADraggedVolumeCurveIsWhatPlays() throws {
        let summary = try fixture()
        var change = MixOverride()
        change.curves["a.volume"] = [.init(x: 0, y: 1), .init(x: 0.5, y: 0.2), .init(x: 1, y: 0)]
        let plan = apply(change, summary)
        let middle = (plan.aStart + plan.aEnd) / 2
        XCTAssertEqual(plan.a.params(at: middle).gain, 0.2, accuracy: 0.02)
        // The other song is left as it was.
        XCTAssertEqual(plan.b, summary.automatic.b)
    }

    func testAMidCurveChangesOnlyTheMids() throws {
        let summary = try fixture()
        var change = MixOverride()
        change.curves["a.mid"] = [.init(x: 0, y: 1), .init(x: 1, y: 0)]
        let plan = apply(change, summary)
        let middle = (plan.aStart + plan.aEnd) / 2
        let edited = plan.a.params(at: middle), automatic = summary.automatic.a.params(at: middle)
        XCTAssertEqual(edited.mid, -12, accuracy: 0.5)
        XCTAssertEqual(edited.gain, automatic.gain, accuracy: 0.02)
        XCTAssertEqual(edited.bass, automatic.bass, accuracy: 0.5)
        XCTAssertEqual(edited.high, 0)
        XCTAssertEqual(plan.b, summary.automatic.b)
    }

    func testEditsMadeBeforeMidAndHighStillRead() throws {
        let old = Data(#"{"shift":0,"effect":"none","curves":{"a.bass":[{"x":0,"y":1},{"x":1,"y":0}]}}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(MixOverride.self, from: old).curves["a.bass"]?.count, 2)
    }

    func testABandsRowSaysWhatItsCurveDoes() {
        func band(_ points: [MixOverride.Point]) -> MixEdit.Band {
            MixEdit.band(MixOverride(curves: ["a.high": points]), .high, span: 16, bar: 2)
        }
        XCTAssertEqual(MixEdit.band(MixOverride(), .high, span: 16, bar: 2), .asIs)
        XCTAssertEqual(band([.init(x: 0, y: 1), .init(x: 1, y: 1)]), .asIs)
        XCTAssertEqual(band([.init(x: 0, y: 1), .init(x: 0.25, y: 1), .init(x: 0.5, y: 0), .init(x: 1, y: 0)]), .dip(3))
        XCTAssertEqual(band([.init(x: 0, y: 1), .init(x: 0.5, y: 0), .init(x: 1, y: 1)]), .custom)
    }

    func testStyleCanBeChosen() throws {
        let summary = try fixture()
        XCTAssertEqual(apply(MixOverride(style: "soft"), summary).style, .soft)
    }

    func testTheVoiceChoiceIsKeptAndOldEditsStillRead() throws {
        let old = Data(#"{"shift":1,"effect":"none","curves":{}}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(MixOverride.self, from: old).voice)
        let new = Data(#"{"shift":0,"effect":"none","curves":{},"voice":"bOnA"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(MixOverride.self, from: new).voice, .bOnA)
        let change = MixOverride(voice: .aOnB)
        XCTAssertFalse(change.isEmpty)
        XCTAssertEqual(try JSONDecoder().decode(MixOverride.self, from: JSONEncoder().encode(change)), change)
    }

    func testEditsAreKeptPerPair() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = MixOverrides(file: file)
        let pair = MixOverrides.pair("one", "two")
        store[pair] = MixOverride(style: "echo", bars: 4)
        store.flush()
        XCTAssertEqual(MixOverrides(file: file)[pair].style, "echo")
        XCTAssertTrue(MixOverrides(file: file)[MixOverrides.pair("two", "one")].isEmpty)
        store[pair] = MixOverride()
        store.flush()
        XCTAssertTrue(MixOverrides(file: file)[pair].isEmpty)
    }
}
