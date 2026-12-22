import Foundation

/// F10: a stored length that is twice the true one (within 3 s) is replaced; anything else stays.
enum StatsMigration {
    static let flag = "migration.lengths.072"

    static func fixed(_ songs: [String: Song], truth: (String) -> Double?) -> [String: Song] {
        songs.mapValues { song in
            guard let stored = song.duration, let real = truth(song.id), real > 0,
                  abs(Double(stored) - 2 * real) <= 3 else { return song }
            var repaired = song
            repaired.duration = Int(real.rounded())
            return repaired
        }
    }
}
