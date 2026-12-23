import XCTest

/// The tab bar is as wide as the mini player (IMG_1017); the picture and the frames are kept.
final class TabWidthUITests: XCTestCase {
    private func measure(classic: Bool, variant: String = "") {
        let app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", "YES", "-ui_lang", "uk",
                                "-phone.snow", "NO", "-phone.classicTabs", classic ? "YES" : "NO", "-uiTestTones",
                                "-probe.bar", variant]
        app.launch()
        _ = app.staticTexts["Test tone"].firstMatch.waitForExistence(timeout: 10)
        let name = classic ? "classic" : "pager" + variant
        print("BARPROBE", name, "screen", app.windows.firstMatch.frame)
        for bar in app.tabBars.allElementsBoundByIndex { print("BARPROBE", name, "bar", bar.frame) }
        for button in app.tabBars.buttons.allElementsBoundByIndex { print("BARPROBE", name, "tab", button.label, button.frame) }
        for button in app.buttons.allElementsBoundByIndex where button.frame.minY > 600 {
            print("BARPROBE", name, "low", button.label, button.frame)
        }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "bar-" + name
        shot.lifetime = .keepAlways
        add(shot)
        let first = app.tabBars.buttons.element(boundBy: 0).frame, last = app.tabBars.buttons.element(boundBy: 2).frame
        let screen = app.windows.firstMatch.frame.width
        // A lone bar kept its three tabs 62 pt off the sides of a 390 pt screen.
        XCTAssertLessThan(first.minX, 40, name)
        XCTAssertGreaterThan(last.maxX, screen - 40, name)
        app.terminate()
    }

    func testWidths() {
        measure(classic: false)
        measure(classic: true)
    }
}
