import XCTest

/// Frames of the transition editor and the mix sheet, at the normal and at a larger text size.
final class MixUITests: XCTestCase {
    private var app: XCUIApplication!

    private func launch(_ screen: String, textSize: String?) {
        app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", "YES", "-ui_lang", "uk",
                                "-phone.mix.on", "YES", screen]
        if let textSize { app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize] }
        app.launch()
    }

    private func frame(_ name: String) {
        Thread.sleep(forTimeInterval: 2)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func editor(textSize: String?, suffix: String) {
        launch("-uiTestMixEditor", textSize: textSize)
        XCTAssertTrue(app.staticTexts["Перехід"].waitForExistence(timeout: 20))
        frame("mix-editor\(suffix)")
        app.buttons["Баси"].tap()
        frame("mix-editor-bass\(suffix)")
        app.buttons["Луна"].firstMatch.tap()
        frame("mix-editor-echo\(suffix)")
    }

    func testEditor() { editor(textSize: nil, suffix: "") }

    func testEditorLargeText() { editor(textSize: "UICTContentSizeCategoryXL", suffix: "-xl") }

    func testSheet() {
        launch("-uiTestMixSheet", textSize: nil)
        XCTAssertTrue(app.staticTexts["Мікс переходів"].waitForExistence(timeout: 20))
        frame("mix-sheet")
    }

    func testSheetLargeText() {
        launch("-uiTestMixSheet", textSize: "UICTContentSizeCategoryXL")
        XCTAssertTrue(app.staticTexts["Мікс переходів"].waitForExistence(timeout: 20))
        frame("mix-sheet-xl")
    }
}
