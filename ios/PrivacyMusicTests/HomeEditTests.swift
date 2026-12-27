import XCTest
@testable import PrivacyMusic

/// HM6: arranging Home on a draft that is written once.
final class HomeEditTests: XCTestCase {
    private func tile(_ ref: String, large: Bool = false) -> HomeTile { HomeTile(kind: .playlist, ref: ref, large: large) }
    private func draft(_ refs: [String]) -> HomeEditDraft { .defaults(refs.map { tile($0) }) }
    private func refs(_ draft: HomeEditDraft) -> [String] { draft.tiles.map(\.ref) }

    func testTilesMoveForwardAndBack() {
        var d = draft(["a", "b", "c", "d"])
        d.move(tile: tile("a").id, to: 2)
        XCTAssertEqual(refs(d), ["b", "c", "a", "d"])
        d.move(tile: tile("a").id, to: 0)
        XCTAssertEqual(refs(d), ["a", "b", "c", "d"])
        XCTAssertFalse(d.automatic)
    }

    func testStepsStopAtTheEdges() {
        var d = draft(["a", "b", "c", "d"])
        XCTAssertNil(d.destination(tile: tile("a").id, .left, columns: 2))
        XCTAssertNil(d.destination(tile: tile("b").id, .up, columns: 2))
        XCTAssertNil(d.destination(tile: tile("d").id, .right, columns: 2))
        XCTAssertNil(d.destination(tile: tile("c").id, .down, columns: 2))
        d.step(tile: tile("a").id, .left, columns: 2)
        XCTAssertTrue(d.automatic)
        d.step(tile: tile("a").id, .down, columns: 2)
        XCTAssertEqual(refs(d), ["b", "c", "a", "d"])
    }

    func testLimitIsEight() {
        var d = draft((1...8).map(String.init))
        d.pin(tile("9"))
        XCTAssertEqual(d.tiles.count, 8)
        d.remove(tile: tile("1").id)
        d.pin(tile("9"))
        XCTAssertEqual(refs(d).last, "9")
    }

    func testAHiddenSectionComesBackToItsPlace() {
        var d = HomeEditDraft()
        d.setShown("mixes", false)
        XCTAssertFalse(d.visible.contains(.mixes))
        d.move(section: .picks, to: 0)
        d.setShown("mixes", true)
        XCTAssertEqual(d.order.firstIndex(of: .mixes), HomeSection.allCases.firstIndex(of: .mixes))
        XCTAssertEqual(d.order.first, .picks)
        d.step(section: .picks, by: -1)
        XCTAssertEqual(d.order.first, .picks)
    }

    func testTargetOnAGridWithALargeTile() {
        let frames = ["a": CGRect(x: 0, y: 0, width: 100, height: 56), "b": CGRect(x: 108, y: 0, width: 100, height: 56),
                      "big": CGRect(x: 0, y: 64, width: 208, height: 88), "c": CGRect(x: 0, y: 160, width: 100, height: 56)]
        let ids = ["a", "b", "big", "c"]
        XCTAssertEqual(HomeEditDraft.target(for: CGPoint(x: 150, y: 20), ids: ids, frames: frames), 1)
        XCTAssertEqual(HomeEditDraft.target(for: CGPoint(x: 190, y: 100), ids: ids, frames: frames), 2)
        XCTAssertNil(HomeEditDraft.target(for: CGPoint(x: 150, y: 200), ids: ids, frames: frames))
    }

    func testResetAndUndoGiveThePreviousState() {
        let before = HomeEditDraft(tiles: HomeTiles.encode([tile("a", large: true)]), order: "liked,quick",
                                   hidden: "mixes", styles: "recent", automaticTiles: [tile("z")])
        var d = before
        d = .defaults([tile("z")])
        XCTAssertEqual(d.changes(from: before), [HomeTiles.key: "", Customize.sectionsKey: "",
                                                 Customize.hiddenKey: "", HomeTiles.styleKey: ""])
        d = before
        XCTAssertEqual(d.changes(from: before), [:])
    }

    func testSavedInTheOldFormat() throws {
        let start = HomeEditDraft(tiles: "", order: "", hidden: "", styles: "", automaticTiles: [tile("a"), tile("b")])
        XCTAssertEqual(start.changes(from: start), [:])
        var d = start
        d.toggleLarge(tile("b").id)
        d.setList(.recent, true)
        d.setShown(HomeSection.youtube, false)
        let changes = d.changes(from: start)
        let saved = try XCTUnwrap(HomeTiles.decode(changes[HomeTiles.key] ?? ""))
        XCTAssertEqual(saved, [tile("a"), tile("b", large: true)])
        XCTAssertEqual(changes[HomeTiles.styleKey], "recent")
        XCTAssertEqual(changes[Customize.hiddenKey], HomeSection.youtube)
        XCTAssertNil(changes[Customize.sectionsKey])
    }

    @MainActor func testDoneWritesTheKeysOnce() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "HomeEditTests"))
        defaults.removePersistentDomain(forName: "HomeEditTests")
        let session = HomeEditSession.shared
        session.begin(automaticTiles: [tile("a"), tile("b")], defaults: defaults)
        XCTAssertTrue(HomeEditRequest.shared.active)
        session.draft.move(tile: tile("a").id, to: 1)
        XCTAssertNil(defaults.string(forKey: HomeTiles.key))
        session.reset()
        session.restore()
        session.finish(defaults: defaults)
        XCTAssertFalse(HomeEditRequest.shared.active)
        XCTAssertEqual(HomeTiles.decode(defaults.string(forKey: HomeTiles.key) ?? "")?.map(\.ref), ["b", "a"])
        XCTAssertNil(defaults.string(forKey: Customize.sectionsKey))
        defaults.removePersistentDomain(forName: "HomeEditTests")
    }

    func testHomeEdgeDistanceIsIndependentOfRefreshRate() {
        XCTAssertEqual(2 * HomeAutoScroller.step(1.0 / 120), HomeAutoScroller.step(1.0 / 60), accuracy: 0.001)
        XCTAssertEqual(HomeAutoScroller.step(1), 12.5, accuracy: 0.001)
        XCTAssertEqual(HomeAutoScroller.step(-1), 0)
    }
}
