import Foundation
import SwiftUI

/// One real album cover per genre tile on the Search page: the cover of the genre's first playlist.
/// Four searches at a time, the pictures are kept on disk, and the tiles fill in as a group. A cover older than
/// 30 days is renewed quietly, one a day. Never in Privacy mode; a warm phone goes one by one with a pause.
@MainActor
final class GenreArt: ObservableObject {
    static let shared = GenreArt()
    @Published private(set) var covers: [String: String]
    private let key = "search.genreAlbumArt.v2"
    private let stampKey = "search.genreAlbumArt.v2.dates"
    private let renewalKey = "search.genreAlbumArt.v2.renewed"
    private var running = false
    private let defaults: UserDefaults
    /// The cover's address for a genre, and the download of that picture into the image cache.
    private let cover: (String) async -> String?
    private let keep: (String) async -> Void

    init(defaults: UserDefaults = .standard,
         cover: @escaping (String) async -> String? = GenreArt.search,
         keep: @escaping (String) async -> Void = { _ = await ImageCache.shared.load($0) }) {
        self.defaults = defaults
        self.cover = cover
        self.keep = keep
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
                for _ in 0..<(slow ? 1 : 4) {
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

    /// An album's or a song's cover from the genre's results. Playlist covers have the genre's name painted on them,
    /// and the tile wrote it a second time over the top (F35.5).
    nonisolated static func search(_ genre: String) async -> String? {
        guard let shelves = try? await YTMusic.shared.search(genre) else { return nil }
        let items = shelves.flatMap(\.items)
        let pick = items.first { if case .album = $0 { return true }; return false }
            ?? items.first { $0.song != nil }
        return pick?.thumbnail.map { YTParser.resize($0, 360) ?? $0 }
    }
}
