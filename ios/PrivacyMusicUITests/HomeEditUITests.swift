import XCTest

/// HM6: Home arranged in place — entering, dragging a tile and a section, "Done", "As it was" and "Undo".
/// The frames HM-edit, HM-actions and HM-new-tile are compared with the boards.
final class HomeEditUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    private func launch(_ size: String = "UICTContentSizeCategoryL", wobble: Bool = false, extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", "YES", "-ui_lang", "uk",
                                "-uiTestPlayer", "-uiTestSeed",
                                "-UIPreferredContentSizeCategoryName", size] + extra
        if !wobble { app.launchArguments.append("-PMNoWobble") }
        app.launch()
        XCTAssertTrue(app.buttons["tab.0"].firstMatch.waitForExistence(timeout: 20))
    }

    private func snapshot(_ name: String) {
        Thread.sleep(forTimeInterval: 0.8)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// Settings → Home → "Change Home": the page is at its top, so the tiles are in view.
    private func enter() {
        app.navigationBars.buttons["Налаштування"].firstMatch.tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "стартова вкладка")).firstMatch
        for _ in 0..<3 where !(row.waitForExistence(timeout: 3) && row.isHittable) { app.swipeUp() }
        row.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Змінити Головну")).firstMatch.tap()
        XCTAssertTrue(element("home.edit.done").waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
    }

    private func reset() {
        element("home.edit.reset").tap()
        element("home.edit.done").tap()
    }

    /// The shown tiles from top left to bottom right.
    private func tiles() -> [XCUIElement] {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "home.tile."))
            .allElementsBoundByIndex
    }

    private func drag(_ from: XCUIElement, to: XCUIElement) {
        from.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: to.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        Thread.sleep(forTimeInterval: 1)
    }

    func testDraggingTilesAndSectionsIsKept() throws {
        launch()
        enter()
        reset()
        enter()
        snapshot("HM-edit")
        let before = tiles().map(\.identifier)
        XCTAssertGreaterThanOrEqual(before.count, 3)
        guard before.count >= 3 else { return }
        drag(element(before[0]), to: element(before[2]))
        snapshot("HM-drag-tile")
        let card = app.staticTexts["home.section.mixes"].firstMatch
        let below = app.staticTexts["home.section.picks"].firstMatch
        for _ in 0..<2 where !below.isHittable { app.swipeUp() }
        drag(below, to: card)
        snapshot("HM-drag-section")
        element("home.edit.done").tap()
        XCTAssertTrue(app.buttons["tab.0"].firstMatch.isHittable)
        app.terminate()
        launch()
        enter()
        let after = tiles().map(\.identifier)
        XCTAssertEqual(after.firstIndex(of: before[0]), 2)
        XCTAssertLessThan(below.frame.minY, card.frame.minY)
        element("home.edit.reset").tap()
        XCTAssertEqual(tiles().map(\.identifier), before)
        app.buttons["Повернути"].firstMatch.tap()
        XCTAssertEqual(tiles().map(\.identifier), after)
        reset()
    }

    func testSheetsAndLargeText() {
        for (size, mark) in [("UICTContentSizeCategoryL", ""), ("UICTContentSizeCategoryXL", "-xl")] {
            for theme in ["sapfir", "perly"] {
                launch(size, extra: ["-phone.themeID", theme])
                enter()
                snapshot("HM-edit-\(theme)\(mark)")
                if let first = tiles().first {
                    first.tap()
                    XCTAssertTrue(app.buttons["Прибрати з Головної"].waitForExistence(timeout: 5))
                    snapshot("HM-actions-\(theme)\(mark)")
                    app.buttons["Закрити"].firstMatch.tap()
                }
                element("home.add").tap()
                snapshot("HM-new-tile-\(theme)\(mark)")
                app.buttons["Закрити"].firstMatch.tap()
                element("home.edit.done").tap()
                app.terminate()
            }
        }
    }

    /// PerfHomeEdit: the arranged page scrolls with its tiles trembling. The numbers land in the test log and go
    /// into the hand-off report; a simulator has no real GPU budget, so no threshold is asserted.
    func testEditModeScrollHitches() {
        launch(wobble: true)
        enter()
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        measure(metrics: [XCTOSSignpostMetric.scrollingAndDecelerationMetric], options: options) {
            app.swipeUp(velocity: .fast)
            app.swipeDown(velocity: .fast)
        }
        element("home.edit.done").tap()
    }

    /// The long press on a tile offers the mode first; the tabs hold still inside it.
    func testFromATileMenu() {
        launch()
        let tile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Вподобані"))
        XCTAssertTrue(tile.firstMatch.waitForExistence(timeout: 8))
        guard let shown = tile.allElementsBoundByIndex.first(where: { $0.isHittable }) else {
            XCTFail("Немає плитки «Вподобані»")
            return
        }
        shown.press(forDuration: 1.2)
        app.buttons["Змінити Головну"].firstMatch.tap()
        XCTAssertTrue(element("home.edit.done").waitForExistence(timeout: 5))
        snapshot("HM-from-menu")
        // A tap on another tab does nothing: leaving Home would have ended the mode.
        app.buttons["tab.1"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(element("home.edit.done").isHittable)
        element("home.edit.done").tap()
        XCTAssertTrue(app.buttons["tab.1"].firstMatch.isHittable)
    }
}
