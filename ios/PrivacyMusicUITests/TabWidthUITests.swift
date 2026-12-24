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

    private func launch(classic: Bool, textSize: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", "YES", "-ui_lang", "uk",
                                "-phone.snow", "NO", "-phone.classicTabs", classic ? "YES" : "NO", "-uiTestTones"]
        if let textSize { app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize] }
        app.launch()
        return app
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// A sideways swipe on the mini player changes the song, in both navigations.
    func testMiniPlayerSwipes() {
        for classic in [false, true] {
            let app = launch(classic: classic)
            let name = classic ? "classic" : "pager"
            let title = app.staticTexts["Test tone"].firstMatch
            XCTAssertTrue(title.waitForExistence(timeout: 15), name)
            Thread.sleep(forTimeInterval: 3)
            func drag(_ from: XCUIElement, by distance: CGFloat) {
                let start = from.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: distance, dy: 0)))
            }
            drag(title, by: -220)
            let second = app.staticTexts["Second tone"].firstMatch
            XCTAssertTrue(second.waitForExistence(timeout: 8), "\(name): свайп вліво не ввімкнув наступну")
            keep(app, "mini-next-" + name)
            drag(second, by: 220)
            XCTAssertTrue(title.waitForExistence(timeout: 8), "\(name): свайп вправо не повернув попередню")
            app.terminate()
        }
    }

    /// Enlarged text: the mini player stays above the tab bar and both stay on the screen.
    func testLargeText() {
        for classic in [false, true] {
            let app = launch(classic: classic, textSize: "UICTContentSizeCategoryXL")
            let name = classic ? "classic" : "pager"
            let title = app.staticTexts["Test tone"].firstMatch
            XCTAssertTrue(title.waitForExistence(timeout: 15), name)
            Thread.sleep(forTimeInterval: 3)
            keep(app, "xl-" + name)
            let screen = app.windows.firstMatch.frame
            let tab = app.tabBars.buttons.element(boundBy: 0).frame
            XCTAssertLessThanOrEqual(title.frame.maxY, tab.minY, "\(name): мініплеєр заходить на вкладки")
            XCTAssertLessThanOrEqual(tab.maxY, screen.maxY, name)
            app.terminate()
        }
    }
}
