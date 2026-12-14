import Foundation

/// The last Home shown, so a launch paints it at once and refreshes quietly. Song metadata only.
enum HomeSnapshot {
    private static var file: URL { Storage.imageCache.deletingLastPathComponent().appendingPathComponent("home-snapshot.json") }
    struct Contents: Codable { var mixes: [TasteMix]; var profile: String }

    static func load(profile: String) -> [TasteMix]? {
        guard let data = try? Data(contentsOf: file),
              let contents = try? JSONDecoder().decode(Contents.self, from: data), contents.profile == profile else { return nil }
        return contents.mixes
    }

    static func save(_ mixes: [TasteMix], profile: String) {
        guard !PhonePolicy.offline, let data = try? JSONEncoder().encode(Contents(mixes: mixes, profile: profile)) else { return }
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
