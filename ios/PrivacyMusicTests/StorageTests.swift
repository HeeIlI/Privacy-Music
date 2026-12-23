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

    func testAutomaticCleaningKeepsPinnedKeptAndFreshFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var all = folders(root)
        all.keepsPinned = true
        all.sparesNewerThan = Date().addingTimeInterval(-600)
        try write(10, all.pinned.appendingPathComponent("face.img"))
        try write(20, all.covers.appendingPathComponent("downloaded.img"))
        try write(30, all.covers.appendingPathComponent("other.img"))
        try write(40, root.appendingPathComponent("x/copy.pmbackup"))
        try write(50, root.appendingPathComponent("x/stale"))
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3600)],
                                              ofItemAtPath: root.appendingPathComponent("x/stale").path)
        for category in StorageCategory.preselected {
            try StorageUsage.clean(category, keeping: ["downloaded"], folders: all)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: all.pinned.appendingPathComponent("face.img").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: all.covers.appendingPathComponent("downloaded.img").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: all.covers.appendingPathComponent("other.img").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("x/copy.pmbackup").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("x/stale").path))
    }

    func testDataSavingAsksForASmallerCoverOnly() {
        let url = "https://lh3.googleusercontent.com/a=w544-h544-l90-rj"
        XCTAssertEqual(ImageCache.reduced(url), "https://lh3.googleusercontent.com/a=w300-h300-l90-rj")
        XCTAssertEqual(ImageCache.reduced("https://lh3.googleusercontent.com/a=w1200-h600-p-l90-rj"),
                       "https://lh3.googleusercontent.com/a=w300-h150-p-l90-rj")
        XCTAssertEqual(ImageCache.reduced("https://i.ytimg.com/vi/a/hq720.jpg"), "https://i.ytimg.com/vi/a/hq720.jpg")
        XCTAssertEqual(YTParser.resize(url, 544), url)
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
