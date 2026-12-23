import XCTest

/// The sound output (AirPlay) row stays reachable in the player's menu. Offline, with the bundled tone.
final class PlayerMenuTests: XCTestCase {
    func testOutputRowIsInThePlayerMenu() {
        let app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", "YES", "-ui_lang", "uk", "-uiTestPlayer"]
        app.launch()
        let mini = app.staticTexts["Test tone"].firstMatch
        XCTAssertTrue(mini.waitForExistence(timeout: 15), "Немає міні-плеєра")
        mini.tap()
        let more = app.buttons["Додатково"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 8), "Плеєр не відкрився")
        let player = XCTAttachment(screenshot: app.screenshot())
        player.name = "UI-Плеєр"
        player.lifetime = .keepAlways
        add(player)
        more.tap()
        let output = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Пристрій виводу звуку")).firstMatch
        for _ in 0..<3 where !output.exists { app.swipeUp() }
        XCTAssertTrue(output.waitForExistence(timeout: 5), "Немає рядка виводу звуку")
        let menu = XCTAttachment(screenshot: app.screenshot())
        menu.name = "UI-Меню плеєра"
        menu.lifetime = .keepAlways
        add(menu)
    }
}
