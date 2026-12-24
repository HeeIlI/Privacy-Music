import XCTest

/// Long pages must scroll clear of the dock (mini player and tab bar): the last row is tappable and above it (F2).
final class BottomReachTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", "YES", "-ui_lang", "uk", "-uiTestPlayer"]
        app.launch()
    }

    private func button(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
    }

    private func snapshot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// The top of the dock: the mini player if it is there, else the tab bar.
    private var dockTop: CGFloat {
        let tab = app.tab(0).frame.minY
        let mini = app.staticTexts["Test tone"].firstMatch
        return mini.exists ? min(tab, mini.frame.minY) : tab
    }

    private func scrollToEnd() {
        for _ in 0..<6 { app.swipeUp(velocity: .fast) }
        // Let the bounce settle before frames are read.
        Thread.sleep(forTimeInterval: 1)
    }

    private func check(_ element: XCUIElement, page: String) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), "\(page): немає останнього рядка")
        guard element.exists else { return }
        XCTAssertTrue(element.isHittable, "\(page): останній рядок під доком")
        XCTAssertLessThanOrEqual(element.frame.maxY, dockTop - 4, "\(page): останній рядок заходить під міні-плеєр")
        snapshot("F2-\(page)-end")
    }

    private func openSettings() {
        XCTAssertTrue(app.tab(0).waitForExistence(timeout: 15))
        let gear = app.navigationBars.buttons["Налаштування"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 10))
        gear.tap()
    }

    func testSettingsReachesItsLastRow() {
        openSettings()
        XCTAssertTrue(button("Звук і якість").waitForExistence(timeout: 8))
        scrollToEnd()
        check(button("Про застосунок"), page: "settings")
    }

    func testPlaybackSettingsReachTheirLastRow() {
        openSettings()
        let playback = button("Відтворення")
        XCTAssertTrue(playback.waitForExistence(timeout: 8))
        playback.tap()
        XCTAssertTrue(app.navigationBars["Відтворення"].waitForExistence(timeout: 8))
        scrollToEnd()
        check(app.switches.matching(NSPredicate(format: "label BEGINSWITH %@", "Плеєр YouTube")).firstMatch, page: "playback")
    }

    func testLibraryReachesItsLastRow() {
        let library = app.tab(1)
        XCTAssertTrue(library.waitForExistence(timeout: 15))
        library.tap()
        scrollToEnd()
        // The last section, when there is one; an empty library ends with its chips.
        let artist = app.buttons["library.artist"].firstMatch
        check(artist.exists ? artist : button("Колекція"), page: "library")
    }
}
