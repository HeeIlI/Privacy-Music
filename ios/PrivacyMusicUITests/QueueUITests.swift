import XCTest

/// The queue: the playing song while the order is changed, a drag, and the long-press menu.
final class QueueUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    private func openQueue(_ size: String, theme: String? = nil) {
        app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", "YES", "-ui_lang", "uk",
                                "-uiTestQueue", "-UIPreferredContentSizeCategoryName", size]
        if let theme { app.launchArguments += ["-phone.themeID", theme] }
        app.launch()
        let mini = app.staticTexts["Bad Romance"].firstMatch
        XCTAssertTrue(mini.waitForExistence(timeout: 20))
        mini.tap()
        let queue = app.buttons["Черга"].firstMatch
        XCTAssertTrue(queue.waitForExistence(timeout: 10))
        queue.tap()
        Thread.sleep(forTimeInterval: 1.5)
    }

    private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func menuAndOrder(_ size: String, theme: String?, frame: String) {
        openQueue(size, theme: theme)
        shoot(frame + "-queue")
        app.staticTexts["Monster"].firstMatch.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["У плейлист"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Подобається"].firstMatch.exists)
        Thread.sleep(forTimeInterval: 0.8)
        shoot(frame + "-menu")
        // Beside the menu and under the status bar: a tap on the status bar does not always reach the app.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["У плейлист"].firstMatch.waitForNonExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        app.buttons["Змінити порядок"].firstMatch.tap()
        XCTAssertTrue(app.images["queue.handle.1"].firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.8)
        shoot(frame + "-order")
    }

    func testMenuAndOrder() {
        menuAndOrder("UICTContentSizeCategoryL", theme: nil, frame: "Q073-dark")
    }

    func testMenuAndOrderWithLargerTextInTheLightTheme() {
        menuAndOrder("UICTContentSizeCategoryXL", theme: "perly", frame: "Q073-light-xLarge")
    }

    func testDragMovesTheSong() {
        openQueue("UICTContentSizeCategoryXL")
        app.buttons["Змінити порядок"].firstMatch.tap()
        let handle = app.images["queue.handle.1"].firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: 5))
        let start = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 190)),
                    withVelocity: .slow, thenHoldForDuration: 0.5)
        Thread.sleep(forTimeInterval: 1)
        shoot("Q073-after-drag")
        let moved = app.staticTexts["Monster"].firstMatch
        let next = app.staticTexts["Paparazzi"].firstMatch
        XCTAssertTrue(moved.exists && next.exists)
        XCTAssertGreaterThan(moved.frame.minY, app.staticTexts["Telephone (feat. Beyoncé)"].firstMatch.frame.minY)
    }
}
