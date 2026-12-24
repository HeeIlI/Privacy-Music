import XCTest

/// Not a check: drives the movements her report shows late frames in, while CI samples the app's threads.
/// Run alone (`only=HitchProbeUITests`); the times of a simulator mean nothing, the stacks do.
final class HitchProbeUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", "YES", "-ui_lang", "uk",
                                "-phone.snow", "NO", "-phone.classicTabs", "NO", "-uiTestTones", "-uiTestSeed"]
        app.launch()
    }

    private func press(_ name: String) {
        let button = app.buttons[name].firstMatch
        if button.waitForExistence(timeout: 10) { button.tap() }
        Thread.sleep(forTimeInterval: 2)
    }

    func testMovements() {
        Thread.sleep(forTimeInterval: 5)
        for _ in 0..<3 {
            for index in [1, 2, 0] {
                app.tab(index).tap()
                Thread.sleep(forTimeInterval: 2)
            }
        }
        // The mini player names the playing song.
        let mini = app.staticTexts["Test tone"].firstMatch
        if mini.waitForExistence(timeout: 10) { mini.tap() }
        Thread.sleep(forTimeInterval: 2)
        for _ in 0..<5 {
            press("Наступна")
            press("Попередня")
        }
        for _ in 0..<5 {
            press("Закрити")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.84)).tap()
            Thread.sleep(forTimeInterval: 2)
        }
    }
}
