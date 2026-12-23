import XCTest

/// The short set run after every merge: what must never break. No network; local songs only.
/// Covered here: every tab by a tap and by a swipe in both navigations, the player and the queue opened and
/// closed, next and previous, repeating one song.
final class BasicsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    private func launch(classic: Bool = false, snow: Bool = false) {
        app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", "YES", "-ui_lang", "uk",
                                // The falling snow keeps the simulator (no GPU) busy, so only one test has it: the
                                // one that proves the app still answers with it on, as on a winter phone.
                                "-phone.snow", snow ? "YES" : "NO", "-phone.classicTabs", classic ? "YES" : "NO", "-uiTestTones"]
        app.launch()
    }

    private let names = ["Головна", "Медіатека", "Пошук"]

    private func tabButton(_ index: Int) -> XCUIElement {
        let own = app.buttons["tab.\(index)"].firstMatch
        return own.waitForExistence(timeout: 5) ? own : app.tabBars.buttons[names[index]].firstMatch
    }

    /// Something only that tab's page has. A page beside the screen exists but cannot be touched.
    private func mark(_ index: Int) -> XCUIElement {
        switch index {
        case 0: return app.navigationBars.buttons["Налаштування"].firstMatch
        case 1: return app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Плейлисти")).firstMatch
        default: return app.searchFields.firstMatch
        }
    }

    private func assertShows(_ index: Int, _ how: String, line: UInt = #line) {
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"),
                                              object: mark(index))
        XCTAssertEqual(XCTWaiter().wait(for: [shown], timeout: 6), .completed,
                       "Після «\(how)» не видно вкладки «\(names[index])»", line: line)
    }

    private func tapTabs() {
        assertShows(0, "запуск")
        for index in [1, 2, 0, 2, 1, 0] {
            tabButton(index).tap()
            assertShows(index, "дотик")
        }
    }

    func testTabsByTapAndSwipe() {
        launch(snow: true)
        tapTabs()
        swipeTabs()
    }

    private func swipeTabs() {
        for (left, index) in [(true, 1), (true, 2), (false, 1), (false, 0)] {
            if left { app.swipeLeft() } else { app.swipeRight() }
            assertShows(index, "свайп")
        }
    }

    func testTabsClassicNavigation() {
        launch(classic: true)
        tapTabs()
        swipeTabs()
    }

    private func tap(_ element: XCUIElement, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 6), "Немає \(element)", line: line)
        element.tap()
        Thread.sleep(forTimeInterval: 1)
    }

    private func openPlayerAndBack() {
        tap(app.staticTexts["Test tone"].firstMatch)
        XCTAssertTrue(app.buttons["Закрити"].firstMatch.waitForExistence(timeout: 6), "Плеєр не відкрився")
        // Next and previous: the song named in the player changes.
        tap(app.buttons["Наступна"].firstMatch)
        XCTAssertTrue(app.staticTexts["Second tone"].firstMatch.waitForExistence(timeout: 6), "Наступна не перемкнула")
        tap(app.buttons["Попередня"].firstMatch)
        XCTAssertTrue(app.staticTexts["Test tone"].firstMatch.waitForExistence(timeout: 6), "Попередня не повернула")
        // The queue there and back.
        tap(app.buttons["Черга"].firstMatch)
        XCTAssertTrue(app.staticTexts["Second tone"].firstMatch.waitForExistence(timeout: 6), "Черга не показує пісень")
        tap(app.buttons["Черга"].firstMatch)
        // Repeating one song: the button says so after at most three taps.
        let one = app.buttons["Повторювати цей трек"].firstMatch
        for _ in 0..<3 where !one.exists {
            let next = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "Повтор вимкнено",
                                                        "Повторювати чергу / плейлист")).firstMatch
            tap(next)
        }
        XCTAssertTrue(one.exists, "Повтор однієї не вмикається")
        tap(app.buttons["Закрити"].firstMatch)
        XCTAssertTrue(tabButton(0).isHittable, "Після закриття плеєра вкладки недоступні")
    }

    func testPlayerQueueAndNeighbours() {
        launch()
        openPlayerAndBack()
    }

    func testPlayerClassicNavigation() {
        launch(classic: true)
        openPlayerAndBack()
    }
}
