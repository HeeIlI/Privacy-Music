import Foundation
import SwiftUI

/// One real album cover per genre tile on the Search page: the cover of the genre's first playlist.
/// Two searches at a time, the pictures are kept on disk, and the tiles fill in as a group. A cover older than
/// 30 days is renewed quietly, one a day. Never in Privacy mode; a warm phone goes one by one with a pause.
@MainActor
final class GenreArt: ObservableObject {
    static let shared = GenreArt(wait: .milliseconds(1500))
    @Published private(set) var covers: [String: String]
    private let key = "search.genreArtist.v1"
    private let stampKey = "search.genreArtist.v1.dates"
    private let renewalKey = "search.genreArtist.v1.renewed"
    private var running = false
    private let defaults: UserDefaults
    /// The cover's address for a genre, and the download of that picture into the image cache.
    private let cover: (String) async -> String?
    private let keep: (String) async -> Void

    /// How long after the page is asked for the searches begin: the first opening of Search builds the page.
    private let wait: Duration

    init(defaults: UserDefaults = .standard, wait: Duration = .zero,
         cover: @escaping (String) async -> String? = GenreArt.search,
         keep: @escaping (String) async -> Void = { _ = await ImageCache.shared.load($0) }) {
        self.defaults = defaults
        self.wait = wait
        self.cover = cover
        self.keep = keep
        // Pictures picked from search results by earlier builds must not come back.
        for old in ["search.genreAlbumArt.v2", "search.genreAlbumArt.v2.dates", "search.genreAlbumArt.v2.renewed"] {
            defaults.removeObject(forKey: old)
        }
        covers = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    /// Genres to ask for now: all without a picture, plus at most one old one a day.
    nonisolated static func wanted(names: [String], covers: [String: String], stamps: [String: Double], renewed: Double,
                       now: Double) -> [String] {
        var result = names.filter { covers[$0] == nil }
        if now - renewed >= 86_400,
           let old = names.first(where: { covers[$0] != nil && now - (stamps[$0] ?? 0) > 30 * 86_400 }) {
            result.append(old)
        }
        return result
    }

    func refreshIfNeeded() {
        guard !running, !PhonePolicy.offline, !PhoneResources.shared.inactive else { return }
        let now = Date().timeIntervalSince1970
        let old = defaults.dictionary(forKey: stampKey) as? [String: Double] ?? [:]
        let wanted = Self.wanted(names: PhoneGenre.names, covers: covers, stamps: old,
                                 renewed: defaults.double(forKey: renewalKey), now: now)
        guard !wanted.isEmpty else { return }
        if wanted.contains(where: { covers[$0] != nil }) { defaults.set(now, forKey: renewalKey) }
        running = true
        Task {
            defer { running = false }
            try? await Task.sleep(for: wait)
            var stamps = old
            let slow = PhonePolicy.deferExtras
            var pending: [String: String] = [:]
            let started = Date()
            let cover = self.cover, keep = self.keep
            let fetch: @Sendable (String) async -> (String, String?) = { name in
                guard let art = await cover(name) else { return (name, nil) }
                await keep(art)
                return (name, art)
            }
            await withTaskGroup(of: (String, String?).self) { group in
                var rest = wanted.makeIterator()
                for _ in 0..<(slow ? 1 : 2) {
                    if let name = rest.next() { group.addTask { await fetch(name) } }
                }
                for await (name, art) in group {
                    if let art {
                        pending[name] = art
                        stamps[name] = now
                        if pending.count >= 8 || Date().timeIntervalSince(started) >= 1.5 {
                            publish(&pending, stamps: stamps)
                        }
                    }
                    guard !Task.isCancelled, !PhonePolicy.offline, !PhoneResources.shared.inactive else { break }
                    if let next = rest.next() {
                        if slow { try? await Task.sleep(for: .seconds(2)) }
                        group.addTask { await fetch(next) }
                    }
                }
            }
            publish(&pending, stamps: stamps)
        }
    }

    private func publish(_ pending: inout [String: String], stamps: [String: Double]) {
        guard !pending.isEmpty else { return }
        let batch = pending
        pending = [:]
        withAnimation(.easeInOut(duration: 0.3)) { covers.merge(batch) { _, new in new } }
        defaults.set(covers, forKey: key)
        defaults.set(stamps, forKey: stampKey)
    }

    /// Real, well-known performers of each genre, checked by hand; none of them Russian. Their official artist photos
    /// are the only pictures on the tiles: covers picked from search results brought generated art and painted titles.
    nonisolated static let artists: [String: [String]] = [
        "Pop": ["Dua Lipa", "Olivia Rodrigo"], "Rock": ["Arctic Monkeys", "Foo Fighters"],
        "Hip-Hop": ["Kendrick Lamar", "Travis Scott"], "R&B": ["SZA", "The Weeknd"],
        "Indie": ["Tame Impala", "Phoebe Bridgers"], "K-Pop": ["BLACKPINK", "Stray Kids"],
        "Jazz": ["Miles Davis", "Norah Jones"], "Lo-Fi": ["Joji", "Tom Misch"],
        "Dance": ["Calvin Harris", "David Guetta"], "Metal": ["Metallica", "Iron Maiden"],
        "Soul": ["Amy Winehouse", "Aretha Franklin"], "Techno": ["Charlotte de Witte", "Amelie Lens"],
        "Ambient": ["Brian Eno", "Nils Frahm"], "Acoustic": ["Ed Sheeran", "Passenger"],
        "Chill": ["Khalid", "Jack Johnson"], "Workout": ["Eminem", "Imagine Dragons"],
    ]

    /// The photo from that very artist's own page; nothing when there is no exact match, and the tile stays a colour.
    nonisolated static func photo(of name: String, in shelves: [Shelf]) -> String? {
        for case .artist(let artist) in shelves.flatMap(\.items) where ArtistName.key(artist.name) == ArtistName.key(name) {
            if let picture = artist.thumbnail { return YTParser.resize(picture, 360) ?? picture }
        }
        return nil
    }

    nonisolated static func search(_ genre: String) async -> String? {
        for name in artists[genre] ?? [] {
            // In English: a localised channel name («Біллі Ейліш») would not match.
            guard let shelves = try? await YTMusic.shared.search(name, language: "en") else { return nil }
            if let picture = photo(of: name, in: shelves) { return picture }
        }
        return nil
    }
}
