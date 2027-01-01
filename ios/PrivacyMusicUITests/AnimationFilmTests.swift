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

    /// A tap at the element's place on the screen. An element's own tap, and one at a coordinate made from it, first
    /// looks for alerts over it, and XCTest takes the open player's modal parts for alerts: it searches for one until
    /// that part has changed, and the test fails on its own search.
    private func point(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 10))
        let frame = element.frame
        XCTAssertTrue(app.frame.contains(CGPoint(x: frame.midX, y: frame.midY)), "\(element) is off screen")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
        Thread.sleep(forTimeInterval: 1)
    }

    func testTabsFilm() {
        // Tabs: taps and swipes.
        for tab in [1, 2, 0] { tap(app.tab(tab)) }
        for left in [true, true, false, false] { swipePages(left: left) }
    }

    func testPlayerFilm() {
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
        XCTAssertTrue(app.tab(0).isHittable)
    }

    /// Over the large title, where no shelf scrolls sideways and takes the swipe for itself.
    private func swipePages(left: Bool) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: left ? 0.9 : 0.1, dy: 0.13))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: left ? 0.1 : 0.9, dy: 0.13))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .fast, thenHoldForDuration: 0)
        Thread.sleep(forTimeInterval: 1.5)
    }

    /// The queue's order changed by a finger: a song lifted, carried down past two others and dropped, and
    /// one carried to the bottom edge, where the list scrolls under it.
    func testQueueDragFilm() {
        app.terminate()
        app.launchArguments.removeAll { $0 == "-uiTestPlayer" }
        app.launchArguments += ["-uiTestQueue"]
        app.launch()
        tap(app.staticTexts["Bad Romance"].firstMatch)
        tap(app.buttons["Черга"].firstMatch)
        tap(app.buttons["Змінити порядок"].firstMatch)
        let handle = app.images["queue.handle.1"].firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: 5))
        let start = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.3, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 160)),
                    withVelocity: .slow, thenHoldForDuration: 0.6)
        Thread.sleep(forTimeInterval: 1)
        start.press(forDuration: 0.3, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.68)),
                    withVelocity: .slow, thenHoldForDuration: 1.5)
        Thread.sleep(forTimeInterval: 1)
        tap(app.buttons["Готово"].firstMatch)
    }

    /// The playing song changed in the open queue: the plate and "Up next" travel to the new row. The third song
    /// has a title of two lines.
    func testQueueSwitchFilm() {
        app.terminate()
        app.launchArguments.removeAll { $0 == "-uiTestPlayer" }
        app.launchArguments += ["-uiTestQueue", "-uiTestQueueLocal"]
        app.launch()
        tap(app.staticTexts["Bad Romance"].firstMatch)
        point(app.buttons["Черга"].firstMatch)
        // Always the next song: it is on screen, and the one just chosen also stands in the header.
        for name in ["Monster", "Telephone", "Paparazzi", "LoveGame"] {
            point(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch)
        }
    }

    /// HM6: a tile and a section carried by a finger, for the reviewer's frame sheet.
    func testHomeEditFilm() {
        // Without the tiles' rocking, as in HomeEditUITests: XCTest waits for the app to go idle, which it never lets
        // happen, and the queries ran out of time.
        app.terminate()
        app.launchArguments.append("-PMNoWobble")
        app.launch()
        // The tab is kept between launches; on another one the Home menu is off screen.
        tap(app.tab(0))
        // The Library's row has the same name and may come first: the one on screen is meant.
        let named = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Вподобані"))
        XCTAssertTrue(named.firstMatch.waitForExistence(timeout: 10))
        guard let tile = named.allElementsBoundByIndex.first(where: { $0.isHittable }) else { return XCTFail("No tile") }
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

    /// The same moves in Classic navigation.
    func testClassicFilm() {
        app.terminate()
        app.launchArguments += ["-phone.classicTabs", "YES"]
        app.launch()
        for tab in [1, 2, 0] { tap(app.tab(tab)) }
        for left in [true, true, false, false] { swipePages(left: left) }
        tap(app.staticTexts["Test tone"].firstMatch)
        tap(app.buttons["Черга"].firstMatch)
        tap(app.buttons["Черга"].firstMatch)
        tap(app.buttons["Закрити"].firstMatch)
    }

    /// A page opened and left, and a song's long-press menu opened and closed.
    func testPagesAndMenuFilm() {
        tap(app.tab(1))
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Вподобані")).firstMatch)
        // The newest like comes first.
        let songs = app.staticTexts.matching(identifier: "Test Drive 8")
        XCTAssertTrue(songs.firstMatch.waitForExistence(timeout: 8))
        if let row = songs.allElementsBoundByIndex.first(where: { $0.isHittable }) {
            row.press(forDuration: 1.2)
            Thread.sleep(forTimeInterval: 1.5)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
            Thread.sleep(forTimeInterval: 1.5)
        }
        tap(app.navigationBars.buttons.element(boundBy: 0))
    }

    /// Slow enough for the neighbours to be seen stepping aside.
    private func carry(_ from: XCUIElement, to: XCUIElement) {
        let middle = CGVector(dx: 0.5, dy: 0.5)
        from.coordinate(withNormalizedOffset: middle)
            .press(forDuration: 0.7, thenDragTo: to.coordinate(withNormalizedOffset: middle),
                   withVelocity: .slow, thenHoldForDuration: 0.5)
        Thread.sleep(forTimeInterval: 1)
    }

    /// F16-V: a Settings page pushed and popped, a switch, the choice menu opened and closed, search.
    func testSettingsFilm() {
        tap(app.tab(0))
        tap(app.navigationBars.buttons["Налаштування"].firstMatch)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Відтворення")).firstMatch)
        tap(app.switches.firstMatch)
        tap(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "choice.")).firstMatch)
        // A tap on the dimmed page beside the menu closes it.
        // Not at its left edge: "Back" stands there, and the same tap could also leave the page.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.12)).tap()
        Thread.sleep(forTimeInterval: 1)
        tap(app.navigationBars.buttons.element(boundBy: 0))
        let search = app.textFields["settings.search"].firstMatch
        if !search.waitForExistence(timeout: 10) { print("SCREEN \(app.debugDescription)") }
        tap(search)
        // A loaded runner brings the keyboard up late.
        if !app.keyboards.firstMatch.waitForExistence(timeout: 10) { tap(search) }
        app.typeText("таймер")
        Thread.sleep(forTimeInterval: 2)
    }
}
