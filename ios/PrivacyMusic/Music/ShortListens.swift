import Foundation

/// Which song is being listened to, how much of it was really heard, and which saved files its play used.
/// A song heard for under ten seconds in all is not kept in the cache.
struct ShortListens {
    static let enough: Double = 10

    struct Left: Equatable {
        let id: String
        /// Ids of the saved files: the song's own, and the album audio played for a clip.
        let files: Set<String>
        let heardEnough: Bool
    }

    private var heard: [String: Double] = [:]
    private(set) var id: String?
    private(set) var files: Set<String> = []

    /// Tells the song that was left when the current one changes.
    mutating func follow(_ next: String?) -> Left? {
        guard next != id else { return nil }
        let left = id.map { Left(id: $0, files: files, heardEnough: (heard[$0] ?? 0) >= Self.enough) }
        id = next
        files = next.map { [$0] } ?? []
        return left
    }

    mutating func hold(_ file: String) {
        if id != nil { files.insert(file) }
    }

    /// Media that played: the clock's step, never a seek or a wait.
    mutating func add(_ seconds: Double) {
        guard let id, seconds > 0, seconds < 3 else { return }
        heard[id, default: 0] += seconds
    }
}
