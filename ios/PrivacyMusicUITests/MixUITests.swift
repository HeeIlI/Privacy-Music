import XCTest

/// Frames of the transition editor and the mix sheet, at the normal and at a larger text size.
final class MixUITests: XCTestCase {
    private var app: XCUIApplication!

    private func launch(_ screen: String, textSize: String?, on: Bool = true, extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", "YES", "-ui_lang", "uk",
                                "-phone.mix.on", on ? "YES" : "NO", screen] + extra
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

    /// The panel on the screen: nothing sticks out sideways, and no empty room is left under the last row.
    private func panel(_ name: String, on: Bool = true, extra: [String] = [], textSize: String? = nil) {
        launch("-uiTestMixSheet", textSize: textSize, on: on, extra: extra)
        XCTAssertTrue(app.staticTexts["Мікс переходів"].waitForExistence(timeout: 20))
        frame(name)
        let window = app.windows.firstMatch.frame
        for element in app.staticTexts.allElementsBoundByIndex + app.buttons.allElementsBoundByIndex
        where element.exists && !element.frame.isEmpty {
            XCTAssertGreaterThanOrEqual(element.frame.minX, window.minX - 1, element.label)
            XCTAssertLessThanOrEqual(element.frame.maxX, window.maxX + 1, element.label)
            XCTAssertLessThanOrEqual(element.frame.maxY, window.maxY + 1, element.label)
        }
        let bottom = app.descendants(matching: .any)["mix.bottom"].firstMatch
        XCTAssertTrue(bottom.exists)
        // The home indicator's strip and a little air, nothing more.
        XCTAssertLessThanOrEqual(window.maxY - bottom.frame.maxY, 50, name)
    }

    func testSheet() { panel("MP-panel-ready") }
    func testSheetLargeText() { panel("MP-panel-ready-XL", textSize: "UICTContentSizeCategoryXL") }
    func testSheetOff() { panel("MP-panel-off", on: false) }
    func testSheetOffLargeText() { panel("MP-panel-off-XL", on: false, textSize: "UICTContentSizeCategoryXL") }

    func testSheetWithoutWiFi() {
        panel("MP-panel-wifi", extra: ["-uiTestMixWhy", "mobileBlocked"])
        XCTAssertTrue(app.buttons["Дозволити наступну мобільним"].waitForExistence(timeout: 5))
    }

    func testSheetWithoutWiFiLargeText() {
        panel("MP-panel-wifi-XL", extra: ["-uiTestMixWhy", "mobileBlocked"], textSize: "UICTContentSizeCategoryXL")
    }

    /// Settings' first level has the mix, with an icon in each of the three sets.
    func testSettingsRow() {
        for set in ["theme", "vivid", "glass"] {
            app = XCUIApplication()
            app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", "YES", "-ui_lang", "uk",
                                    "-uiTestPlayer", "-uiTestSeed", "-phone.settingsIcons", set]
            app.launch()
            XCTAssertTrue(app.tab(0).waitForExistence(timeout: 20))
            app.tab(0).tap()
            let gear = app.navigationBars.buttons["Налаштування"].firstMatch
            XCTAssertTrue(gear.waitForExistence(timeout: 20))
            gear.tap()
            XCTAssertTrue(app.buttons["settings.mix"].waitForExistence(timeout: 10))
            frame("MP-settings-\(set)")
            app.terminate()
        }
    }
}
