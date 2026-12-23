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
    }
}
