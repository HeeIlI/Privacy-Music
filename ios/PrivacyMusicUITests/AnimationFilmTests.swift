import XCTest

/// F33.4: one run through the moving parts, for CI to record on video. The reviewer watches it frame by frame.
final class AnimationFilmTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", "YES", "-ui_lang", "uk",
                                "-uiTestPlayer", "-uiTestSeed", "-PMThermal", "fair"]
        app.launch()
    }

    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 10))
        element.tap()
        Thread.sleep(forTimeInterval: 1)
    }

    func testFilm() {
        // Tabs: taps and swipes.
        for tab in ["tab.1", "tab.2", "tab.0"] { tap(app.buttons[tab].firstMatch) }
        app.swipeLeft()
        Thread.sleep(forTimeInterval: 1)
        app.swipeRight()
        Thread.sleep(forTimeInterval: 1)
        // Mini player, the player, queue and lyrics there and back.
        tap(app.staticTexts["Test tone"].firstMatch)
        for name in ["Черга", "Черга", "Текст", "Текст"] { tap(app.buttons[name].firstMatch) }
        tap(app.buttons["Закрити"].firstMatch)
        // Out of the mini player by a finger, and back down by the player's header (B5.B).
        app.staticTexts["Test tone"].firstMatch.swipeUp()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(app.buttons["Закрити"].firstMatch.waitForExistence(timeout: 5))
        let header = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.09))
        header.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(app.buttons["tab.0"].firstMatch.isHittable)
    }

    /// HM6: a tile and a section carried by a finger, for the reviewer's frame sheet.
    func testHomeEditFilm() {
        let tile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Вподобані")).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        tile.press(forDuration: 1.2)
        tap(app.buttons["Змінити Головну"].firstMatch)
        let tiles = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "home.tile."))
        XCTAssertTrue(tiles.element(boundBy: 2).waitForExistence(timeout: 5))
        carry(tiles.element(boundBy: 0), to: tiles.element(boundBy: 2))
        let first = app.staticTexts["home.section.mixes"].firstMatch
        let second = app.staticTexts["home.section.picks"].firstMatch
        for _ in 0..<2 where !second.isHittable { app.swipeUp() }
        carry(second, to: first)
        // "As it was", so that the other film runs start from the usual Home.
        tap(app.descendants(matching: .any).matching(identifier: "home.edit.reset").firstMatch)
        tap(app.descendants(matching: .any).matching(identifier: "home.edit.done").firstMatch)
    }

    /// Slow enough for the neighbours to be seen stepping aside.
    private func carry(_ from: XCUIElement, to: XCUIElement) {
        let middle = CGVector(dx: 0.5, dy: 0.5)
        from.coordinate(withNormalizedOffset: middle)
            .press(forDuration: 0.1, thenDragTo: to.coordinate(withNormalizedOffset: middle),
                   withVelocity: .slow, thenHoldForDuration: 0.5)
        Thread.sleep(forTimeInterval: 1)
    }

    /// F16-V: a Settings page pushed and popped, a switch, the choice menu opened and closed, search.
    func testSettingsFilm() {
        tap(app.buttons["tab.0"].firstMatch)
        tap(app.navigationBars.buttons["Налаштування"].firstMatch)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Відтворення")).firstMatch)
        tap(app.switches.firstMatch)
        tap(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "choice.")).firstMatch)
        // A tap on the dimmed page beside the menu closes it.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.12)).tap()
        Thread.sleep(forTimeInterval: 1)
        tap(app.navigationBars.buttons.element(boundBy: 0))
        tap(app.textFields["settings.search"].firstMatch)
        app.typeText("таймер")
        Thread.sleep(forTimeInterval: 2)
    }
}
