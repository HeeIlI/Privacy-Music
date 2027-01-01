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
        let own = app.tab(index)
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
        for row in ["Плейлисти", "Вподобані", "Альбоми", "Виконавці", "Завантажено", "Колекція"] {
            visit(row, title: row)
        }
    }

    func testSettingsScreensOpen() {
        openSettings()
        snapshot("Налаштування")
        visit("Оформлення", title: "Оформлення")
        visit("Відтворення", title: "Відтворення")
        visit("Офлайн і дані", title: "Офлайн-музика")
        visit("Приватність", title: "Приватність")
        // One level deeper: who sees what (C1).
        let privacy = button("Приватність")
        if privacy.waitForExistence(timeout: 4) {
            privacy.tap()
            visit("Що бачать інші сервіси", title: "Що бачать інші сервіси")
            back()
        }
        visit("Комп'ютер і копії", title: "Синхронізація")
        let sound = button("Звук і якість")
        if !sound.waitForExistence(timeout: 4) { app.swipeDown() }
        sound.tap()
        let equalizer = button("Еквалайзер")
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

    /// Every tab stays alive off screen, so the first match may be a hidden copy: take the one that can be touched,
    /// scrolling until it is there and clear of the dock.
    private func reach(_ query: XCUIElementQuery) -> XCUIElement? {
        let dock = app.otherElements["phone.dock"].firstMatch
        for _ in 0..<6 {
            _ = query.firstMatch.waitForExistence(timeout: 2)
            let top = dock.exists ? dock.frame.minY : app.frame.maxY
            if let found = query.allElementsBoundByIndex.first(where: { $0.isHittable && $0.frame.maxY <= top }) {
                return found
            }
            app.swipeUp()
        }
        return nil
    }

    func testDiagnosticsIsReachable() {
        openSettings()
        guard let about = reach(app.buttons.matching(identifier: "settings.about")) else {
            return XCTFail("Немає «Про застосунок»")
        }
        about.tap()
        guard let row = reach(app.buttons.matching(identifier: "settings.diagnostics")) else {
            return XCTFail("Немає кнопки «Діагностика»")
        }
        row.tap()
        XCTAssertTrue(shows("Діагностика"), "Не відкрився екран «Діагностика»")
        snapshot("Діагностика")
        // The report button must open the system's share window.
        guard let share = reach(app.buttons.matching(identifier: "diag.share")) else {
            return XCTFail("Немає кнопки «Поділитися звітом»")
        }
        share.tap()
        let opened = app.otherElements["ActivityListView"].waitForExistence(timeout: 15)
        if !opened { print("SCREEN \(app.debugDescription)") }
        XCTAssertTrue(opened, "Вікно «Поділитися» не з’явилося")
        snapshot("F45-diagnostics-share")
    }

    func testSettingsSearchAndChoiceMenu() {
        openSettings()
        let field = app.textFields["settings.search"]
        XCTAssertTrue(field.waitForExistence(timeout: 6), "Немає пошуку в налаштуваннях")
        field.tap()
        field.typeText("таймер")
        let playback = button("Відтворення")
        XCTAssertTrue(playback.waitForExistence(timeout: 4), "Пошук не знайшов «Відтворення»")
        snapshot("F16V-search")
        playback.tap()
        let timer = app.buttons["choice.Зупинити через"]
        for _ in 0..<3 where !(timer.exists && timer.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(timer.waitForExistence(timeout: 4), "Немає вибору «Зупинити через»")
        timer.tap()
        let option = button("30 хв")
        XCTAssertTrue(option.waitForExistence(timeout: 4), "Не відкрилося меню вибору")
        snapshot("F16V-choice-open")
        option.tap()
        XCTAssertTrue(timer.waitForExistence(timeout: 4))
        XCTAssertTrue(timer.label.contains("30 хв"), "Значення не збереглося: \(timer.label)")
    }
}
