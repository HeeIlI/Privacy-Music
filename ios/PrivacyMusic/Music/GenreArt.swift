import Foundation

/// One real album cover per genre tile on the Search page: the cover of the first song of the genre's playlist.
/// One genre at a time, at most once every 14 days; a missed genre is tried again on the next visit.
/// Never in Privacy mode or while the phone is hot.
@MainActor
final class GenreArt: ObservableObject {
    static let shared = GenreArt()
    @Published private(set) var covers: [String: String]
    private let key = "search.genreAlbumArt"
    private let stampKey = "search.genreAlbumArt.date"
    private var running = false

    private init() {
        covers = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    func refreshIfNeeded() {
        let age = Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: stampKey)
        let stale = age > 14 * 86_400
        let wanted = PhoneGenre.names.filter { stale || covers[$0] == nil }
        guard !running, !wanted.isEmpty, !PhonePolicy.offline, !PhonePolicy.deferExtras else { return }
        running = true
        Task {
            defer { running = false }
            for name in wanted {
                guard !Task.isCancelled, !PhonePolicy.offline, !PhonePolicy.deferExtras else { return }
                if let art = await Self.cover(of: name) {
                    covers[name] = art
                    UserDefaults.standard.set(covers, forKey: key)
                }
            }
            if stale { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: stampKey) }
        }
    }

    private static func cover(of genre: String) async -> String? {
        guard let shelves = try? await YTMusic.shared.search(PhoneGenre.playlistQuery(genre)) else { return nil }
        for item in shelves.flatMap(\.items) {
            guard case .playlist(let playlist) = item else { continue }
            let id = playlist.playlistId ?? (playlist.browseId.hasPrefix("VL") ? String(playlist.browseId.dropFirst(2)) : playlist.browseId)
            let song = (try? await YTMusic.shared.playlistSongs(id, limit: 1))?.first
            return (song?.thumbnail ?? playlist.thumbnail).map { YTParser.resize($0, 360) ?? $0 }
        }
        return nil
    }
}
