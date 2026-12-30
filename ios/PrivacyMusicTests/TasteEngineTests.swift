import XCTest
@testable import PrivacyMusic

final class TasteEngineTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func song(_ id: String, _ artist: String) -> Song {
        Song(id: id, title: id, artists: [NameRef(name: artist)])
    }

    private let seedNames = ["One", "Two", "Three", "Four", "Five"]

    private func signals(seeds: [String]? = nil, plays: [PlayRecord] = [], songs: [Song] = [], liked: [Song] = [],
                         likedAt: [String: Int64] = [:]) -> TasteSignals {
        TasteSignals(seeds: (seeds ?? seedNames).map { TasteArtist(name: $0) }, plays: plays,
                     songs: Dictionary(songs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }),
                     liked: liked, likedAt: likedAt, hidden: [])
    }

    private func play(_ id: String, ms: Int64 = 60_000, daysAgo: Double = 1) -> PlayRecord {
        PlayRecord(song: id, at: Int64((now.timeIntervalSince1970 - daysAgo * 86_400) * 1000), ms: ms)
    }

    private func pool(artists: [String], prefix: String) -> [Song] {
        artists.flatMap { name in (0..<6).map { song("\(prefix)-\(name)-\($0)", name) } }
    }

    private func picks(_ pool: PickPool, _ s: TasteSignals, round: Int = 0, limit: Int = 20, day: Int = 100,
                       memory: PicksMemory = PicksMemory(), playable: Set<String>? = nil) -> [Song] {
        TasteEngine.quickPicks(pool, signals: s, now: now, day: day, round: round, limit: limit,
                               memory: memory, playable: playable)
    }

    /// A month of listening: 150 plays of 60 songs by 12 artists, mixes with unheard songs of six of them and
    /// of six others.
    private func history() -> (pool: PickPool, signals: TasteSignals, heard: Set<String>) {
        let songs = (0..<60).map { song("heard-\($0)", "Mine \($0 % 12)") }
        let plays = (0..<150).map { play(songs[$0 % 60].id, daysAgo: 1.5 + Double($0 % 28)) }
        func shelf(_ prefix: String, _ names: [String], _ count: Int) -> [Song] {
            names.flatMap { name in (0..<count).map { song("\($0)\(prefix)\(name)", name) } }
        }
        let pool = PickPool(near: shelf("near", (0..<6).map { "Mine \($0)" }, 30),
                            discoveries: shelf("new", (0..<6).map { "Other \($0)" }, 20))
        return (pool, signals(seeds: [], plays: plays, songs: songs), Set(songs.map(\.id)))
    }

    private func noted(_ memory: PicksMemory, _ songs: [Song]) -> PicksMemory {
        var next = memory
        next.note(songs.map(\.id), artists: songs.compactMap { TasteEngine.key(of: $0) },
                  at: Int64(now.timeIntervalSince1970 * 1000))
        return next
    }

    func testTwoRefreshesInARowGiveDifferentSets() {
        let h = history()
        let a = picks(h.pool, h.signals, round: 0, limit: 16)
        let first = noted(PicksMemory(), a)
        let b = picks(h.pool, h.signals, round: 1, limit: 16, memory: first)
        let c = picks(h.pool, h.signals, round: 2, limit: 16, memory: noted(first, b))
        let sets = [a, b, c].map { Set($0.map(\.id)) }
        XCTAssertLessThanOrEqual(sets[0].intersection(sets[1]).count, 6)
        XCTAssertLessThanOrEqual(sets[1].intersection(sets[2]).count, 6)
        XCTAssertLessThanOrEqual(sets[0].intersection(sets[2]).count, 6)
    }

    func testSameInputsGiveTheSameSet() {
        let h = history()
        XCTAssertEqual(picks(h.pool, h.signals).map(\.id), picks(h.pool, h.signals).map(\.id))
    }

    func testJustHeardIsLeftOut() {
        let songs = [song("two", "Alpha"), song("twenty", "Beta"), song("older", "Gamma"), song("rested", "Delta")]
        let s = signals(seeds: [], plays: [play("two", daysAgo: 2.0 / 24), play("twenty", daysAgo: 20.0 / 24),
                                           play("older", daysAgo: 2), play("rested", daysAgo: 10)], songs: songs)
        let fresh = (0..<12).flatMap { n in (0..<2).map { song("\($0)fresh\(n)", "Fresh \(n)") } }
        let ids = picks(PickPool(discoveries: fresh), s).map(\.id)
        XCTAssertFalse(ids.contains("two") || ids.contains("twenty"))
        XCTAssertLessThan(ids.firstIndex(of: "rested") ?? .max, ids.firstIndex(of: "older") ?? .max,
                          "what was heard two days ago comes after what has rested")
    }

    func testFamiliarAndNewAreMixed() {
        let h = history()
        let ids = picks(h.pool, h.signals, limit: 16).map(\.id)
        XCTAssertGreaterThanOrEqual(ids.filter { h.heard.contains($0) }.count, 4)
        XCTAssertGreaterThanOrEqual(ids.filter { !h.heard.contains($0) }.count, 4)
    }

    func testArtistsVary() {
        let h = history()
        let names = picks(h.pool, h.signals, limit: 16).map { $0.artists.first?.name ?? "" }
        XCTAssertEqual(Set(names.prefix(8)).count, 8)
        XCTAssertLessThanOrEqual(Dictionary(grouping: names, by: { $0 }).values.map(\.count).max() ?? 0, 2)
    }

    func testNotInterestedWeakensTheArtist() {
        let near = ["X", "Y"].flatMap { name in (0..<6).map { song("\($0)-\(name)", name) } }
        let others = (0..<12).flatMap { n in (0..<2).map { song("\($0)other\(n)", "Other \(n)") } }
        let hidden = [song("h1", "X"), song("h2", "X")]
        var s = signals(seeds: ["X", "Y"], songs: hidden)
        s.hidden = ["h1", "h2"]
        let ids = picks(PickPool(near: near + hidden, discoveries: others), s).prefix(8).map(\.id)
        XCTAssertGreaterThanOrEqual(ids.filter { $0.hasSuffix("-Y") }.count, ids.filter { $0.hasSuffix("-X") }.count)
        XCTAssertFalse(ids.contains("h1") || ids.contains("h2"))
    }

    func testOfflineOnlyDownloaded() {
        let h = history()
        let downloaded: Set<String> = ["heard-1", "heard-2", "heard-3", "0nearMine 0", "0newOther 0"]
        let ids = picks(h.pool, h.signals, playable: downloaded).map(\.id)
        XCTAssertFalse(ids.isEmpty)
        XCTAssertTrue(Set(ids).isSubset(of: downloaded))
    }

    func testAnotherSlotLaterInTheDayDiffers() {
        let h = history()
        let a = picks(h.pool, h.signals, limit: 16)
        let b = picks(h.pool, h.signals, limit: 16, day: 101, memory: noted(PicksMemory(), a))
        XCTAssertLessThanOrEqual(Set(a.map(\.id)).intersection(b.map(\.id)).count, 8)
    }

    func testWithoutPlaysTheChosenArtistsLead() {
        let s = signals()
        let top = TasteEngine.sources(weights: TasteEngine.weights(s, now: now), seeds: s.seeds, related: [], round: 0)
        XCTAssertEqual(top.map(\.name), ["One", "Two", "Three", "Four", "Five"])
    }

    func testListeningBringsANewArtistIntoTheTopFive() {
        let songs = (0..<20).map { song("n\($0)", "Newcomer") }
        let s = signals(plays: songs.map { play($0.id) }, songs: songs)
        let top = TasteEngine.sources(weights: TasteEngine.weights(s, now: now), seeds: s.seeds, related: [], round: 0,
                                      known: ["newcomer": TasteArtist(name: "Newcomer")])
        XCTAssertEqual(top.first?.name, "Newcomer")
        XCTAssertEqual(top.count, 5)
    }

    func testSkipsLikesAndSeedsFade() {
        let s = signals(plays: [play("x", ms: 5_000, daysAgo: 0), play("y", ms: 0, daysAgo: 0)],
                        songs: [song("x", "Skipped"), song("y", "Playing")], liked: [song("z", "Liked")],
                        likedAt: ["z": Int64(now.timeIntervalSince1970 * 1000)])
        let weights = TasteEngine.weights(s, now: now)
        XCTAssertEqual(weights["skipped"], 0, "a skip never goes below zero")
        XCTAssertNil(weights["playing"])
        XCTAssertEqual(weights["liked"] ?? 0, 1.5, accuracy: 0.001)
        XCTAssertEqual(weights["one"] ?? 0, 3, accuracy: 0.001)
        XCTAssertEqual(TasteEngine.seedShare(heard: 20), 1.5, accuracy: 0.001)
        XCTAssertEqual(TasteEngine.seedShare(heard: 40), 0)
    }

    func testTwoSkipsInARowLeaveAnArtistAlone() {
        let songs = [song("a", "Beta"), song("b", "Beta")]
        let s = signals(plays: [play("a", ms: 5_000), play("b", ms: 5_000)], songs: songs, liked: [song("l", "Beta")])
        XCTAssertEqual(TasteEngine.weights(s, now: now)["beta"], 0)
    }

    func testRepeatsOfOneSongCountTwiceADay() {
        let s = signals(seeds: [], plays: Array(repeating: play("r"), count: 10), songs: [song("r", "Repeat")])
        XCTAssertEqual(TasteEngine.listens(s).count, 2)
    }

    func testDiscoverySlotIsUnheardAndRotates() {
        let related = [TasteArtist(name: "One"), TasteArtist(name: "Fresh A"), TasteArtist(name: "Fresh B")]
        let s = signals()
        let weights = TasteEngine.weights(s, now: now)
        let first = TasteEngine.sources(weights: weights, seeds: s.seeds, related: related, round: 0)
        let second = TasteEngine.sources(weights: weights, seeds: s.seeds, related: related, round: 1)
        XCTAssertEqual(first.count, 6)
        XCTAssertEqual(first.last?.name, "Fresh A")
        XCTAssertEqual(second.last?.name, "Fresh B")
    }

    func testAtTheStartTheChosenArtistsFillMostOfTheList() {
        let seeds = (0..<14).map { "Seed \($0)" }
        let s = signals(seeds: seeds)
        let result = picks(PickPool(near: pool(artists: seeds, prefix: "s"),
                                    discoveries: pool(artists: ["New A", "New B", "New C", "New D"], prefix: "d")), s)
        XCTAssertEqual(result.count, 20)
        XCTAssertGreaterThanOrEqual(result.filter { $0.id.hasPrefix("s-") }.count, 12)
        XCTAssertGreaterThanOrEqual(result.filter { $0.id.hasPrefix("d-") }.count, 3)
    }

    func testAWeekOfListeningReplacesTheStarterArtists() {
        let seeds = (0..<14).map { "Seed \($0)" }
        let heard = ["Mine A", "Mine B", "Mine C", "Mine D"]
        let songs = (0..<50).map { song("h\($0)", heard[$0 % 4]) }
        let s = signals(seeds: seeds, plays: songs.enumerated().map { play($0.element.id, daysAgo: 1 + Double($0.offset % 6)) },
                        songs: songs)
        let result = picks(PickPool(near: pool(artists: heard + seeds, prefix: "m")), s)
        XCTAssertLessThanOrEqual(result.filter { $0.artists.first?.name.hasPrefix("Seed") == true }.count, 2)
        let weights = TasteEngine.weights(s, now: now)
        XCTAssertEqual(Set(TasteEngine.sources(weights: weights, seeds: s.seeds, related: [], round: 0).prefix(4).map(\.id)),
                       Set(heard.map { ArtistName.key($0) }))
    }

    func testANewerTasteOutweighsAnOldHeavyOne() {
        let old = (0..<200).map { song("o\($0)", "Old") }
        let fresh = (0..<25).map { song("f\($0)", "Fresh") }
        let oldPlays = old.enumerated().map { play($0.element.id, daysAgo: 60 + Double($0.offset % 30)) }
        let freshPlays = fresh.enumerated().map { play($0.element.id, daysAgo: 1 + Double($0.offset % 5)) }
        let weights = TasteEngine.weights(signals(seeds: [], plays: oldPlays + freshPlays, songs: old + fresh), now: now)
        XCTAssertGreaterThan(weights["fresh"] ?? 0, weights["old"] ?? 0)
    }

    func testHiddenRecentLocalAndVideoAreLeftOutAndArtistsDoNotRepeat() {
        var songs = (0..<5).map { song("a\($0)", "Alpha") }
        songs += [song("b", "Beta"), song("h", "Gamma"), song("j", "Delta")]
        songs += [Song(id: "local:1", title: "Local"), Song(id: "v", title: "Video", isVideo: true)]
        var s = signals(seeds: ["Alpha", "Beta", "Gamma", "Delta"], plays: [play("j", daysAgo: 0.1)],
                        songs: [song("j", "Delta")])
        s.hidden = ["h"]
        let candidates = PickPool(extra: songs)
        let ids = picks(candidates, s).map(\.id)
        XCTAssertEqual(ids.filter { $0.hasPrefix("a") }.count, 2)
        XCTAssertTrue(ids.contains("b"))
        XCTAssertFalse(ids.contains("h") || ids.contains("j") || ids.contains("local:1") || ids.contains("v"))
        XCTAssertEqual(ids, picks(candidates, s).map(\.id))
    }

    func testListsKeepOneArtistFromBeingNextToItself() {
        let result = picks(PickPool(near: pool(artists: seedNames, prefix: "n")), signals())
        let names = result.map { $0.artists.first?.name ?? "" }
        XCTAssertEqual(Set(names.prefix(5)).count, 5)
        XCTAssertFalse(zip(names, names.dropFirst()).contains { $0 == $1 })
    }

    func testTheTasteLogRanksLikeTheStatisticsAndIsBounded() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("taste.json")
        let log = TasteLog(file: file)
        let at = Int64(now.timeIntervalSince1970 * 1000)
        log.record(song("x", "Logged"), at: at - 91 * 86_400_000, ms: 60_000)
        log.record(song("y", "Logged"), at: at, ms: 1_000)
        log.record(song("y", "Logged"), at: at, ms: 60_000)
        log.flush()
        XCTAssertEqual(TasteLog(file: file).all.map(\.ms), [60_000])
        let history = log.history
        let s = signals(seeds: [], plays: history.plays, songs: Array(history.songs.values))
        XCTAssertGreaterThan(TasteEngine.weights(s, now: now.addingTimeInterval(60))["logged"] ?? 0, 0.9)
        log.remove("y")
        XCTAssertTrue(log.all.isEmpty)
        log.record(song("z", "Logged"), at: at, ms: 60_000)
        log.clear()
        XCTAssertTrue(TasteLog(file: file).all.isEmpty)
    }

    func testTheMainProfileTakesOverTheOldJournalAndAnotherDoesNot() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let other = root.appendingPathComponent("B")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let old = root.appendingPathComponent("taste-log.json")
        let before = TasteLog(file: old)
        before.record(song("a", "A"), at: 1000, ms: 3000)
        before.flush()
        XCTAssertEqual(TasteLog.local(to: root, main: root).all.first?.song.id, "a")
        XCTAssertTrue(TasteLog.local(to: other, main: root).all.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.path))
    }

    func testClearedHistoryDoesNotComeBackFromTheOldJournal() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let other = root.appendingPathComponent("B")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let old = root.appendingPathComponent("taste-log.json")
        let before = TasteLog(file: old)
        before.record(song("a", "A"), at: 1000, ms: 3000)
        before.flush()
        let b = TasteLog.local(to: other, main: root)
        b.record(song("b", "B"), at: 1000, ms: 3000)
        b.flush()

        TasteLog.local(to: root, main: root).clear()

        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertTrue(TasteLog.local(to: root, main: root).all.isEmpty)
        XCTAssertEqual(TasteLog.local(to: other, main: root).all.first?.song.id, "b")
    }

    func testProfileFallbacksAndLegacyFileAreSeparate() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let old = root.appendingPathComponent("taste-log.json")
        try Data([1, 2]).write(to: old)
        let a = TasteLog.local(to: root)
        let b = TasteLog.local(to: root.appendingPathComponent("B"))
        a.record(song("a", "A"), at: 1000, ms: 3000)
        a.flush()
        XCTAssertTrue(b.all.isEmpty)
        b.clear()
        XCTAssertEqual(TasteLog.local(to: root).all.first?.song.id, "a")
        XCTAssertEqual(try Data(contentsOf: old), Data([1, 2]))
    }
}
