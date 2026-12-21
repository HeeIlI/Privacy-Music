import Foundation

/// The last Home shown, so a launch paints it at once and refreshes quietly. Song metadata only.
enum HomeSnapshot {
    private static var file: URL { Storage.imageCache.deletingLastPathComponent().appendingPathComponent("home-snapshot.json") }
    struct Contents: Codable { var mixes: [TasteMix]; var profile: String; var date: Date? }

    static func load(profile: String) -> [TasteMix]? { loadWithDate(profile: profile)?.mixes }

    static func loadWithDate(profile: String) -> (mixes: [TasteMix], date: Date?)? {
        guard let data = try? Data(contentsOf: file),
              let contents = try? JSONDecoder().decode(Contents.self, from: data), contents.profile == profile else { return nil }
        return (contents.mixes, contents.date)
    }

    static func save(_ mixes: [TasteMix], profile: String) {
        guard !PhonePolicy.offline, let data = try? JSONEncoder().encode(Contents(mixes: mixes, profile: profile, date: Date())) else { return }
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
