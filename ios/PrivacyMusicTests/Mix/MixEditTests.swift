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

    func testStyleCanBeChosen() throws {
        let summary = try fixture()
        XCTAssertEqual(apply(MixOverride(style: "soft"), summary).style, .soft)
    }

    func testEditsAreKeptPerPair() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = MixOverrides(file: file)
        let pair = MixOverrides.pair("one", "two")
        store[pair] = MixOverride(style: "echo", bars: 4)
        XCTAssertEqual(MixOverrides(file: file)[pair].style, "echo")
        XCTAssertTrue(MixOverrides(file: file)[MixOverrides.pair("two", "one")].isEmpty)
        store[pair] = MixOverride()
        XCTAssertTrue(MixOverrides(file: file)[pair].isEmpty)
    }
}
