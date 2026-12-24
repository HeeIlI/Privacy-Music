import XCTest

/// Processor time of the app while the full player just stands open (PLAN-ios-073-perf, step 1). The numbers
/// are only good against each other, from runs on the same kind of machine.
final class PerfPlayerTests: XCTestCase {
    func testPlayerOpenIdleCost() {
        let app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", "YES", "-ui_lang", "uk",
                                "-uiTestTones", "-uiTestSeed"]
        app.launch()
        let mini = app.staticTexts["Test tone"].firstMatch
        XCTAssertTrue(mini.waitForExistence(timeout: 20), "Немає міні-плеєра")
        mini.tap()
        let play = app.buttons["Черга"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 10), "Плеєр не відкрився")
        Thread.sleep(forTimeInterval: 5)
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        measure(metrics: [XCTCPUMetric(application: app)], options: options) {
            Thread.sleep(forTimeInterval: 10)
        }
    }
}
