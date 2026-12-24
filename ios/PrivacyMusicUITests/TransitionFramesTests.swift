import XCTest

/// Photographs the player half-way between the large cover and a panel. The motion is slowed twenty times, so
/// each picture is taken at a known point of it. The reviewer looks for one cover and one heading in every frame.
final class TransitionFramesTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", "YES", "-ui_lang", "uk", "-uiTestPlayer",
                                "-PMSlowAnimations", "0.05",
                                // A warm phone must animate all the same (F33).
                                "-PMThermal", "fair"]
        app.launch()
    }

    private func snapshot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func openPlayer() {
        let mini = app.staticTexts["Test tone"].firstMatch
        XCTAssertTrue(mini.waitForExistence(timeout: 15), "Немає міні-плеєра")
        mini.tap()
        XCTAssertTrue(app.buttons["Черга"].firstMatch.waitForExistence(timeout: 10), "Плеєр не відкрився")
        // The player's own flight is slowed too (0.42 s becomes 8.4 s): its buttons exist long before they can
        // be tapped.
        Thread.sleep(forTimeInterval: 10)
    }

    /// Taps and photographs at 20, 40, 60 and 80 % of the flight (0.42 s slowed to 8.4 s).
    private func frames(_ name: String, tap button: String) {
        app.buttons[button].firstMatch.tap()
        for percent in [20, 40, 60, 80] {
            snapshot("F5-\(name)-\(percent)")
            Thread.sleep(forTimeInterval: 1.5)
        }
        Thread.sleep(forTimeInterval: 4)
        snapshot("F5-\(name)-end")
    }

    /// The player on its way back to the mini player: its body must shrink with the cover, not vanish at once,
    /// and the page under it must be there.
    func testPlayerCloseFrames() {
        openPlayer()
        frames("player-close", tap: "Закрити")
    }

    func testQueueFramesBothWays() {
        openPlayer()
        frames("queue-open", tap: "Черга")
        frames("queue-close", tap: "Черга")
    }

    func testLyricsFramesBothWays() {
        openPlayer()
        frames("lyrics-open", tap: "Текст")
        frames("lyrics-close", tap: "Текст")
    }
}
