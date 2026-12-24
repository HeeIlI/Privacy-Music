import SwiftUI
import XCTest
@testable import PrivacyMusic

final class AppPhaseWorkTests: XCTestCase {
    func testControlCentreSavesAndRefreshesNothing() {
        var work = AppPhaseWork()
        _ = work.jobs(for: .active)
        XCTAssertEqual(work.jobs(for: .inactive), [])
        XCTAssertEqual(work.jobs(for: .active), [])
    }

    func testTheBackgroundSavesAndTheReturnRefreshes() {
        var work = AppPhaseWork()
        XCTAssertEqual(work.jobs(for: .inactive), [])
        XCTAssertEqual(work.jobs(for: .active), [.refresh], "a launch")
        XCTAssertEqual(work.jobs(for: .inactive), [])
        XCTAssertEqual(work.jobs(for: .background), [.save])
        XCTAssertEqual(work.jobs(for: .inactive), [])
        XCTAssertEqual(work.jobs(for: .active), [.refresh])
    }
}
