import XCTest

/// The short set run after every merge: what must never break. No network; local songs only.
/// Covered here: every tab by a tap and by a swipe in both navigations, the player and the queue opened and
/// closed, next and previous, repeating one song.
final class BasicsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    private func launch(classic: Bool = false) {
        app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", "YES", "-ui_lang", "uk",
                                // The falling snow starves the simulator (no GPU): UI queries time out.
                                "-phone.snow", "NO", "-phone.classicTabs", classic ? "YES" : "NO", "-uiTestTones"]
        app.launch()
    }

    private let names = ["Головна", "Медіатека", "Пошук"]

    private func tabButton(_ index: Int) -> XCUIElement {
        let own = app.tab(index)
        return own.waitForExistence(timeout: 5) ? own : app.tabBars.buttons[names[index]].firstMatch
    }

    /// Something only that tab's page has. A page beside the screen exists but cannot be touched.
    private func mark(_ index: Int) -> XCUIElement {
        switch index {
        // Only Home has this; the gear is on Library too, and its check passed while Library was still on screen.
        case 0: return app.buttons["Змінити Головну"].firstMatch
        case 1: return app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Плейлисти")).firstMatch
        default: return app.searchFields.firstMatch
        }
    }

    /// On screen by its frame. `hittable` raises its own failure while an element has no place yet, which a slow
    /// simulator shows for seconds after a launch.
    private func assertShows(_ index: Int, _ how: String, line: UInt = #line) {
        let element = mark(index)
        let screen = app.windows.firstMatch.frame
        let deadline = Date().addingTimeInterval(12)
        repeat {
            if element.exists {
                let frame = element.frame
                if !frame.isEmpty, frame.minX >= 0, frame.maxX <= screen.maxX + 1 { return }
            }
            Thread.sleep(forTimeInterval: 0.3)
        } while Date() < deadline
        XCTFail("Після «\(how)» не видно вкладки «\(names[index])»", line: line)
    }

    private func tapTabs() {
        assertShows(0, "запуск")
        for index in [1, 2, 0, 2, 1, 0] {
            tabButton(index).tap()
            assertShows(index, "дотик")
        }
    }

    func testTabsByTapAndSwipe() {
        launch()
        tapTabs()
        swipeTabs()
    }

    /// A tap glides the pages themselves, and a finger can take them over on the way.
    func testTabTapGlides() {
        launch()
        assertShows(0, "запуск")
        tabButton(2).tap()
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertFalse(app.otherElements["pager.tapFade"].exists, "Знімок екрана замість руху сторінок")
        assertShows(2, "дотик")
        XCTAssertTrue(tabButton(2).isSelected)
        tabButton(1).tap()
        assertShows(1, "дотик")
        app.swipeRight(velocity: .fast)
        assertShows(0, "свайп після дотику")
    }

    func testHeldSwipeThenReverseAndTap() {
        launch()
        assertShows(0, "запуск")
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.45))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.45))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 2.3)
        assertShows(1, "свайп із затримкою")
        app.swipeRight()
        assertShows(0, "зворотний свайп")
        tabButton(2).tap()
        assertShows(2, "дотик після свайпу")
    }

    func testDirectRoundTripAcrossLibrary() {
        launch()
        tabButton(2).tap()
        assertShows(2, "0 → 2")
        tabButton(0).tap()
        assertShows(0, "2 → 0")
    }

    /// Swipes cut short or interrupted still end on one whole tab.
    func testPagesNeverStayBetweenTabs() {
        launch()
        assertShows(0, "запуск")
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.45))
        // Let go a little under half way, slowly: back where it was.
        middle.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.45)),
                     withVelocity: .slow, thenHoldForDuration: 0.3)
        assertShows(0, "короткий свайп")
        // A swipe with a tap on the bar right after it.
        app.swipeLeft(velocity: .fast)
        tabButton(2).tap()
        assertShows(2, "дотик під час свайпу")
        // Two swipes back to back, several times over: one green pass says little about a swipe that is lost
        // now and then.
        for round in 1...5 {
            if round > 1 {
                tabButton(2).tap()
                assertShows(2, "коло \(round): дотик")
            }
            app.swipeRight(velocity: .fast)
            app.swipeRight(velocity: .fast)
            assertShows(0, "коло \(round): два свайпи поспіль")
        }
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

    /// Classic navigation: a tap and a swipe land on a drawn page, with no picture of the screen left over it.
    func testClassicTabsNeverBlank() {
        launch(classic: true)
        assertShows(0, "запуск")
        func arrives(_ index: Int, _ how: String) {
            Thread.sleep(forTimeInterval: 0.3)
            assertShows(index, how)
            Thread.sleep(forTimeInterval: 1)
            XCTAssertFalse(app.otherElements["pager.tapFade"].exists, "Знімок лишився після «\(how)»")
        }
        tabButton(1).tap()
        arrives(1, "дотик")
        tabButton(2).tap()
        arrives(2, "дотик")
        app.swipeRight()
        arrives(1, "свайп вправо")
        app.swipeLeft()
        arrives(2, "свайп вліво")
    }

    func testPlayerCancelledPullAndRapidReopen() {
        for classic in [false, true] {
            launch(classic: classic)
            let mini = app.staticTexts["Test tone"].firstMatch
            tap(mini)
            let close = app.buttons["Закрити"].firstMatch
            XCTAssertTrue(close.waitForExistence(timeout: 6))
            let cover = app.buttons["Збільшити обкладинку"].firstMatch
            let point = cover.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            point.press(forDuration: 0.05, thenDragTo: point.withOffset(CGVector(dx: 0, dy: 64)),
                        withVelocity: .slow, thenHoldForDuration: 0.3)
            XCTAssertTrue(close.isHittable)
            close.tap()
            XCTAssertTrue(mini.waitForExistence(timeout: 5))
            mini.doubleTap()
            XCTAssertTrue(close.waitForExistence(timeout: 5))
            close.tap()
            XCTAssertTrue(tabButton(0).exists, "Одразу після закриття вкладок немає")
            let available = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"),
                                                     object: tabButton(0))
            wait(for: [available], timeout: 6)
            app.terminate()
        }
    }

    /// The player closed by a swipe down on its cover, in both navigations; its queue is there when it opens again.
    func testPlayerCloseBySwipeBothNavigations() {
        for classic in [false, true] {
            launch(classic: classic)
            tap(app.staticTexts["Test tone"].firstMatch)
            let close = app.buttons["Закрити"].firstMatch
            XCTAssertTrue(close.waitForExistence(timeout: 6), "Плеєр не відкрився")
            let pause = app.buttons["Пауза"].firstMatch
            if pause.exists { tap(pause) }
            let cover = app.buttons["Збільшити обкладинку"].firstMatch
            XCTAssertTrue(cover.waitForExistence(timeout: 6), "Немає обкладинки")
            let from = cover.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let down = from.withOffset(CGVector(dx: 0, dy: app.windows.firstMatch.frame.height * 0.6))
            from.press(forDuration: 0.05, thenDragTo: down)
            Thread.sleep(forTimeInterval: 1.5)
            XCTAssertFalse(close.exists && close.isHittable, "Свайп не закрив плеєр")
            XCTAssertTrue(tabButton(0).isHittable, "Після свайпу вкладки недоступні")
            let mini = app.staticTexts.matching(NSPredicate(format: "label == %@", "Test tone"))
                .allElementsBoundByIndex.first { $0.isHittable }
            XCTAssertNotNil(mini, "Не видно міні-плеєра")
            mini?.tap()
            Thread.sleep(forTimeInterval: 2) // the lists are built 0.7 s after the opening
            tap(app.buttons["Черга"].firstMatch)
            XCTAssertTrue(app.staticTexts["Second tone"].firstMatch.waitForExistence(timeout: 6), "Черга порожня")
            app.terminate()
        }
    }

    private func tap(_ element: XCUIElement, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 6), "Немає \(element)", line: line)
        element.tap()
        Thread.sleep(forTimeInterval: 1)
    }

    /// The large cover in the middle of the screen is the one of the song the player names.
    private func assertCover(_ title: String, _ how: String, line: UInt = #line) {
        let cover = app.buttons["Збільшити обкладинку"].firstMatch
        XCTAssertTrue(cover.waitForExistence(timeout: 6), "Немає обкладинки після «\(how)»", line: line)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(cover.value as? String, title, "Обкладинка не тієї пісні після «\(how)»", line: line)
        XCTAssertEqual(cover.frame.midX, app.windows.firstMatch.frame.midX, accuracy: 6,
                       "Обкладинка не посередині після «\(how)»", line: line)
        frame("cover-\(how)")
    }

    private func frame(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func openPlayerAndBack() {
        tap(app.staticTexts["Test tone"].firstMatch)
        XCTAssertTrue(app.buttons["Закрити"].firstMatch.waitForExistence(timeout: 6), "Плеєр не відкрився")
        // Paused: the tones are four seconds long and would go on to the next song in the middle of a check.
        let pause = app.buttons["Пауза"].firstMatch
        if pause.exists { tap(pause) }
        assertCover("Test tone", "відкриття")
        // Next and previous: the song named in the player changes.
        tap(app.buttons["Наступна"].firstMatch)
        XCTAssertTrue(app.staticTexts["Second tone"].firstMatch.waitForExistence(timeout: 6), "Наступна не перемкнула")
        assertCover("Second tone", "наступна")
        tap(app.buttons["Попередня"].firstMatch)
        // After three seconds of a song "previous" starts it again; the second tap then goes back.
        if app.buttons["Збільшити обкладинку"].firstMatch.value as? String != "Test tone" {
            tap(app.buttons["Попередня"].firstMatch)
        }
        XCTAssertTrue(app.staticTexts["Test tone"].firstMatch.waitForExistence(timeout: 6), "Попередня не повернула")
        assertCover("Test tone", "попередня")
        // The queue there and back.
        tap(app.buttons["Черга"].firstMatch)
        XCTAssertTrue(app.staticTexts["Second tone"].firstMatch.waitForExistence(timeout: 6), "Черга не показує пісень")
        tap(app.buttons["Черга"].firstMatch)
        assertCover("Test tone", "черга")
        // Repeating one song: the button says so after at most three taps.
        let one = app.buttons["Повторювати цей трек"].firstMatch
        for _ in 0..<3 where !one.exists {
            let next = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "Повтор вимкнено",
                                                        "Повторювати чергу / плейлист")).firstMatch
            tap(next)
        }
        XCTAssertTrue(one.exists, "Повтор однієї не вмикається")
        // A swipe on the cover changes the song, and the cover that arrives is its own.
        app.buttons["Збільшити обкладинку"].firstMatch.swipeLeft()
        assertCover("Second tone", "свайп обкладинки")
        // Off again: the mode is saved, and a later test on this simulator must not start with it.
        let off = app.buttons["Повтор вимкнено"].firstMatch
        for _ in 0..<3 where !off.exists {
            let on = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "Повторювати цей трек",
                                                      "Повторювати чергу / плейлист")).firstMatch
            tap(on)
        }
        XCTAssertTrue(off.exists, "Повтор не вимикається")
        // For the eye: the queue's row, the name and the picture of the same song.
        tap(app.buttons["Черга"].firstMatch)
        frame("cover-черга після свайпу")
        tap(app.buttons["Черга"].firstMatch)
        tap(app.buttons["Закрити"].firstMatch)
        XCTAssertTrue(tabButton(0).isHittable, "Після закриття плеєра вкладки недоступні")
        // Opened again, still built: the same song and its cover.
        // The mini player's name, not the same words in the closed player: a tap there went nowhere.
        let mini = app.staticTexts.matching(NSPredicate(format: "label == %@", "Second tone"))
            .allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(mini, "Не видно міні-плеєра")
        mini?.tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(app.buttons["Закрити"].firstMatch.isHittable, "Плеєр не відкрився повторно")
        assertCover("Second tone", "повторне відкриття")
        // The timeline and the queue are built anew after a closing.
        XCTAssertTrue(app.descendants(matching: .any)["player.timeline"].firstMatch.waitForExistence(timeout: 6), "Немає шкали часу")
        Thread.sleep(forTimeInterval: 1) // the lists are built 0.7 s after the opening
        tap(app.buttons["Черга"].firstMatch)
        XCTAssertTrue(app.staticTexts["Second tone"].firstMatch.waitForExistence(timeout: 6), "Черга після повторного відкриття порожня")
        frame("cover-черга після повторного відкриття")
        tap(app.buttons["Черга"].firstMatch)
        tap(app.buttons["Закрити"].firstMatch)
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
