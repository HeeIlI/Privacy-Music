import XCTest

/// F16-G: Settings scrolls without hitches. The numbers land in the test log and go into the hand-off report;
/// a simulator has no real GPU budget, so no threshold is asserted.
final class SettingsScrollTests: XCTestCase {
    func testSettingsScrollHitches() {
        let app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", "YES", "-ui_lang", "uk"]
        app.launch()
        let gear = app.navigationBars.buttons["Налаштування"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 20), "Немає кнопки налаштувань на Головній")
        gear.tap()
        XCTAssertTrue(app.navigationBars["Налаштування"].waitForExistence(timeout: 10))
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        measure(metrics: [XCTOSSignpostMetric.scrollingAndDecelerationMetric], options: options) {
            app.swipeUp(velocity: .fast)
            app.swipeDown(velocity: .fast)
        }
    }
}
