import XCTest

/// The pictures the reviewer accepts 0.7.2 by (F13): every page at its top and at its end over the dock,
/// with the text one size larger than default. No network; the lists are filled by the UI-test seed.
final class AcceptanceFramesTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    private func launch(_ size: String = "UICTContentSizeCategoryXL", extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", "YES", "-ui_lang", "uk",
                                "-uiTestPlayer", "-uiTestSeed", "-UIPreferredContentSizeCategoryName", size] + extra
        app.launch()
        XCTAssertTrue(app.buttons["tab.0"].firstMatch.waitForExistence(timeout: 20))
    }

    private func button(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
    }

    private func snapshot(_ name: String) {
        Thread.sleep(forTimeInterval: 0.8)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Top, a middle position and the end of the page on screen.
    private func pages(_ name: String) {
        snapshot(name + "-top")
        app.swipeUp()
        snapshot(name + "-scrolled")
        for _ in 0..<5 { app.swipeUp(velocity: .fast) }
        snapshot(name + "-end")
    }

    private func back() {
        var back = app.navigationBars.buttons["BackButton"].firstMatch
        if !back.exists { back = app.navigationBars.buttons.element(boundBy: 0) }
        if back.waitForExistence(timeout: 3) { back.tap() }
    }

    private func open(_ row: String) -> Bool {
        if !button(row).waitForExistence(timeout: 4) { app.swipeUp() }
        // The pager keeps the other tabs alive: a Home tile with the same name matches first but is off screen.
        let matches = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", row))
        guard button(row).waitForExistence(timeout: 3),
              let target = matches.allElementsBoundByIndex.first(where: { $0.isHittable }) else {
            XCTFail("Немає кнопки «\(row)»")
            return false
        }
        target.tap()
        return true
    }

    /// F28: dragging along the tab bar turns the page once the finger is let go; lifting it away cancels.
    func testDraggingTheTabBar() {
        launch()
        let first = app.buttons["tab.0"].firstMatch, last = app.buttons["tab.2"].firstMatch
        first.press(forDuration: 0.05, thenDragTo: last)
        snapshot("F28-drag-release")
        XCTAssertTrue(last.isSelected)
        let above = last.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: -200, dy: -160))
        last.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.05, thenDragTo: above)
        XCTAssertTrue(last.isSelected)
    }

    /// F37: the glass of the dock, as it is and on a warm phone (the blur must stay).
    func testDockGlass() {
        for (state, name) in [("nominal", "F37-dock-glass"), ("serious", "F37-dock-hot")] {
            launch(extra: ["-PMThermal", state])
            app.swipeUp()
            snapshot(name)
            app.terminate()
        }
    }

    func testHomeLibraryAndSearch() {
        launch()
        pages("home")
        app.buttons["tab.1"].firstMatch.tap()
        pages("library")
        app.buttons["tab.2"].firstMatch.tap()
        pages("search")
    }

    func testCollections() {
        launch()
        app.buttons["tab.1"].firstMatch.tap()
        if open("Плейлисти") {
            snapshot("playlists")
            if open("Вечірній плейлист") {
                pages("playlist")
                back()
            }
            back()
        }
        app.buttons["tab.1"].firstMatch.tap()
        if open("Вподобані") {
            pages("liked")
            back()
        }
    }

    func testSettingsPages() {
        launch()
        app.buttons["tab.0"].firstMatch.tap()
        let gear = app.navigationBars.buttons["Налаштування"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 10))
        gear.tap()
        pages("settings")
        for _ in 0..<5 { app.swipeDown(velocity: .fast) }
        for (row, name) in [("Звук і переходи", "sound"), ("Офлайн-музика", "offline"),
                            ("Кольори, фон і обкладинки", "appearance")] {
            if open(row) {
                pages(name)
                back()
                for _ in 0..<3 { app.swipeDown(velocity: .fast) }
            }
        }
        let info = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Детальніше")).firstMatch
        if info.waitForExistence(timeout: 3), info.isHittable {
            info.tap()
            snapshot("info-open")
        }
    }

    func testProfile() {
        launch()
        let account = app.navigationBars.descendants(matching: .any)["Акаунт"].firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 10))
        account.tap()
        pages("profile")
        for _ in 0..<5 { app.swipeDown(velocity: .fast) }
        if open("Редагувати") { snapshot("profile-edit") }
    }

    func testPlayerPanels() {
        launch()
        let mini = app.staticTexts["Test tone"].firstMatch
        XCTAssertTrue(mini.waitForExistence(timeout: 15))
        mini.tap()
        XCTAssertTrue(app.buttons["Черга"].firstMatch.waitForExistence(timeout: 10))
        snapshot("player")
        for (label, name) in [("Текст", "lyrics"), ("Черга", "queue")] {
            app.buttons[label].firstMatch.tap()
            snapshot("player-" + name)
            app.buttons[label].firstMatch.tap()
        }
    }
}
