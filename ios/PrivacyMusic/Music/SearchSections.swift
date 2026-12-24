import Foundation

/// A button of YouTube Music's "Moods & genres" page: a mood or a moment.
struct MoodLink: Codable, Hashable, Identifiable {
    var title: String
    var browseId: String
    var params: String?
    var id: String { browseId + (params ?? "") }

    /// YouTube leaves a name or two in English whatever language is asked for (IMG_1021).
    var shownTitle: String { title == "Gaming" ? T("Ігри") : title }

    /// The chips in two rows of about equal length, each in the order YouTube gave. A chip costs its letters and
    /// some room for its own padding.
    static func rows(_ links: [MoodLink]) -> [[MoodLink]] {
        var rows: [[MoodLink]] = [[], []]
        var lengths = [0, 0]
        for link in links {
            let row = lengths[1] < lengths[0] ? 1 : 0
            rows[row].append(link)
            lengths[row] += link.shownTitle.count + 4
        }
        return rows.filter { !$0.isEmpty }
    }
}

extension YTParser {
    /// The buttons of the first grid that has them: moods and moments. The genres further down are our own tiles.
    static func moods(_ json: JSONObj) -> [MoodLink] {
        let sections = json.o("contents", "singleColumnBrowseResultsRenderer")?.a("tabs").first?
            .o("tabRenderer", "content", "sectionListRenderer")?.a("contents") ?? []
        for section in sections {
            let links = section.o("gridRenderer")?.a("items").compactMap { item -> MoodLink? in
                guard let button = item["musicNavigationButtonRenderer"] as? JSONObj,
                      case .browse(let id, let params, _)? = endpoint(button["clickCommand"] as? JSONObj) else { return nil }
                let title = text(button["buttonText"] as? JSONObj)
                return title.isEmpty ? nil : MoodLink(title: title, browseId: id, params: params)
            } ?? []
            if !links.isEmpty { return links }
        }
        return []
    }
}

extension YTMusic {
    func moods() async throws -> [MoodLink] {
        YTParser.moods(try await post("browse", ["browseId": "FEmusic_moods_and_genres"]))
    }
}

/// The sections of the Search page beside the genre tiles (F22.2): new releases of the artists listened to most,
/// moods and the chart. Each is loaded when it comes near the screen, kept on disk and hidden when empty.
/// A warm or saving phone and Privacy mode show only what is already saved.
@MainActor
final class SearchSections: ObservableObject {
    static let shared = SearchSections()

    nonisolated static let releasesLife: TimeInterval = 24 * 3600
    nonisolated static let moodsLife: TimeInterval = 7 * 24 * 3600
    nonisolated static let chartLife: TimeInterval = 12 * 3600

    @Published private(set) var releases: [Item] = []
    @Published private(set) var moods: [MoodLink] = []
    @Published private(set) var chart: [Item] = []
    private var busy = Set<String>()

    private struct Saved<Value: Codable>: Codable {
        var key: String
        var date: Date
        var value: Value
    }

    private static var key: String { PhoneProfile.currentID + ":" + YTMusic.language + ":" + YTMusic.region }

    nonisolated static func fresh(_ date: Date, life: TimeInterval, now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince(date)
        return age >= 0 && age < life
    }

    /// A decoded file on its way back from the background: only values inside.
    private struct Read<Value>: @unchecked Sendable { let value: Value? }

    private nonisolated static func file(_ name: String) -> URL {
        Storage.imageCache.deletingLastPathComponent().appendingPathComponent("search-\(name).json")
    }

    /// Shows the saved value and asks the network only when it is old.
    private func load<Value: Codable>(_ name: String, life: TimeInterval, show: (Value) -> Void,
                                      fetch: () async -> Value?) async {
        let key = Self.key
        let file = Self.file(name)
        // Read and decoded off the main thread: it came as the page was sliding in.
        let saved = await Task.detached(priority: .userInitiated) {
            Read(value: (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Saved<Value>.self, from: $0) })
        }.value.value
        Diag.mark("search.load")
        guard key == Self.key else { return }
        if let saved, saved.key == key {
            show(saved.value)
            if Self.fresh(saved.date, life: life) { return }
        }
        guard !busy.contains(name), !PhonePolicy.offline, !PhonePolicy.deferExtras, !PhonePolicy.energySaving else { return }
        busy.insert(name)
        defer { busy.remove(name) }
        guard let value = await fetch(), key == Self.key else { return }
        show(value)
        let fresh = Read(value: Saved(key: key, date: Date(), value: value))
        Task.detached(priority: .utility) {
            if let entry = fresh.value, let data = try? JSONEncoder().encode(entry) {
                try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
        }
    }

    func loadMoods() async {
        await load("moods", life: Self.moodsLife, show: { moods = $0 }) {
            let links = (try? await YTMusic.shared.moods()) ?? []
            return links.isEmpty ? nil : links
        }
    }

    func loadChart() async {
        await load("chart", life: Self.chartLife, show: { chart = $0 }) {
            guard let page = try? await YTMusic.shared.browse("FEmusic_charts") else { return nil }
            let items = Self.chartItems(page.shelves)
            return items.isEmpty ? nil : items
        }
    }

    /// The first five songs when the chart page has songs, otherwise its first row of cards.
    nonisolated static func chartItems(_ shelves: [Shelf]) -> [Item] {
        for shelf in shelves {
            let songs = shelf.items.filter { $0.song != nil }
            if !songs.isEmpty { return Array(songs.prefix(5)) }
        }
        return Array(shelves.first { !$0.items.isEmpty }?.items.prefix(10) ?? [])
    }

    /// Channels of the artists played most.
    nonisolated static func topChannels(plays: [PlayRecord], songs: [String: Song], limit: Int = 10) -> [String] {
        var counts: [String: Int] = [:]
        for play in plays {
            if let channel = songs[play.song]?.artists.first?.id { counts[channel, default: 0] += 1 }
        }
        return counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(limit).map(\.key)
    }

    /// The first album or single of this year on an artist's page; in January the last year counts too.
    nonisolated static func newRelease(_ shelves: [Shelf], now: Date = Date()) -> Item? {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: now)
        guard let year = parts.year else { return nil }
        let years = parts.month == 1 ? [String(year), String(year - 1)] : [String(year)]
        return shelves.lazy.flatMap(\.items).first { item in
            guard case .album(let album) = item else { return false }
            return years.contains { album.subtitle.contains($0) }
        }
    }

    /// What the releases file keeps: the finds of each five artists, and whose turn is next.
    struct Releases: Codable {
        var batches: [[Item]] = []
        var turn = 0

        var items: [Item] {
            var seen = Set<String>()
            return batches.joined().filter { seen.insert($0.id).inserted }
        }
    }

    /// Five artists' pages at a time, the others the next time.
    nonisolated static func turns(_ channels: [String], size: Int = 5) -> [[String]] {
        stride(from: 0, to: channels.count, by: size).map { Array(channels[$0..<min($0 + size, channels.count)]) }
    }

    func loadReleases(channels: [String]) async {
        guard !channels.isEmpty else { releases = []; return }
        var last = Releases()
        await load("releases", life: Self.releasesLife, show: { (value: Releases) in
            last = value
            releases = value.items
        }) {
            let turns = Self.turns(channels)
            let turn = last.turn % turns.count
            var found: [Item] = []
            var answered = false
            for channel in turns[turn] {
                guard !Task.isCancelled, !PhonePolicy.offline, !PhonePolicy.deferExtras,
                      !PhonePolicy.energySaving else { return nil }
                guard let page = try? await YTMusic.shared.browse(channel) else { continue }
                answered = true
                if let release = Self.newRelease(page.shelves), !found.contains(where: { $0.id == release.id }) {
                    found.append(release)
                }
            }
            guard answered else { return nil }
            var batches = Array(last.batches.prefix(turns.count))
            while batches.count < turns.count { batches.append([]) }
            batches[turn] = found
            return Releases(batches: batches, turn: (turn + 1) % turns.count)
        }
    }
}
