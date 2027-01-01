import XCTest

/// The pictures the reviewer accepts 0.7.2 by (F13): every page at its top and at its end over the dock,
/// with the text one size larger than default. No network; the lists are filled by the UI-test seed.
final class AcceptanceFramesTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    private func launch(_ size: String = "UICTContentSizeCategoryXL", offline: Bool = true, extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-phone.offline", offline ? "YES" : "NO", "-ui_lang", "uk",
                                "-uiTestPlayer", "-uiTestSeed", "-UIPreferredContentSizeCategoryName", size] + extra
        app.launch()
        // Classic navigation is the system's own tab view: its buttons carry no identifiers of ours.
        let tab = extra.contains("-phone.classicTabs") ? app.tabBars.buttons.firstMatch : app.tab(0)
        XCTAssertTrue(tab.waitForExistence(timeout: 20))
    }

    private func button(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
    }

    private func snapshot(_ name: String) {
        Thread.sleep(forTimeInterval: 0.8)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Top, a middle position and the end of the page on screen.
    private func pages(_ name: String) {
        snapshot(name + "-top")
        app.swipeUp()
        snapshot(name + "-scrolled")
        for _ in 0..<5 { app.swipeUp(velocity: .fast) }
        snapshot(name + "-end")
    }

    private func back() {
        var back = app.navigationBars.buttons["BackButton"].firstMatch
        if !back.exists { back = app.navigationBars.buttons.element(boundBy: 0) }
        if back.waitForExistence(timeout: 3) { back.tap() }
    }

    private func open(_ row: String) -> Bool {
        // The pager keeps the other tabs alive: a Home tile with the same name matches first but is off screen.
        // The row is scrolled to until it can be touched above the dock.
        let matches = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", row))
        let dock = app.otherElements["phone.dock"].firstMatch
        for _ in 0..<6 {
            _ = matches.firstMatch.waitForExistence(timeout: 2)
            let top = dock.exists ? dock.frame.minY : app.frame.maxY
            if let target = matches.allElementsBoundByIndex.first(where: { $0.isHittable && $0.frame.maxY <= top }) {
                target.tap()
                return true
            }
            app.swipeUp(velocity: .slow)
        }
        XCTFail("Немає кнопки «\(row)»")
        return false
    }

    /// 0.7.3 S6: snow over a dark and a light theme, «Мало» and «Більше», Large and xLarge. The tabs are tapped with
    /// the snow on screen, so it lets touches through.
    func testSnowFrames() {
        // Snow is off by default: without the switch these frames never had a single flake to check.
        for (name, extra) in [("dark-few", ["-phone.themeID", "shovk", "-phone.snow", "YES", "-phone.snow.level", "few"]),
                              ("light-more", ["-phone.themeID", "perly", "-phone.snow", "YES", "-phone.snow.level", "more"])] {
            for size in ["UICTContentSizeCategoryL", "UICTContentSizeCategoryXL"] {
                launch(size, extra: extra)
                let tag = "S-snow-" + name + (size.hasSuffix("XL") ? "-xl" : "-l")
                snapshot(tag + "-home")
                app.tab(1).tap()
                XCTAssertTrue(app.tab(1).isSelected)
                snapshot(tag + "-library")
                let mini = app.staticTexts["Test tone"].firstMatch
                XCTAssertTrue(mini.waitForExistence(timeout: 15), "Немає міні-плеєра")
                mini.tap()
                snapshot(tag + "-player")
                app.terminate()
            }
        }
    }

    /// F28: dragging along the tab bar turns the page once the finger is let go.
    func testDraggingTheTabBar() {
        launch()
        let first = app.tab(0), last = app.tab(2)
        first.press(forDuration: 0.05, thenDragTo: last)
        snapshot("F28-drag-release")
        XCTAssertTrue(last.isSelected)
        // On iOS 26 this is the system tab bar (F37): where a finger lifted away from it lands is Apple's rule,
        // so only the drag along the bar is checked.
    }

    /// IMG_0979: the tab bar stands where the system's does, just over the home indicator, in every state.
    func testTheDockStaysAtTheBottom() {
        launch()
        func check(_ state: String) {
            Thread.sleep(forTimeInterval: 0.8)
            let tab = app.tab(0)
            XCTAssertTrue(tab.waitForExistence(timeout: 8), state)
            let gap = app.frame.maxY - tab.frame.maxY
            XCTAssertLessThanOrEqual(gap, 34, "\(state): під панеллю \(gap) pt")
            XCTAssertGreaterThanOrEqual(gap, 8, "\(state): панель за краєм")
        }
        check("запуск")
        snapshot("F41-dock-bottom")
        app.tab(1).tap()
        XCTAssertTrue(app.navigationBars["Медіатека"].waitForExistence(timeout: 8), "сторінка не перемкнулась")
        check("інша вкладка")
        app.tab(0).tap()
        app.staticTexts["Test tone"].firstMatch.tap()
        let close = app.buttons["Черга"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        app.swipeDown(velocity: .fast)
        check("закрили плеєр")
        XCUIDevice.shared.press(.home)
        app.activate()
        check("повернення з фону")
        app.tab(2).tap()
        let search = app.searchFields.firstMatch.exists ? app.searchFields.firstMatch : app.textFields.firstMatch
        if search.waitForExistence(timeout: 5) {
            search.tap()
            search.typeText("a\n")
            check("після клавіатури")
        }
        snapshot("F41-dock-bottom-after")
    }

    /// F37: the glass of the dock, as it is and on a warm phone (the blur must stay).
    func testDockGlass() {
        for (state, name) in [("nominal", "F37-dock-glass"), ("serious", "F37-dock-hot")] {
            launch(extra: ["-PMThermal", state])
            app.swipeUp()
            snapshot(name)
            app.terminate()
        }
    }

    func testHomeLibraryAndSearch() {
        launch()
        pages("home")
        app.tab(1).tap()
        pages("library")
        app.tab(2).tap()
        pages("search")
    }

    /// The redesigned Library at the default and a larger text size.
    func testLibraryRedesign() {
        for (size, tag) in [("UICTContentSizeCategoryL", "l"), ("UICTContentSizeCategoryXL", "xl")] {
            launch(size, offline: false) // offline records no plays, so there would be no history
            app.tab(1).tap()
            pages("library-redesign-" + tag)
            app.terminate()
        }
    }

    func testCollections() {
        launch()
        app.tab(1).tap()
        if open("Плейлисти") {
            snapshot("playlists")
            if open("Вечірній плейлист") {
                pages("playlist")
                back()
            }
            back()
        }
        app.tab(1).tap()
        if open("Вподобані") {
            pages("liked")
            back()
        }
    }

    func testSettingsPages() {
        launch()
        app.tab(0).tap()
        let gear = app.navigationBars.buttons["Налаштування"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 10))
        gear.tap()
        pages("settings")
        for _ in 0..<5 { app.swipeDown(velocity: .fast) }
        for (row, name) in [("Відтворення", "playback"), ("Офлайн і дані", "offline"),
                            ("Оформлення", "appearance")] {
            if open(row) {
                pages(name)
                back()
                for _ in 0..<3 { app.swipeDown(velocity: .fast) }
            }
        }
        let info = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Детальніше")).firstMatch
        if info.waitForExistence(timeout: 3), info.isHittable {
            info.tap()
            snapshot("info-open")
        }
    }

    /// The owner's evening screenshots of 24.12: no hole over the first song, and a bar of the theme's own colour.
    func testOfflineListsAndHeaders() {
        for size in ["UICTContentSizeCategoryL", "UICTContentSizeCategoryXL"] {
            launch(size, extra: ["-phone.themeID", "bordo"])
            let tag = "offline-" + (size.hasSuffix("XL") ? "xl" : "l")
            app.tab(0).tap()
            let gear = app.navigationBars.buttons["Налаштування"].firstMatch
            XCTAssertTrue(gear.waitForExistence(timeout: 10))
            gear.tap()
            app.swipeUp()
            snapshot(tag + "-settings-scrolled")
            app.swipeDown(velocity: .fast)
            guard open("Офлайн і дані") else { return }
            for name in ["Альбоми", "Черга", "Пісні"] {
                let segment = app.segmentedControls.buttons[name].firstMatch
                for _ in 0..<4 where !(segment.exists && segment.isHittable) { app.swipeUp(velocity: .slow) }
                XCTAssertTrue(segment.waitForExistence(timeout: 3), name)
                segment.tap()
                snapshot(tag + "-" + name)
            }
            app.swipeUp(velocity: .slow)
            snapshot(tag + "-songs-under-bar")
            app.terminate()
        }
    }

    /// The owner's screenshots of 25.12: the player's title block, Search's section gaps and genre photos, and the
    /// artist page's header. Online: the photos and the artist page come from YouTube Music.
    func testShotsFrames() {
        for (size, tag) in [("UICTContentSizeCategoryL", "l"), ("UICTContentSizeCategoryXL", "xl")] {
            launch(size, offline: false, extra: ["-phone.themeID", "bordo"])
            let mini = app.staticTexts["Test tone"].firstMatch
            XCTAssertTrue(mini.waitForExistence(timeout: 15))
            mini.tap()
            XCTAssertTrue(app.buttons["Черга"].firstMatch.waitForExistence(timeout: 10))
            snapshot("shots-player-" + tag)
            app.terminate()

            launch(size, offline: false, extra: ["-phone.themeID", "bordo"])
            app.tab(2).tap()
            Thread.sleep(forTimeInterval: 8)
            pages("shots-search-" + tag)
            for _ in 0..<5 { app.swipeDown(velocity: .fast) }
            let field = app.searchFields.firstMatch
            if field.waitForExistence(timeout: 5) {
                field.tap()
                field.typeText("The Weeknd\n")
                let artist = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "слухач")).firstMatch
                if artist.waitForExistence(timeout: 20) {
                    artist.tap()
                    Thread.sleep(forTimeInterval: 8)
                    snapshot("shots-artist-" + tag)
                }
            }
            app.terminate()
        }
    }

    func testProfile() {
        launch()
        let account = app.navigationBars.descendants(matching: .any)["Акаунт"].firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 10))
        account.tap()
        pages("profile")
        for _ in 0..<5 { app.swipeDown(velocity: .fast) }
        if open("Редагувати") { snapshot("profile-edit") }
    }

    /// 0889/0895/0955/0962: the «і» sheet with larger text.
    func testInfoSheet() {
        launch()
        let gear = app.navigationBars.buttons["Налаштування"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 10))
        gear.tap()
        guard open("Офлайн і дані") else { return }
        let info = app.buttons["Детальніше, Кеш"].firstMatch
        for _ in 0..<5 where !(info.exists && info.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(info.waitForExistence(timeout: 3))
        snapshot("XL-storage-card")
        info.tap()
        snapshot("InfoTip-xLarge")
    }

    /// 0972: the card of a song that could not play.
    func testIssueCard() {
        launch(extra: ["-uiTestIssue"])
        XCTAssertTrue(app.staticTexts["Зв'язок із YouTube перервався."].firstMatch.waitForExistence(timeout: 10))
        snapshot("F36-issue-card")
    }

    /// 0978: «До виконавця» for a song by two performers.
    func testArtistChoice() {
        launch(offline: false, extra: ["-uiTestDuet"])
        let mini = app.staticTexts["Test tone"].firstMatch
        XCTAssertTrue(mini.waitForExistence(timeout: 15))
        mini.tap()
        let more = app.buttons["Додатково"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 8))
        more.tap()
        // The player's artist line under the menu has the same label: the menu's row is the other one.
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND identifier != %@",
                                                   "До виконавця", "player.artist")).firstMatch
        for _ in 0..<3 where !(row.exists && row.isHittable) { app.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.staticTexts["Billie Eilish"].firstMatch.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 3)
        snapshot("F40-artist-choice-xLarge")
    }

    /// IMG_1039 and IMG_1038: the song menu from the queue's rows down, and the icon sets with one chosen.
    func testSongMenuAndIconFrames() {
        for (size, tag) in [("UICTContentSizeCategoryL", "l"), ("UICTContentSizeCategoryXL", "xl")] {
            launch(size, extra: ["-uiTestQueue"])
            let mini = app.staticTexts["Bad Romance"].firstMatch
            XCTAssertTrue(mini.waitForExistence(timeout: 15))
            mini.tap()
            let more = app.buttons["Додатково"].firstMatch
            XCTAssertTrue(more.waitForExistence(timeout: 8))
            more.tap()
            let timer = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Таймер сну")).firstMatch
            for _ in 0..<4 where !(timer.exists && timer.isHittable) { app.swipeUp() }
            snapshot("IMG1039-menu-\(tag)")
            app.swipeUp()
            snapshot("IMG1039-menu-end-\(tag)")
            app.terminate()

            launch(size)
            app.tab(0).tap()
            let gear = app.navigationBars.buttons["Налаштування"].firstMatch
            XCTAssertTrue(gear.waitForExistence(timeout: 10))
            gear.tap()
            XCTAssertTrue(open("Оформлення"))
            let vivid = app.buttons["icons.vivid"].firstMatch
            for _ in 0..<5 where !(vivid.exists && vivid.isHittable) { app.swipeUp() }
            snapshot("IMG1038-icons-\(tag)")
            vivid.tap()
            snapshot("IMG1038-icons-vivid-\(tag)")
            app.buttons["icons.theme"].firstMatch.tap()
            app.terminate()
        }
    }

    /// IMG_1040: a choice menu open over the switches, in a dark and a light theme.
    func testChoiceMenuFrames() {
        for (theme, tag) in [("shovk", "dark"), ("perly", "light")] {
            // The transition style moved into the mix sheet; the queue's choice is the menu under the switches.
            launch("UICTContentSizeCategoryL", extra: ["-phone.themeID", theme])
            app.tab(0).tap()
            let gear = app.navigationBars.buttons["Налаштування"].firstMatch
            XCTAssertTrue(gear.waitForExistence(timeout: 10))
            gear.tap()
            XCTAssertTrue(open("Відтворення"))
            let style = app.buttons["choice.Коли скінчиться"].firstMatch
            for _ in 0..<4 where !(style.exists && style.isHittable) { app.swipeUp() }
            XCTAssertTrue(style.waitForExistence(timeout: 5))
            style.tap()
            Thread.sleep(forTimeInterval: 1)
            snapshot("IMG1040-menu-\(tag)")
            app.terminate()
        }
    }

    /// The playback and lyrics settings at the large text size (PLAN-ios-073-harmony).
    func testHarmonyFramesXL() {
        for (page, frames) in [("Відтворення", 3), ("Тексти пісень", 1)] {
            launch("UICTContentSizeCategoryXL")
            app.tab(0).tap()
            let gear = app.navigationBars.buttons["Налаштування"].firstMatch
            XCTAssertTrue(gear.waitForExistence(timeout: 10))
            gear.tap()
            XCTAssertTrue(open(page))
            let name = page == "Відтворення" ? "playback" : "lyrics"
            for index in 1...frames {
                snapshot("HARM-\(name)-\(index)")
                app.swipeUp()
            }
            app.terminate()
        }
    }

    /// IMG_1042: a long list scrolled under its pinned search, before and after the player was opened over it.
    func testPinnedSearchFrames() {
        launch("UICTContentSizeCategoryL")
        app.tab(1).tap()
        let liked = button("Вподобані")
        XCTAssertTrue(liked.waitForExistence(timeout: 10))
        liked.tap()
        // Newest first: the last song liked of the seed's eight stands on top, and rows off screen do not exist yet.
        XCTAssertTrue(app.staticTexts["Test Drive 8"].firstMatch.waitForExistence(timeout: 8))
        app.swipeUp()
        snapshot("IMG1042-scrolled")
        let mini = app.staticTexts["Test tone"].firstMatch
        XCTAssertTrue(mini.waitForExistence(timeout: 8))
        mini.tap()
        let close = app.buttons["Закрити"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        close.tap()
        Thread.sleep(forTimeInterval: 2)
        snapshot("IMG1042-after-close-button")
        mini.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.09))
        top.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)))
        Thread.sleep(forTimeInterval: 2)
        snapshot("IMG1042-after-close-swipe")
    }

    /// 0977: an album page. The one test here that needs YouTube.
    func testAlbumPage() {
        launch(offline: false)
        app.tab(2).tap()
        let search = app.searchFields.firstMatch.exists ? app.searchFields.firstMatch : app.textFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("Abbey Road Beatles\n")
        let album = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@",
                                                     "Abbey Road", "Альбом")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 30), "пошук не показав альбом")
        album.tap()
        XCTAssertTrue(app.buttons["Відтворити"].firstMatch.waitForExistence(timeout: 30))
        Thread.sleep(forTimeInterval: 3)
        pages("F39-album-xLarge")
    }

    /// IMG_0980: the four numbers of the profile, at the default text size and at a larger one.
    func testProfileFigures() {
        for (size, name) in [("UICTContentSizeCategoryL", "F42-profile-figures"),
                             ("UICTContentSizeCategoryXL", "F42-profile-figures-xLarge")] {
            launch(size)
            let account = app.navigationBars.descendants(matching: .any)["Акаунт"].firstMatch
            XCTAssertTrue(account.waitForExistence(timeout: 10))
            account.tap()
            XCTAssertTrue(app.staticTexts["За 30 днів"].firstMatch.waitForExistence(timeout: 8))
            snapshot(name)
            app.terminate()
        }
    }

    /// IMG_0981: the titles of the three tabs in the bar, unscrolled and scrolled, at the default and a larger
    /// text size. "Медіатека" and "Пошук" stand at the same height.
    func testRootTitles() {
        for (size, suffix) in [("UICTContentSizeCategoryL", ""), ("UICTContentSizeCategoryXL", "-xLarge")] {
            launch(size)
            var heights: [CGFloat] = []
            for (tab, name, title) in [(0, "home", ""), (1, "library", "Медіатека"), (2, "search", "Пошук")] {
                app.tab(tab).tap()
                snapshot("F43-title-" + name + suffix)
                if !title.isEmpty {
                    let texts = app.navigationBars.staticTexts.matching(identifier: title).allElementsBoundByIndex
                    if let text = texts.first(where: { $0.isHittable }) {
                        heights.append(text.frame.midY)
                    } else {
                        XCTFail("Немає заголовка «\(title)»")
                    }
                }
                app.swipeUp()
                snapshot("F43-title-" + name + "-scrolled" + suffix)
            }
            if heights.count == 2 {
                XCTAssertEqual(heights[0], heights[1], accuracy: 6, "Заголовки на різній висоті")
            }
            app.terminate()
        }
    }

    /// Offline music: the value of «Завантажувати наперед» stands on the right like its neighbours', also when the
    /// row takes two lines.
    func testLoadAheadRow() {
        for (size, tag) in [("UICTContentSizeCategoryL", "l"), ("UICTContentSizeCategoryXL", "xl")] {
            launch(size)
            app.tab(0).tap()
            let gear = app.navigationBars.buttons["Налаштування"].firstMatch
            XCTAssertTrue(gear.waitForExistence(timeout: 10), "Немає кнопки налаштувань")
            gear.tap()
            let offline = button("Офлайн і дані")
            for _ in 0..<4 where !offline.isHittable { app.swipeUp() }
            offline.tap()
            let choice = app.buttons.matching(identifier: "choice.Завантажувати наперед").firstMatch
            for _ in 0..<5 where !choice.isHittable { app.swipeUp() }
            XCTAssertTrue(choice.exists, "Немає рядка «Завантажувати наперед»")
            snapshot("load-ahead-row-" + tag)
            app.terminate()
        }
    }

    /// IMG_0983: the heading over the queue and over the similar songs gives the song the same width.
    func testQueueHeadingWidth() {
        launch(offline: false, extra: ["-uiTestDuet"])
        let mini = app.staticTexts["Test tone"].firstMatch
        XCTAssertTrue(mini.waitForExistence(timeout: 15))
        mini.tap()
        let queue = app.buttons["Черга"].firstMatch
        XCTAssertTrue(queue.waitForExistence(timeout: 10))
        queue.tap()
        func width() -> CGFloat {
            Thread.sleep(forTimeInterval: 1)
            let artists = app.buttons.matching(identifier: "player.artist").allElementsBoundByIndex
            guard let artist = artists.first(where: { $0.isHittable }) else {
                XCTFail("Немає виконавця в шапці")
                return 0
            }
            return artist.frame.width
        }
        let opened = width()
        snapshot("F44-queue-heading")
        let similar = app.segmentedControls.buttons["Схожі"].firstMatch
        XCTAssertTrue(similar.waitForExistence(timeout: 5))
        similar.tap()
        XCTAssertEqual(width(), opened, accuracy: 0.5, "На «Схожих» інша ширина")
        Thread.sleep(forTimeInterval: 4)
        snapshot("F44-related-heading")
        app.segmentedControls.buttons["Черга"].firstMatch.tap()
        XCTAssertEqual(width(), opened, accuracy: 0.5, "Після повернення інша ширина")
    }

    /// IMG_1017, IMG_1018: our tab bar is as wide as the mini player; both navigations for the frames.
    func testTabBarWidth() {
        for (name, extra) in [("F46-bar", [String]()), ("F46-bar-fill", ["-PMTabFill"]),
                              ("F46-bar-classic", ["-phone.classicTabs", "YES"])] {
            launch(extra: extra)
            let first = app.tab(0).exists ? app.tab(0)
                : app.tabBars.buttons.element(boundBy: 0)
            let bar = app.tabBars.buttons.allElementsBoundByIndex.map(\.frame)
            print("PMTAB \(name) screen=\(app.frame.width) buttons=\(bar) first=\(first.frame)")
            snapshot(name)
            app.swipeUp()
            snapshot(name + "-scrolled")
            if extra.isEmpty {
                let last = app.tab(2)
                XCTAssertEqual(first.frame.minX, app.frame.width - last.frame.maxX, accuracy: 1, "несиметрично")
                XCTAssertLessThanOrEqual(first.frame.minX, 28, "панель вужча за міні-плеєр")
                XCTAssertGreaterThanOrEqual(first.frame.minX, 18, "панель ширша за міні-плеєр")
                XCTAssertEqual(first.frame.width, last.frame.width, accuracy: 1, "вкладки не рівні")
            }
            app.terminate()
        }
    }

    /// IMG_1026: the offset strip's buttons work and no touch falls through to a line under it.
    func testLyricsOffsetStrip() {
        launch(extra: ["-uiTestLyrics"])
        app.staticTexts["Test tone"].firstMatch.tap()
        let text = app.buttons["Текст"].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 10))
        text.tap()
        let size = app.buttons["Точність підсвічування тексту"].firstMatch
        XCTAssertTrue(size.waitForExistence(timeout: 10))
        size.tap()
        let item = app.buttons["Зсув тексту"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()
        let earlier = app.buttons["Текст раніше"].firstMatch, later = app.buttons["Текст пізніше"].firstMatch
        let value = app.buttons["Зсув тексту"].firstMatch
        XCTAssertTrue(later.waitForExistence(timeout: 5))
        let start = value.value as? String
        later.tap()
        later.tap()
        XCTAssertNotEqual(value.value as? String, start, "«+» не спрацював")
        snapshot("F47-offset")
        earlier.tap()
        // The top edge of the button, away from the glyph, counts too.
        earlier.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        XCTAssertEqual(value.value as? String, start, "«−» не спрацював")
        let position = app.descendants(matching: .any)["player.timeline"].firstMatch.value as? String
        XCTAssertEqual(position?.hasPrefix("0:00"), true, "дотик провалився в текст і перемотав пісню: \(position ?? "-")")
    }

    /// The switch for words found on the phone is where the text is read, not only in Settings.
    func testLyricsWordSwitch() {
        launch(extra: ["-uiTestLyrics"])
        app.staticTexts["Test tone"].firstMatch.tap()
        let text = app.buttons["Текст"].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 10))
        text.tap()
        let menu = app.buttons["Точність підсвічування тексту"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        menu.tap()
        let words = app.descendants(matching: .any)["Розпізнавання слів"].firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 5), "у меню тексту немає розпізнавання слів")
        snapshot("WORDS-menu")
    }

    func testPlayerPanels() {
        launch()
        let mini = app.staticTexts["Test tone"].firstMatch
        XCTAssertTrue(mini.waitForExistence(timeout: 15))
        mini.tap()
        XCTAssertTrue(app.buttons["Черга"].firstMatch.waitForExistence(timeout: 10))
        snapshot("player")
        for (label, name) in [("Текст", "lyrics"), ("Черга", "queue")] {
            app.buttons[label].firstMatch.tap()
            snapshot("player-" + name)
            app.buttons[label].firstMatch.tap()
        }
    }
}
