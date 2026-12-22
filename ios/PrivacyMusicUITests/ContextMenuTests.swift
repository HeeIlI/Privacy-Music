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
        XCTAssertTrue(app.staticTexts["Test Drive 3"].firstMatch.waitForExistence(timeout: 8))
        // The other tabs stay alive off screen and list the same songs: press the one that can be touched.
        let rows = app.staticTexts.matching(identifier: "Test Drive 3").allElementsBoundByIndex
        guard let song = rows.first(where: { $0.isHittable }) else { return XCTFail("рядка пісні немає на екрані") }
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
