import XCTest

/// Probe only: where the tab bar and the mini player stand, in points and in a picture.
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
        app.terminate()
    }

    func testWidths() {
        for variant in ["", "acc", "tabs", "plain"] { measure(classic: false, variant: variant) }
        measure(classic: true)
    }
}
