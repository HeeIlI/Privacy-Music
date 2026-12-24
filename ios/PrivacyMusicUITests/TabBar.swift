import XCTest

extension XCUIApplication {
    /// A tab of the bar by its place. The bar is the system's on iOS 26, in both navigations, so it carries no
    /// identifiers of ours.
    func tab(_ index: Int) -> XCUIElement { tabBars.buttons.element(boundBy: index) }
}
