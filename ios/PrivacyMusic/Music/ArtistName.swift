import Foundation

/// How two artist names are compared: YouTube writes the same name with different case, accents, width, invisible
/// characters and a « - Topic» suffix.
enum ArtistName {
    static func key(_ name: String) -> String {
        var text = name.precomposedStringWithCompatibilityMapping
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        text = String(String.UnicodeScalarView(text.unicodeScalars.filter { !invisible.contains($0.value) }))
        text = text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        if text.hasSuffix(" - topic") { text = String(text.dropLast(8)).trimmingCharacters(in: .whitespaces) }
        return text
    }

    private static let invisible: Set<UInt32> = [0x200B, 0x200C, 0x200D, 0x2060, 0xFEFF]
}

/// Channel → the name an artist's songs carry. With the app in Ukrainian YouTube localises only the channel's own
/// name («Біллі Ейліш» over songs by «Billie Eilish»), so one spelling is shown everywhere. Local only: not in the
/// backup or in the computer sync. The oldest entries go first.
final class ArtistNameStore: @unchecked Sendable {
    private struct Entry: Codable { var channel: String; var name: String }

    private let file: URL
    private let limit: Int
    private let lock = NSLock()
    private let writer = DispatchQueue(label: "artist.names", qos: .utility)
    private var entries: [Entry]
    private var index: [String: String]

    init(file: URL, limit: Int = 2000) {
        self.file = file
        self.limit = limit
        let loaded = ((try? Storage.read([Entry].self, from: file)) ?? nil) ?? []
        entries = loaded
        index = Dictionary(loaded.map { ($0.channel, $0.name) }, uniquingKeysWith: { _, new in new })
    }

    func name(_ channel: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return index[channel]
    }

    /// Takes the most frequent spelling of each credited channel in one answer.
    func observe(_ songs: [Song]) {
        var seen: [String: [String: Int]] = [:]
        for ref in songs.flatMap(\.artists) {
            guard let channel = ref.id, !channel.isEmpty, !ref.name.isEmpty else { continue }
            seen[channel, default: [:]][ref.name, default: 0] += 1
        }
        lock.lock()
        defer { lock.unlock() }
        var changed = false
        for (channel, names) in seen {
            guard let best = names.max(by: { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value })?.key,
                  index[channel] != best else { continue }
            entries.removeAll { $0.channel == channel }
            entries.append(Entry(channel: channel, name: best))
            index[channel] = best
            changed = true
        }
        while entries.count > limit { index[entries.removeFirst().channel] = nil }
        guard changed else { return }
        let snapshot = entries, destination = file
        writer.async {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Storage.write(data, to: destination)
        }
    }

    func display(channel: String?, fallback: String) -> String {
        guard let channel else { return fallback }
        return name(channel) ?? SeedArtists.name(of: channel) ?? fallback
    }

    /// Applies the shown names to a page that has just been parsed (after learning from its own songs).
    func apply(_ page: Page, channel: String) -> Page {
        observe(page.shelves.flatMap(\.items).compactMap(\.song))
        var result = page
        if result.header?.kind == .artist, let title = result.header?.title {
            result.header?.title = display(channel: channel, fallback: title)
        }
        result.shelves = apply(result.shelves)
        return result
    }

    func apply(_ shelves: [Shelf]) -> [Shelf] {
        observe(shelves.flatMap(\.items).compactMap(\.song))
        return shelves.map { shelf in
            var shelf = shelf
            shelf.items = shelf.items.map { item in
                guard case .artist(var artist) = item else { return item }
                artist.name = display(channel: artist.browseId, fallback: artist.name)
                return .artist(artist)
            }
            return shelf
        }
    }
}

enum ArtistNames {
    static let shared = ArtistNameStore(file: Storage.root.appendingPathComponent("artist-names.json"))
}

/// The channels of the built-in starter artists, fetched once by the live CI check (never from the person's data).
enum SeedArtists {
    private struct Entry: Codable { var name: String; var id: String }

    private static let entries: [Entry] = {
        guard let url = Bundle.main.url(forResource: "SeedArtists", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }()
    private static let byName = Dictionary(entries.map { (ArtistName.key($0.name), $0.id) }, uniquingKeysWith: { first, _ in first })
    private static let byChannel = Dictionary(entries.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })

    static func channel(of name: String) -> String? { byName[ArtistName.key(name)] }
    static func name(of channel: String) -> String? { byChannel[channel] }
}

extension TasteArtist {
    /// The one spelling shown for a channel, whatever language its page answered in (F9).
    var shownName: String { ArtistNames.shared.display(channel: browseID, fallback: name) }
}
