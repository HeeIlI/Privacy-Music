import Foundation

/// The optional extras of a profile (J2+). Kept only on this iPhone: not in backups or computer sync.
/// Every field is optional, so a profile without card.json opens as before.
struct ProfileCard: Codable, Equatable {
    var nick: String?
    var bio: String?
    /// "tint" (the default) or the id of a `PhoneAccent`.
    var color: String?

    static let nickLimit = 24
    static let bioLimit = 80

    static func file(in directory: URL) -> URL { directory.appendingPathComponent("card.json") }
    static func banner(in directory: URL) -> URL { directory.appendingPathComponent("banner.jpg") }

    static func load(from directory: URL) -> ProfileCard {
        (try? Storage.read(ProfileCard.self, from: file(in: directory))) ?? ProfileCard()
    }

    /// Cut to the limits; empty text becomes nil.
    func normalized() -> ProfileCard {
        func clean(_ text: String?, _ limit: Int) -> String? {
            let trimmed = String((text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
            return trimmed.isEmpty ? nil : trimmed
        }
        return ProfileCard(nick: clean(nick, Self.nickLimit), bio: clean(bio, Self.bioLimit), color: color)
    }

    func save(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Storage.write(JSONEncoder().encode(normalized()), to: Self.file(in: directory))
    }
}
