import Foundation

/// «Звільнити місце» (0.7.3, N6): which saved songs have not been listened to for long. Nothing is ever removed by
/// itself: this only offers, the person picks and confirms.
enum FreeSpace {
    static let idleDays = 60
    static let lowBytes: Int64 = 2_000_000_000

    struct Candidate: Equatable {
        let song: Song
        let bytes: Int64
        /// nil: never listened to (as far as the history on this iPhone goes).
        let lastPlayed: Date?
    }

    struct Group: Identifiable {
        /// The playlist kept offline, the album, or the song itself.
        let id: String
        /// nil for a single song.
        let title: String?
        let songs: [Candidate]
        var bytes: Int64 { songs.reduce(0) { $0 + $1.bytes } }
        var ids: Set<String> { Set(songs.map(\.song.id)) }
        /// The latest listen among its songs.
        var lastPlayed: Date? { songs.compactMap(\.lastPlayed).max() }
    }

    /// Songs not heard for `idleDays` (never heard: saved that long ago), grouped by the offline playlist or album
    /// they were saved with, the largest first.
    static func groups(songs: [Song], plays: [PlayRecord], saved: (String) -> Date?, size: (String) -> Int64,
                       playlists: [(id: String, name: String, songs: Set<String>)], now: Date = Date()) -> [Group] {
        var last: [String: Int64] = [:]
        for play in plays { last[play.song] = max(last[play.song] ?? 0, play.at) }
        let limit = now.addingTimeInterval(-Double(idleDays) * 86_400)
        let idle: [Candidate] = songs.compactMap { song in
            let heard = last[song.id].map { Date(timeIntervalSince1970: Double($0) / 1000) }
            // A song saved lately stays, even if its last listen is old.
            guard let downloaded = saved(song.id), downloaded < limit, (heard ?? .distantPast) < limit else { return nil }
            return Candidate(song: song, bytes: size(song.id), lastPlayed: heard)
        }
        var albums: [String: Int] = [:]
        for item in idle { if let album = item.song.album?.id ?? item.song.album?.name { albums[album, default: 0] += 1 } }
        var groups: [String: (title: String?, songs: [Candidate])] = [:]
        for item in idle {
            let key: String
            let title: String?
            if let list = playlists.first(where: { $0.songs.contains(item.song.id) }) {
                key = "list:" + list.id
                title = list.name
            } else if let album = item.song.album?.id ?? item.song.album?.name, albums[album, default: 0] > 1 {
                key = "album:" + album
                title = item.song.album?.name
            } else {
                key = "song:" + item.song.id
                title = nil
            }
            groups[key, default: (title, [])].songs.append(item)
        }
        return groups.map { Group(id: $0.key, title: $0.value.title, songs: $0.value.songs) }
            .sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.id < $1.id }
    }
}
