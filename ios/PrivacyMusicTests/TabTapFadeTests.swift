import UIKit
import XCTest
@testable import PrivacyMusic

/// A UI test cannot see this layer: it waits for the app to be idle, and by then the picture is gone.
final class TabTapFadeTests: XCTestCase {
    @MainActor
    func testThePictureStandsOverTheNewPageAndGoesAway() async throws {
        let window = try XCTUnwrap(UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }.first)
        func pictures() -> Int { window.subviews.filter { $0.accessibilityIdentifier == "pager.tapFade" }.count }
        defer { TabTapFade.cancel() }
        TabTapFade.run(dock: 80, forward: true, slide: true)
        try XCTSkipIf(pictures() == 0, "no snapshot of an undrawn window")
        TabTapFade.run(dock: 80, forward: false, slide: true)
        XCTAssertEqual(pictures(), 1, "a second tap replaces the first picture")
        let picture = window.subviews.first { $0.accessibilityIdentifier == "pager.tapFade" }
        XCTAssertEqual(picture?.transform.tx, window.bounds.width, "a tab to the left: the old page leaves to the right")
        try await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertEqual(pictures(), 0)
    }

    @MainActor
    func testClassicDockStopsAtBarAndAccessory() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        XCTAssertEqual(TabTapFade.classicDock(window: window, miniTop: 700), 0, "no system bar")
        let tabs = UITabBarController()
        window.rootViewController = tabs
        tabs.tabBar.frame = CGRect(x: 0, y: 761, width: 390, height: 83)
        XCTAssertEqual(TabTapFade.classicDock(window: window, miniTop: nil), 83)
        XCTAssertEqual(TabTapFade.classicDock(window: window, miniTop: 700), 144)
    }
}
