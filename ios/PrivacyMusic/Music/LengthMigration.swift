import Foundation

/// FIX-lengths: brings every store under LengthBook. Versioned and idempotent: the healing pass runs on every launch.
enum LengthMigration {
    static let versionKey = "lengths.migration"
    static let version = 3

    private struct V1Entry: Codable { var id: String; var seconds: Double }

    /// lengths.json v1 → book as `.legacy` (never over a YouTube number).
    static func importV1(_ file: URL = Storage.root.appendingPathComponent("lengths.json"), into book: LengthBook = .shared) {
        guard let entries = ((try? Storage.read([V1Entry].self, from: file)) ?? nil) else { return }
        for entry in entries { book.note(entry.id, entry.seconds, .legacy) }
    }

    /// Statistics and the taste log only ever held the player's number of the moment. Drop it unless YouTube agrees.
    static func cleaned(_ songs: [String: Song], book: LengthBook = .shared) -> [String: Song] {
        songs.mapValues { song in
            var song = song
            song.duration = book.trusted(song.id).map { Int($0.shown.rounded()) } // length-ok: the book's number
            return song
        }
    }

    /// Likes, playlists and saved songs: the book's number where it has one from YouTube, else what was listed.
    static func healed(_ songs: [Song], book: LengthBook = .shared) -> [Song] {
        songs.map { song in
            guard let known = book.trusted(song.id) else { return song }
            var song = song
            song.duration = Int(known.shown.rounded()) // length-ok: the book's number
            return song
        }
    }

    /// Runs once per version. A saved download's number may be a snapshot of the player's, so it is only `.legacy`:
    /// the healer still asks YouTube about it (new downloads note YouTube's own number as they are saved).
    static func runOnce(defaults: UserDefaults = .standard, downloads: [Song], book: LengthBook = .shared) -> Bool {
        guard defaults.integer(forKey: versionKey) < version else { return false }
        importV1(into: book)
        for song in downloads { book.note(song.id, song.duration.map(Double.init), .legacy) } // length-ok: kept as unverified
        defaults.set(version, forKey: versionKey)
        return true
    }
}
