import XCTest

/// Which value rebuilds the big screens when the app comes back or a song changes (hitches of 1418). What
/// rebuilt them is printed into the log.
final class BodyChangesTests: XCTestCase {
    private let file = "/tmp/pm-body-changes.txt"
    private var read = 0

    /// Its lines since the last note, for one of the screens.
    private var fresh: [String] = []

    private func rebuilt(_ screen: String) -> Int { fresh.filter { $0.hasPrefix(screen) }.count }

    private func note(_ step: String) {
        let text = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
        let lines = text.split(separator: "\n")
        print("BODY == \(step)")
        fresh = lines.dropFirst(read).map(String.init)
        for line in fresh { print("BODY \(line)") }
        read = lines.count
    }

    func testWhatRebuildsTheScreens() {
        let app = XCUIApplication()
        app.launchArguments += ["-phone.tasteComplete", "YES", "-ui_lang", "uk", "-phone.classicTabs", "YES",
                                "-uiTestTones", "-uiTestSeed", "-uiTestBodyChanges", file]
        app.launch()
        let mini = app.staticTexts["Test tone"].firstMatch
        XCTAssertTrue(mini.waitForExistence(timeout: 20), "Немає міні-плеєра")
        Thread.sleep(forTimeInterval: 4)
        note("launch")
        XCTAssertGreaterThan(read, 0, "SwiftUI нічого не записав")
        // Search's genre covers come from the network for a while after the launch: the returns are measured once
        // the screens stand still, or a cover that came late would count as the return's own work.
        for _ in 0..<15 {
            Thread.sleep(forTimeInterval: 4)
            note("settling")
            if fresh.isEmpty { break }
        }
        for pass in 1...2 {
            XCUIDevice.shared.press(.home)
            Thread.sleep(forTimeInterval: 4)
            note("background \(pass)")
            app.activate()
            Thread.sleep(forTimeInterval: 4)
            note("resume \(pass)")
            // A return changes nothing on these screens: they were rebuilt at each write of any setting.
            for screen in ["RootContent", "SearchView"] { XCTAssertLessThanOrEqual(rebuilt(screen), 1, fresh.joined(separator: "\n")) }
        }
        mini.tap()
        Thread.sleep(forTimeInterval: 3)
        note("player open")
        app.buttons["Наступна"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 4)
        note("next song")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 3)
        app.activate()
        Thread.sleep(forTimeInterval: 4)
        note("resume with the player")
    }
}
