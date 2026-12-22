import XCTest

/// F32: a long press lifts an opaque card with the name, and the menu under it stays short.
final class ContextMenuTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    private func check(_ size: String, frame: String) {
        app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", "YES", "-ui_lang", "uk",
                                "-uiTestPlayer", "-uiTestSeed", "-UIPreferredContentSizeCategoryName", size]
        app.launch()
        let library = app.buttons["tab.1"].firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: 20))
        library.tap()
        let liked = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Вподобані")).firstMatch
        XCTAssertTrue(liked.waitForExistence(timeout: 8))
        liked.tap()
        let song = app.staticTexts["Test Drive 3"].firstMatch
        XCTAssertTrue(song.waitForExistence(timeout: 8))
        song.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Ще"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Наступною"].firstMatch.exists)
        Thread.sleep(forTimeInterval: 0.8)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = frame
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testSongMenu() {
        check("UICTContentSizeCategoryL", frame: "F32-menu-song")
    }

    func testSongMenuWithLargerText() {
        check("UICTContentSizeCategoryXL", frame: "F32-menu-song-xLarge")
    }
}
