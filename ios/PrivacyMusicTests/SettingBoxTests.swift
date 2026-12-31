import Combine
import XCTest
@testable import PrivacyMusic

/// A view with a setting is told of that setting only: any write of any default used to rebuild every screen.
final class SettingBoxTests: XCTestCase {
    private let key = "phone.test.settingBox"
    private let other = "phone.test.settingBoxOther"

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: key)
        UserDefaults.standard.removeObject(forKey: other)
        super.tearDown()
    }

    func testOnlyItsOwnNewValueIsTold() {
        let box = SettingBox.of(key)
        XCTAssertTrue(box === SettingBox.of(key))
        var told = 0
        let watch = box.objectWillChange.sink { told += 1 }
        defer { watch.cancel() }
        UserDefaults.standard.set(1, forKey: other)
        XCTAssertEqual(told, 0)
        UserDefaults.standard.set(true, forKey: key)
        XCTAssertEqual(told, 1)
        UserDefaults.standard.set(true, forKey: key)
        XCTAssertEqual(told, 1, "the same value again is not news")
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertEqual(told, 2)
        XCTAssertNil(box.object)
    }

    func testAWriteElsewhereIsToldOnTheMainThread() {
        let box = SettingBox.of(key)
        let told = expectation(description: "told")
        let watch = box.objectWillChange.sink {
            XCTAssertTrue(Thread.isMainThread)
            told.fulfill()
        }
        defer { watch.cancel() }
        let key = key
        DispatchQueue.global().async { UserDefaults.standard.set("x", forKey: key) }
        wait(for: [told], timeout: 5)
        XCTAssertEqual(box.object.flatMap(String.init(setting:)), "x")
    }

    func testValuesAndLaunchArguments() {
        let setting = AppStorage(wrappedValue: 0.5, key)
        XCTAssertEqual(setting.wrappedValue, 0.5)
        setting.projectedValue.wrappedValue = 0.25
        XCTAssertEqual(setting.wrappedValue, 0.25)
        XCTAssertEqual(UserDefaults.standard.double(forKey: key), 0.25)
        XCTAssertEqual(Bool(setting: "NO" as NSString), false)
        XCTAssertEqual(Bool(setting: "YES" as NSString), true)
        XCTAssertEqual(Int(setting: "3" as NSString), 3)
        XCTAssertEqual(Double(setting: "1.5" as NSString), 1.5)
        XCTAssertEqual(PlaylistOrder(setting: PlaylistOrder.name.rawValue as NSString), .name)
        XCTAssertNil(PlaylistOrder(setting: "?" as NSString))
    }
}
