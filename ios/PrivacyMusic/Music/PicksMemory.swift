import Foundation

/// What the quick picks showed and when (song id → milliseconds), per profile, for a week. Pure value + storage.
struct PicksMemory: Codable, Equatable {
    var shown: [String: Int64] = [:]
    /// Artists of the last visible set (keys as `TasteEngine.key`).
    var lastArtists: [String] = []

    static let keep: Int64 = 7 * 86_400_000
    static let cap = 400

    mutating func note(_ ids: [String], artists: [String], at ms: Int64) {
        for id in ids { shown[id] = ms }
        lastArtists = artists
        shown = shown.filter { ms - $0.value < Self.keep }
        if shown.count > Self.cap {
            let keepIDs = Set(shown.sorted { $0.value > $1.value }.prefix(Self.cap).map(\.key))
            shown = shown.filter { keepIDs.contains($0.key) }
        }
    }

    static func key(_ profile: String) -> String { "home.picks.shown." + profile }

    static func load(profile: String, defaults: UserDefaults = .standard) -> PicksMemory {
        guard let data = defaults.data(forKey: key(profile)),
              let value = try? JSONDecoder().decode(PicksMemory.self, from: data) else { return PicksMemory() }
        return value
    }

    func save(profile: String, defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key(profile)) }
    }
}
