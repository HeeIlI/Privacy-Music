import XCTest
@testable import PrivacyMusic

final class StorageTests: XCTestCase {
    private func write(_ count: Int, _ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: count).write(to: url)
    }

    private func folders(_ root: URL) -> StorageFolders {
        StorageFolders(downloads: root.appendingPathComponent("d"), trip: root.appendingPathComponent("t"),
                       audio: root.appendingPathComponent("a"), covers: root.appendingPathComponent("c"),
                       pinned: root.appendingPathComponent("p"),
                       temporary: [root.appendingPathComponent("x")])
    }

    func testFoldersCountOnceAndCleaningKeepsProtectedAndChosenByPerson() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let all = folders(root)
        try write(10, all.downloads.appendingPathComponent("song.m4a"))
        try write(20, all.trip.appendingPathComponent("trip.m4a"))
        try write(30, all.audio.appendingPathComponent("now.m4a"))
        try write(40, all.audio.appendingPathComponent("old.m4a"))
        try write(50, all.covers.appendingPathComponent("cover.img"))
        let sizes = StorageUsage.measure(all)
        XCTAssertEqual(sizes[.audio], 70)
        XCTAssertEqual(sizes[.covers], 50)
        XCTAssertEqual(sizes.values.reduce(0, +), 150)
        for category in StorageCategory.preselected { try StorageUsage.clean(category, keeping: ["now"], folders: all) }
        let after = StorageUsage.measure(all)
        XCTAssertEqual(after[.audio], 30)
        XCTAssertEqual(after[.covers], 0)
        XCTAssertEqual(after[.downloads], 10)
        XCTAssertEqual(after[.trip], 20)
    }

    func testLimitAndSchedule() {
        let name = "storage-test-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(CacheSettings.audioLimit(defaults), 300_000_000)
        defaults.set(0, forKey: CacheSettings.limitKey)
        XCTAssertGreaterThan(CacheSettings.audioLimit(defaults), 100_000_000_000)
        let day = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertFalse(CacheSettings.autoCleanDue(defaults, now: day))
        defaults.set(7, forKey: CacheSettings.autoKey)
        XCTAssertFalse(CacheSettings.autoCleanDue(defaults, now: day))
        XCTAssertFalse(CacheSettings.autoCleanDue(defaults, now: day.addingTimeInterval(6 * 86_400)))
        XCTAssertTrue(CacheSettings.autoCleanDue(defaults, now: day.addingTimeInterval(7 * 86_400)))
    }

    func testRingSlices() {
        XCTAssertTrue(StorageRing.slices([0, 0]).allSatisfy { $0.to <= $0.from })
        let slices = StorageRing.slices([1000, 1, 0])
        XCTAssertGreaterThanOrEqual(Double(slices[1].to - slices[1].from) * 360, 2.9)
        XCTAssertLessThanOrEqual(Double(slices[1].to), 1)
    }
}
