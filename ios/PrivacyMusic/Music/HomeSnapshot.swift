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

/// The last YouTube Music shelves of Home, kept beside the snapshot above.
enum HomeShelves {
    private static var file: URL { Storage.imageCache.deletingLastPathComponent().appendingPathComponent("home-shelves.json") }
    struct Contents: Codable { var shelves: [Shelf]; var key: String; var date: Date }

    /// Another profile, language or region gets other shelves.
    static var key: String { PhoneProfile.currentID + ":" + YTMusic.language + ":" + YTMusic.region }

    static func load(key: String) -> Contents? {
        guard let data = try? Data(contentsOf: file),
              let contents = try? JSONDecoder().decode(Contents.self, from: data), contents.key == key else { return nil }
        return contents
    }

    static func save(_ shelves: [Shelf], key: String) {
        guard !PhonePolicy.offline, !shelves.isEmpty,
              let data = try? JSONEncoder().encode(Contents(shelves: shelves, key: key, date: Date())) else { return }
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
