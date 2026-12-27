import Foundation
import Combine

/// A seed can be picked offline, before the catalogue supplies its portrait and channel.
struct TasteArtist: Codable, Identifiable, Hashable {
    var name: String
    var browseID: String?
    var thumbnail: String?
    var id: String { ArtistName.key(name) }
    /// What weights and merges are keyed by: the channel when it is known, otherwise the name.
    var identity: String { browseID ?? id }

    /// Two artists with channels are the same only on the same channel; otherwise the names decide.
    func matches(_ other: Self) -> Bool {
        if let browseID, let otherChannel = other.browseID { return browseID == otherChannel }
        return id == other.id
    }

    /// The built-in starter artists carry their channel, so they need no search and merge with the same artist
    /// under a localised name.
    var withSeedChannel: Self {
        if let browseID { return SeedArtists.name(of: browseID).map { Self(name: $0, browseID: browseID, thumbnail: thumbnail) } ?? self }
        guard let channel = SeedArtists.channel(of: name) else { return self }
        return Self(name: name, browseID: channel, thumbnail: thumbnail)
    }

    /// One entry per artist: the first one in order, taking the channel and the photo a later twin knows.
    static func unique(_ artists: [Self]) -> [Self] {
        var result: [Self] = []
        for artist in artists where !artist.id.isEmpty {
            if let i = result.firstIndex(where: { $0.matches(artist) }) {
                result[i].browseID = result[i].browseID ?? artist.browseID
                result[i].thumbnail = result[i].thumbnail ?? artist.thumbnail
            } else {
                result.append(artist)
            }
        }
        return result
    }

    private static let families = [
        ["Linkin Park", "Evanescence", "Bring Me The Horizon", "Paramore", "System Of A Down", "Korn"],
        ["Billie Eilish", "Lana Del Rey", "Olivia Rodrigo", "Sabrina Carpenter", "Taylor Swift", "Lorde"],
        ["Океан Ельзи", "The Hardkiss", "Бумбокс", "Один в каное", "Без Обмежень", "Скрябін"],
        ["The Weeknd", "SZA", "Frank Ocean", "Bruno Mars", "Rihanna", "Ariana Grande"],
        ["Arctic Monkeys", "The Neighbourhood", "The 1975", "Tame Impala", "Gorillaz", "Radiohead"],
        ["Kendrick Lamar", "Tyler, The Creator", "J. Cole", "Travis Scott", "Eminem", "Drake"],
        ["KOLA", "Klavdia Petrivna", "Jerry Heil", "DOROFEEVA", "alyona alyona", "YAKTAK"],
        ["Daft Punk", "The Chemical Brothers", "Justice", "Disclosure", "Fred again..", "Skrillex"],
        ["BLACKPINK", "BTS", "Stray Kids", "aespa", "TWICE", "NewJeans"],
        ["Queen", "David Bowie", "Pink Floyd", "AC/DC", "Led Zeppelin", "Metallica"],
        ["Bad Bunny", "KAROL G", "J Balvin", "Shakira", "ROSALÍA", "Rauw Alejandro"],
        ["Adele", "Coldplay", "Ed Sheeran", "Harry Styles", "Sam Smith", "Dua Lipa"]
    ]
    static let seeds = families.map { TasteArtist(name: $0[0]).withSeedChannel }
    static var builtInNames: [String] { families.flatMap { $0 } }

    static func neighbours(of artist: Self) -> [Self] {
        guard let group = families.first(where: { $0.contains(where: { ArtistName.key($0) == artist.id }) }) else { return [] }
        return group.map { Self(name: $0).withSeedChannel }.filter { !$0.matches(artist) }
    }

    static func catalogue(_ shelves: [Shelf], includeCredits: Bool = false) -> [Self] {
        let items = shelves.flatMap(\.items)
        var artists = items.compactMap { item -> Self? in
            guard case .artist(let a) = item else { return nil }
            return Self(name: a.name, browseID: a.browseId, thumbnail: a.thumbnail)
        }
        if includeCredits {
            for song in items.compactMap(\.song) {
                for ref in song.artists where ref.id != nil {
                    artists.append(Self(name: ref.name, browseID: ref.id))
                }
            }
        }
        return unique(artists)
    }

    /// Preserve the selected label. A credit from another artist on a duet cannot redirect a tap. A page of the
    /// expected channel is accepted whatever language its title is in.
    func accepts(_ header: PageHeader?) -> Bool {
        guard let header, header.kind == .artist else { return false }
        if let browseID, header.browseId == browseID { return true }
        return ArtistName.key(header.title) == id
    }

    /// A search credit often contains only the channel. Use that channel's own
    /// header for the photo, never the cover of the track where it was credited.
    func portrait(from header: PageHeader?) -> Self? {
        guard accepts(header), let thumbnail = header?.thumbnail, !thumbnail.isEmpty else { return nil }
        return Self(name: name, browseID: browseID, thumbnail: thumbnail)
    }

    func enriched(with result: Self) -> Self {
        guard matches(result) else { return self }
        return Self(name: name, browseID: browseID ?? result.browseID, thumbnail: result.thumbnail ?? thumbnail)
    }

    enum Resolution {
        case found(TasteArtist)
        case notFound
        case failed(Error)
    }

    /// A search for a name: `filtered` asks for artists only.
    typealias Search = @Sendable (_ query: String, _ filtered: Bool) async throws -> [Shelf]

    /// ytmusicapi's `get_search_params` for the "artists" filter (parsers/search.py).
    static let artistsParams = "EgWKAQIgAWoMEA4QChADEAQQCRAF"

    private static let youTube: Search = { query, filtered in
        // English names match what the person typed or the built-in list, whatever the app's language is.
        try await YTMusic.shared.search(query, params: filtered ? TasteArtist.artistsParams : nil, language: "en")
    }

    /// Finds the channel of a name. A failed request is never reported as "not found".
    func resolve(search: Search? = nil, missing: MissingArtists = .shared) async -> Resolution {
        if browseID != nil { return .found(self) }
        let known = withSeedChannel
        if known.browseID != nil { return .found(known) }
        if PhonePolicy.offline { return .failed(URLError(.notConnectedToInternet)) }
        if Task.isCancelled { return .failed(CancellationError()) }
        if await missing.contains(id) { return .notFound }
        let search = search ?? Self.youTube
        do {
            var match = Self.catalogue(try await search(name, false), includeCredits: true).first { matches($0) }
            if match == nil { match = Self.catalogue(try await search(name, true)).first { matches($0) } }
            guard let match, match.browseID != nil else {
                await missing.insert(id)
                return .notFound
            }
            return .found(enriched(with: match))
        } catch {
            return .failed(error)
        }
    }

    enum ArtistError: LocalizedError {
        case notFound(String)
        case failed(Error)

        var errorDescription: String? {
            switch self {
            case .notFound(let name): return T("Нічого не вдалося знайти") + " · " + name
            case .failed(let error): return error.userMessage
            }
        }
    }

    func confirmedPage() async throws -> (Self, Page) {
        var failure: Error?
        let first: Self
        switch await resolve() {
        case .found(let artist): first = artist
        case .notFound: throw ArtistError.notFound(name)
        case .failed(let error): throw ArtistError.failed(error)
        }
        if let channel = first.browseID {
            try Task.checkCancellation()
            do {
                let page = try await YTMusic.shared.browse(channel)
                if first.accepts(page.header) { return (first, page) }
            } catch { failure = error }
        }
        // A stored channel can be stale. Re-resolve by name before displaying another page.
        if browseID != nil {
            try Task.checkCancellation()
            if case .found(let fresh) = await Self(name: name).resolve(), let channel = fresh.browseID, channel != browseID {
                try Task.checkCancellation()
                let page = try await YTMusic.shared.browse(channel)
                if fresh.accepts(page.header) { return (fresh, page) }
            }
        }
        if let failure { throw ArtistError.failed(failure) }
        throw ArtistError.notFound(name)
    }

    /// The same artist with its channel when one can be found; unchanged otherwise.
    func resolved() async -> Self {
        if case .found(let artist) = await resolve() { return artist }
        return self
    }
}

/// Names that were searched for and not found: not asked again for half an hour.
actor MissingArtists {
    static let shared = MissingArtists()
    private var until: [String: Date] = [:]

    func contains(_ key: String) -> Bool { (until[key] ?? .distantPast) > Date() }
    func insert(_ key: String) { until[key] = Date().addingTimeInterval(30 * 60) }
}

/// Only visible seed cells lacking art need catalogue metadata. Queue these
/// separately from image downloads so typing or manual playback never waits.
actor PortraitLookup {
    static let shared = PortraitLookup()
    private var recent: [String: TasteArtist] = [:]
    private var active = 0
    private var waiting: [(id: UUID, continuation: CheckedContinuation<Bool, Never>)] = []
    // A warm phone still finds photos, one at a time (F38).
    private var capacity: Int { PhonePolicy.energySaving || PhonePolicy.deferExtras ? 1 : 2 }

    private func release() {
        active -= 1
        if active < capacity, !waiting.isEmpty {
            active += 1
            waiting.removeFirst().continuation.resume(returning: true)
        }
    }

    private func cancel(_ id: UUID) {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: index).continuation.resume(returning: false)
    }

    private func acquire() async -> Bool {
        if active < capacity { active += 1; return true }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { waiting.append((id, $0)) }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    func lookup(_ seed: TasteArtist) async -> TasteArtist? {
        guard seed.thumbnail == nil, !Task.isCancelled else { return nil }
        if let hit = recent[seed.id], seed.matches(hit) { return hit }
        guard !PhonePolicy.offline, await acquire() else { return nil }
        defer { release() }
        guard !Task.isCancelled, !PhonePolicy.offline else { return nil }
        if let hit = recent[seed.id], seed.matches(hit) { return hit }
        var artist = seed.enriched(with: await seed.resolved())
        guard !Task.isCancelled, let channel = artist.browseID else { return nil }
        if artist.thumbnail == nil {
            guard !PhonePolicy.offline,
                  let page = try? await YTMusic.shared.browse(channel),
                  let verified = artist.portrait(from: page.header) else { return nil }
            artist = verified
        }
        guard !Task.isCancelled else { return nil }
        if recent.count >= 80, let first = recent.keys.first { recent[first] = nil }
        recent[seed.id] = artist
        let found = artist
        await PhoneTaste.shared.remember(found)
        return artist
    }
}

@MainActor
final class PhoneTaste: ObservableObject {
    static let shared = PhoneTaste()
    private struct Preferences: Codable {
        var artists: [TasteArtist] = []
        var pins: [Song] = []
        var hidden: [Song] = []
        /// Cards marked "not interested". Optional, so earlier saved choices still decode.
        var cards: [HiddenCard]?
    }
    struct HiddenCard: Codable, Identifiable, Hashable { let id: String; let title: String }
    private var hiddenMembership: Set<String>?
    var hiddenSongIDs: Set<String> {
        if let hiddenMembership { return hiddenMembership }
        let ids = Set(hidden.lazy.map(\.id))
        hiddenMembership = ids
        return ids
    }
    @Published private var preferences = Preferences() { didSet { hiddenMembership = nil } }
    @Published private(set) var profileID = ""
    private let defaults: UserDefaults
    private let currentProfile: () -> String
    private var key: String { "phone.taste." + profileID }
    private var seededKey: String { "phone.tasteSeededAt." + profileID }
    /// When this profile's artists were first chosen: their weight fades from this day.
    var seededAt: Date { defaults.object(forKey: seededKey) as? Date ?? Date() }
    var artists: [TasteArtist] { preferences.artists }
    var pins: [Song] { preferences.pins }
    var hidden: [Song] { preferences.hidden }
    var hiddenCards: [HiddenCard] { preferences.cards ?? [] }

    func hideItem(_ id: String, title: String) {
        var cards = hiddenCards.filter { $0.id != id }
        cards.insert(HiddenCard(id: id, title: title), at: 0)
        preferences.cards = Array(cards.prefix(500))
        save()
    }

    func restoreItem(_ id: String) {
        preferences.cards = hiddenCards.filter { $0.id != id }
        save()
    }

    init(defaults: UserDefaults = .standard, currentProfile: @escaping () -> String = { PhoneProfile.currentID }) {
        self.defaults = defaults
        self.currentProfile = currentProfile
        reload()
    }

    func reload() {
        profileID = currentProfile()
        preferences = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) } ?? Preferences()
        // The same channel chosen under two names (localised and original) is one artist.
        preferences.artists = TasteArtist.unique(preferences.artists.map(\.withSeedChannel))
        markSeeded()
    }

    private func markSeeded() {
        if !preferences.artists.isEmpty && defaults.object(forKey: seededKey) == nil { defaults.set(Date(), forKey: seededKey) }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(preferences) { defaults.set(data, forKey: key) }
    }

    func setArtists(_ updated: [TasteArtist], restoring ids: Set<String> = []) {
        preferences.artists = TasteArtist.unique(updated)
        preferences.hidden.removeAll { ids.contains($0.id) }
        save()
        markSeeded()
    }

    /// A chosen artist learnt its channel or photo: keep it, so it is not searched for again.
    func remember(_ found: TasteArtist) {
        var changed = false
        let updated = preferences.artists.map { artist -> TasteArtist in
            let new = artist.enriched(with: found)
            if new != artist { changed = true }
            return new
        }
        guard changed else { return }
        preferences.artists = TasteArtist.unique(updated)
        save()
    }

    func isPinned(_ id: String) -> Bool { pins.contains { $0.id == id } }
    func isHidden(_ id: String) -> Bool { hidden.contains { $0.id == id } }

    func togglePin(_ song: Song) {
        if isPinned(song.id) {
            preferences.pins.removeAll { $0.id == song.id }
        } else {
            preferences.hidden.removeAll { $0.id == song.id }
            preferences.pins.insert(song, at: 0)
        }
        save()
    }

    func toggleHidden(_ song: Song) {
        if isHidden(song.id) {
            preferences.hidden.removeAll { $0.id == song.id }
        } else {
            preferences.pins.removeAll { $0.id == song.id }
            preferences.hidden.insert(song, at: 0)
        }
        save()
    }
}

struct TasteMix: Identifiable, Codable {
    let artist: TasteArtist
    let songs: [Song]
    let related: [TasteArtist]
    var discoveries: [Song] = []
    var id: String { artist.id }

    /// Network responses finish out of order. Keep each cell tied to its original selection.
    static func ordered(_ mixes: [Self], for artists: [TasteArtist]) -> [Self] {
        artists.compactMap { artist in mixes.last { $0.artist.matches(artist) } }
    }

    static func recommendations(from mixes: [Self], familiar: [[Song]], hidden: Set<String>) -> [Song] {
        let known = Set(familiar.flatMap { $0.map(\.id) })
        let fresh = weave(mixes.map(\.discoveries), excluding: hidden.union(known), limit: 24)
        let artists = weave(mixes.map(\.songs), excluding: hidden, limit: max(40, mixes.count))
        let favourites = weave(familiar, excluding: hidden, limit: 18)
        return weave([artists, fresh, favourites], excluding: hidden, limit: max(40, mixes.count * 3))
    }

    /// Only explicit artist choices reach this function. Likes and play history are merged locally below.
    static func fetch(_ choice: TasteArtist) async -> Self {
        var artist = choice
        var related: [TasteArtist] = []
        var songs: [Song] = []
        var radio: [Song] = []
        if !Task.isCancelled, !PhonePolicy.deferExtras, let (confirmed, page) = try? await choice.confirmedPage() {
            artist = confirmed
            artist.thumbnail = artist.thumbnail ?? page.header?.thumbnail
            related = TasteArtist.catalogue(page.shelves)
            songs = page.shelves.flatMap(\.items).compactMap(\.song).filter { !$0.isVideo }
            if !Task.isCancelled, !PhonePolicy.energySaving, let playlist = page.header?.radioPlaylistId {
                radio = (try? await YTMusic.shared.queue(playlistId: playlist).songs) ?? []
            } else if !Task.isCancelled, !PhonePolicy.energySaving, let seed = songs.first {
                radio = (try? await YTMusic.shared.radio(seed.id)) ?? []
            }
        }
        if songs.isEmpty && radio.isEmpty && !Task.isCancelled && !PhonePolicy.deferExtras {
            let matches = (try? await YTMusic.shared.search(artist.name)) ?? []
            songs = matches.flatMap(\.items).compactMap(\.song).filter { song in
                song.artists.contains { artist.matches(TasteArtist(name: $0.name, browseID: $0.id)) }
            }
        }
        let discoveries = radio.filter { song in
            !song.artists.isEmpty && !song.artists.contains { artist.matches(TasteArtist(name: $0.name, browseID: $0.id)) }
        }
        return Self(artist: artist, songs: weave([songs, radio], excluding: [], limit: 30),
                    related: related, discoveries: discoveries)
    }

    /// Round-robin lets a small source contribute even if the first source contains hundreds of songs.
    static func weave(_ sources: [[Song]], excluding hidden: Set<String>, limit: Int) -> [Song] {
        guard limit > 0 else { return [] }
        var seen = hidden
        var iterators = sources.map { $0.makeIterator() }
        var result: [Song] = []
        while result.count < limit {
            let before = result.count
            for i in iterators.indices {
                while let song = iterators[i].next() {
                    guard !song.isVideo, !song.id.isEmpty, !song.id.hasPrefix("local:"), seen.insert(song.id).inserted else { continue }
                    result.append(song)
                    if result.count == limit { return result }
                    break
                }
            }
            if result.count == before { break }
        }
        return result
    }
}

enum PhoneGenre {
    static let names = ["Pop", "Rock", "Hip-Hop", "R&B", "Indie", "K-Pop", "Jazz", "Lo-Fi",
                        "Dance", "Metal", "Soul", "Techno", "Ambient", "Acoustic", "Chill", "Workout"]

    static func playlistQuery(_ input: String) -> String {
        let term = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.localizedCaseInsensitiveContains("playlist") || term.localizedCaseInsensitiveContains("плейлист")
            ? term : term + " playlist"
    }
}
