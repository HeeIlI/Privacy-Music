import XCTest

/// Opens the tabs, every Library category and the Settings screens with Privacy mode on (no network), checks that
/// each screen appears and keeps a screenshot of it. Labels are the Ukrainian source strings (ui_lang = uk).
final class NavigationSmokeTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", "YES", "-ui_lang", "uk"]
        app.launch()
    }

    private func button(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
    }

    /// A tab of the app's own bar, or of the system one (classic navigation, iOS 17).
    private func tabButton(_ label: String) -> XCUIElement {
        let index = ["Головна", "Медіатека", "Пошук"].firstIndex(of: label) ?? 0
        let own = app.buttons["tab.\(index)"].firstMatch
        if own.waitForExistence(timeout: 10) { return own }
        let system = app.tabBars.buttons[label]
        if !system.exists { print(app.debugDescription) }
        return system
    }

    private func shows(_ title: String) -> Bool {
        app.navigationBars[title].waitForExistence(timeout: 6) || app.navigationBars.staticTexts[title].exists
    }

    private func snapshot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "UI-" + name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func back() {
        // The system back button: its label follows the system, its identifier does not.
        var back = app.navigationBars.buttons["BackButton"].firstMatch
        if !back.exists { back = app.navigationBars.buttons.element(boundBy: 0) }
        if back.waitForExistence(timeout: 3) { back.tap() }
    }

    /// Taps a row (scrolling once if it is below the fold), checks the title, keeps a screenshot, goes back.
    private func visit(_ row: String, title: String) {
        var target = button(row)
        if !target.waitForExistence(timeout: 4) {
            app.swipeUp()
            _ = target.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(target.exists, "Немає кнопки «\(row)»")
        guard target.exists else { return }
        // Every tab is alive off screen: take the match that can be touched.
        target = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", row))
            .allElementsBoundByIndex.first(where: { $0.isHittable }) ?? target
        target.tap()
        // Collection pages (F26) keep their name in the header, not in the bar, until scrolled.
        XCTAssertTrue(shows(title) || app.staticTexts[title].firstMatch.exists, "Не відкрився екран «\(title)» після «\(row)»")
        snapshot(title)
        back()
    }

    private func openSettings() {
        tabButton("Головна").tap()
        let gear = app.navigationBars.buttons["Налаштування"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 10), "Немає кнопки налаштувань на Головній")
        gear.tap()
        XCTAssertTrue(shows("Налаштування"), "Не відкрилися Налаштування")
    }

    func testTabsOpen() {
        for tab in ["Головна", "Медіатека", "Пошук"] {
            let item = tabButton(tab)
            XCTAssertTrue(item.waitForExistence(timeout: 10), "Немає вкладки «\(tab)»")
            item.tap()
            snapshot("Tab-" + tab)
        }
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 6), "Немає поля пошуку")
    }

    func testLibraryCategoriesOpen() {
        tabButton("Медіатека").tap()
        for row in ["Плейлисти", "Вподобані", "Альбоми", "Виконавці", "Завантажено", "Історія", "На цьому пристрої"] {
            visit(row, title: row)
        }
    }

    func testSettingsScreensOpen() {
        openSettings()
        snapshot("Налаштування")
        visit("Кольори, фон і обкладинки", title: "Оформлення")
        visit("Звук і переходи", title: "Звук і переходи")
        visit("Офлайн-музика", title: "Офлайн-музика")
        visit("Приватний режим увімкнено", title: "Приватність")
        visit("Синхронізація", title: "Синхронізація")
        let equalizer = button("Еквалайзер")
        if !equalizer.waitForExistence(timeout: 4) { app.swipeDown() }
        XCTAssertTrue(equalizer.waitForExistence(timeout: 4), "Немає кнопки «Еквалайзер»")
        equalizer.tap()
        XCTAssertTrue(shows("Еквалайзер"), "Не відкрився еквалайзер")
        snapshot("Еквалайзер")
        app.buttons["Готово"].firstMatch.tap()
    }

    func testStatisticsIsReachableFromAccount() {
        tabButton("Головна").tap()
        // The toolbar gives the label to the avatar inside the bar button, not to the button itself.
        let account = app.navigationBars.descendants(matching: .any)["Акаунт"].firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 10), "Немає аватара на Головній")
        account.tap()
        snapshot("Акаунт")
        visit("Уся статистика", title: "Статистика")
    }

    func testDiagnosticsIsReachable() {
        openSettings()
        let sound = button("Звук і переходи")
        XCTAssertTrue(sound.waitForExistence(timeout: 6))
        sound.tap()
        XCTAssertTrue(shows("Звук і переходи"))
        // The row is the last one of a long form: scroll the form itself (not the middle of the screen, where a
        // slider may take the drag) and look it up by its identifier.
        let row = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label BEGINSWITH %@",
                                                   "settings.diagnostics", "Діагностика")).firstMatch
        // The form of this screen (the Settings list below it in the stack is a collection view too).
        let form = app.collectionViews.containing(NSPredicate(format: "label == %@", "Енергозбереження")).firstMatch
        for _ in 0..<4 where !(row.exists && row.isHittable) {
            if form.exists { form.swipeUp(velocity: .slow) } else { app.swipeUp() }
            _ = row.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Немає кнопки «Діагностика»")
        guard row.exists else { return }
        row.tap()
        XCTAssertTrue(shows("Діагностика"), "Не відкрився екран «Діагностика»")
        snapshot("Діагностика")
        back()
    }
}
