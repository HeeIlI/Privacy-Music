import Foundation

/// One real playlist cover per genre tile on the Search page. Looked up on an unmetered network only,
/// one genre at a time, at most once every 14 days; never in Privacy mode or while the phone is hot.
@MainActor
final class GenreArt: ObservableObject {
    static let shared = GenreArt()
    @Published private(set) var covers: [String: String]
    private let key = "search.genreArt"
    private let stampKey = "search.genreArt.date"
    private var running = false

    private init() {
        covers = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    func refreshIfNeeded() {
        let age = Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: stampKey)
        guard !running, age > 14 * 86_400, !PhonePolicy.offline, !PhonePolicy.deferExtras,
              PhoneResources.shared.unmetered else { return }
        running = true
        Task {
            defer { running = false }
            for name in PhoneGenre.names {
                guard !Task.isCancelled, !PhonePolicy.offline, !PhonePolicy.deferExtras else { return }
                guard let shelves = try? await YTMusic.shared.search(PhoneGenre.playlistQuery(name)) else { continue }
                let first = shelves.flatMap(\.items).first { if case .playlist = $0 { return true }; return false }
                if let art = first?.thumbnail { covers[name] = YTParser.resize(art, 360) ?? art }
                UserDefaults.standard.set(covers, forKey: key)
            }
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: stampKey)
        }
    }
}
