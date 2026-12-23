import XCTest

/// Probe only: the app left alone on Home with and without snow. CI logs the processor use beside it.
final class SnowCostUITests: XCTestCase {
    private func idle(snow: Bool, top: Bool = false) {
        let app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", "YES", "-ui_lang", "uk",
                                "-phone.snow", snow ? "YES" : "NO", "-probe.snowTop", top ? "YES" : "NO", "-uiTestTones"]
        app.launch()
        Thread.sleep(forTimeInterval: 20)
        NSLog("SNOWCOST %@ from %@", top ? "top" : snow ? "on" : "off", "\(Date())")
        Thread.sleep(forTimeInterval: 60)
        NSLog("SNOWCOST %@ to %@", top ? "top" : snow ? "on" : "off", "\(Date())")
        app.terminate()
    }

    func testIdleCost() {
        idle(snow: false)
        idle(snow: true)
        idle(snow: true, top: true)
        idle(snow: false)
    }
}
