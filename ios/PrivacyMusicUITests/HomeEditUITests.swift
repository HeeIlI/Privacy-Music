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
        XCTAssertTrue(app.tab(0).waitForExistence(timeout: 20))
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

    /// The icon in the first section's title row: the mode opens with the page's top, so the tiles are in view.
    private func enter() {
        app.tab(0).tap()
        let button = app.buttons["Змінити Головну"].firstMatch
        for _ in 0..<12 where !(button.waitForExistence(timeout: 1) && button.isHittable) { app.swipeUp() }
        button.tap()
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

    /// A finger rests long enough to lift, then carries.
    private func drag(_ from: XCUIElement, to: XCUIElement) {
        from.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.7, thenDragTo: to.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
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
        XCTAssertTrue(app.tab(0).isHittable)
        app.terminate()
        launch()
        enter()
        let after = tiles().map(\.identifier)
        XCTAssertEqual(after.firstIndex(of: before[0]), 2)
        XCTAssertLessThan(below.frame.minY, card.frame.minY)
        // The offer to take the reset back stands for five seconds, and reading the tiles can take longer than that
        // on a loaded runner: take it first, then reset once more to read what a reset leaves.
        element("home.edit.reset").tap()
        app.buttons["Повернути"].firstMatch.tap()
        XCTAssertEqual(tiles().map(\.identifier), after)
        element("home.edit.reset").tap()
        XCTAssertEqual(tiles().map(\.identifier), before)
        element("home.edit.done").tap()
    }

    /// The shown section titles from top to bottom.
    private func sections() -> [String] {
        app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "home.section."))
            .allElementsBoundByIndex.sorted { $0.frame.minY < $1.frame.minY }.map(\.identifier)
    }

    /// A swipe over a tile, a card or its "≡" does what it should: the first two scroll, the last one carries.
    func testSwipesScrollAndTheHandleDrags() throws {
        launch()
        enter()
        reset()
        enter()
        let order = sections()
        let tileOrder = tiles().map(\.identifier)
        XCTAssertGreaterThanOrEqual(order.count, 2)
        guard order.count >= 2, let tile = tiles().first else { return }
        var top = tile.frame.minY
        tile.swipeUp(velocity: .fast)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertLessThan(tile.frame.minY, top, "A swipe over a tile did not scroll")
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(tiles().map(\.identifier), tileOrder)
        let card = app.staticTexts[order[0]].firstMatch
        top = card.frame.minY
        // A finger's swipe: swipeUp() on the title alone travels its few points of height, which is a tap.
        let finger = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        finger.press(forDuration: 0.01, thenDragTo: finger.withOffset(CGVector(dx: 0, dy: -200)),
                     withVelocity: .fast, thenHoldForDuration: 0)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertLessThan(card.frame.minY, top, "A swipe over a card did not scroll")
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(sections(), order)
        // The "≡" stands 42 pt from the screen's edge, level with the title.
        let second = app.staticTexts[order[1]].firstMatch
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let x = app.frame.width - 42
        origin.withOffset(CGVector(dx: x, dy: card.frame.midY))
            .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: x, dy: second.frame.midY + 40)))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertNotEqual(sections(), order, "The handle did not carry the section")
        reset()
    }

    func testSheetsAndLargeText() {
        for (size, mark) in [("UICTContentSizeCategoryL", ""), ("UICTContentSizeCategoryXL", "-xl")] {
            for theme in ["sapfir", "perly"] {
                launch(size, extra: ["-phone.themeID", theme])
                enter()
                snapshot("HM-edit-\(theme)\(mark)")
                // Scrolled: the cards pass under the blurred bar, not over the clock.
                app.swipeUp()
                snapshot("HM-scrolled-\(theme)\(mark)")
                app.swipeDown(velocity: .fast)
                app.swipeDown(velocity: .fast)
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
    /// The way into the mode stands in the first section's title row, in view without scrolling.
    func testEntryIconIsInTheFirstTitle() {
        launch("UICTContentSizeCategoryXL")
        let entry = app.buttons["Змінити Головну"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        XCTAssertTrue(entry.isHittable)
        snapshot("HM-entry")
        entry.tap()
        XCTAssertTrue(element("home.edit.done").waitForExistence(timeout: 5))
        element("home.edit.done").tap()
    }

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
        app.tab(1).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(element("home.edit.done").isHittable)
        element("home.edit.done").tap()
        XCTAssertTrue(app.tab(1).isHittable)
    }
}
