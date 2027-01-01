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
        let library = app.tab(1)
        XCTAssertTrue(library.waitForExistence(timeout: 20))
        library.tap()
        let liked = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Вподобані")).firstMatch
        XCTAssertTrue(liked.waitForExistence(timeout: 8))
        liked.tap()
        // Newest first: the last song liked of the seed's eight stands on top, and rows off screen do not exist yet.
        XCTAssertTrue(app.staticTexts["Test Drive 8"].firstMatch.waitForExistence(timeout: 8))
        // The other tabs stay alive off screen and list the same songs: take the row that can be touched, scrolling
        // until it is on screen and clear of the dock (the list starts below a tall header).
        let dock = app.otherElements["phone.dock"].firstMatch
        var row: XCUIElement?
        for _ in 0..<6 where row == nil {
            let top = dock.exists ? dock.frame.minY : app.frame.maxY
            row = app.staticTexts.matching(identifier: "Test Drive 3").allElementsBoundByIndex
                .first(where: { $0.isHittable && $0.frame.maxY <= top - 20 })
            if row == nil {
                app.swipeUp(velocity: .slow)
                Thread.sleep(forTimeInterval: 0.5)
            }
        }
        guard let song = row else { return XCTFail("рядка пісні немає на екрані") }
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
