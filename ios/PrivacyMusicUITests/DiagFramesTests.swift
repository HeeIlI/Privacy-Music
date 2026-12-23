import XCTest

/// Frames of the diagnostics at the larger text size: the offer after a failure and the summary screen.
final class DiagFramesTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", "YES", "-ui_lang", "uk",
                                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXL",
                                "-uiTestPlayer", "-uiTestIssue", "-uiTestDiagOffer", "-phone.diagOfferClosed", "0"]
        app.launch()
    }

    private func snapshot(_ name: String) {
        Thread.sleep(forTimeInterval: 1)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "DIAG-" + name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func reach(_ identifier: String) -> XCUIElement? {
        let query = app.buttons.matching(identifier: identifier)
        let dock = app.otherElements["phone.dock"].firstMatch
        for _ in 0..<8 {
            _ = query.firstMatch.waitForExistence(timeout: 2)
            let top = dock.exists ? dock.frame.minY : app.frame.maxY
            if let found = query.allElementsBoundByIndex.first(where: { $0.isHittable && $0.frame.maxY <= top }) {
                return found
            }
            app.swipeUp()
        }
        return nil
    }

    func testOfferAndSummary() {
        let close = app.buttons["diag.offer.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 15), "Немає пропозиції звіту після збою")
        snapshot("offer")
        close.tap()
        XCTAssertFalse(app.buttons["diag.offer.share"].waitForExistence(timeout: 2), "Пропозиція не закрилася")

        // The song's failure card floats over the lower rows and would hide the share button from the scrolling.
        let card = app.buttons["Закрити"].firstMatch
        if card.waitForExistence(timeout: 3) { card.tap() }

        let gear = app.navigationBars.buttons["Налаштування"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 10))
        gear.tap()
        guard let about = reach("settings.about") else { return XCTFail("Немає «Про застосунок»") }
        about.tap()
        guard let row = reach("settings.diagnostics") else { return XCTFail("Немає «Діагностика»") }
        row.tap()
        XCTAssertTrue(app.navigationBars["Діагностика"].waitForExistence(timeout: 6))
        snapshot("summary-top")
        app.swipeUp(velocity: .slow)
        snapshot("summary-more")
        XCTAssertNotNil(reach("diag.share"), "Немає кнопки «Поділитися звітом»")
        snapshot("share-button")
    }
}
