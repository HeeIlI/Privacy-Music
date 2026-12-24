import Foundation

/// The Library's «Виконавці»: one row per artist. The same credits as the statistics, so one artist never stands
/// twice (by channel and by label) and a song of several artists stands under each of them.
enum LibraryArtists {
    struct Group: Equatable {
        let key: String
        let name: String
        let channel: String?
        let tracks: [Track]
        /// The first song that has a picture: a row of identical record placeholders told nobody apart.
        var cover: Track? { tracks.first { $0.thumbnail != nil || $0.hasCover } ?? tracks.first }
    }

    static func groups(_ tracks: [Track]) -> [Group] {
        var songs: [String: Song] = [:]
        for track in tracks { songs[track.id] = Song(id: track.id, title: track.title, artists: refs(track)) }
        var credits = ArtistCredits(songs: songs)
        var members: [String: [Track]] = [:]
        var names: [String: [String: Int64]] = [:]
        for track in tracks {
            var done = Set<String>()
            for (key, name) in refs(track).flatMap({ credits.people($0) }) {
                names[key, default: [:]][name, default: 0] += 1
                if done.insert(key).inserted { members[key, default: []].append(track) }
            }
        }
        var channels: [String: String] = [:]
        for (channel, key) in credits.channelKeys.sorted(by: { $0.key < $1.key }) where channels[key] == nil {
            channels[key] = channel
        }
        return members.map { key, list in
            Group(key: key, name: ArtistCredits.shownName(names[key] ?? [:]), channel: channels[key], tracks: list)
        }
        .sorted {
            let order = $0.name.localizedCaseInsensitiveCompare($1.name)
            return order == .orderedSame ? $0.key < $1.key : order == .orderedAscending
        }
    }

    private static func refs(_ track: Track) -> [NameRef] {
        if let artists = track.artists, !artists.isEmpty { return artists }
        guard let artist = track.artist, !artist.isEmpty else { return [] }
        return [NameRef(name: artist, id: track.artistID)]
    }
}
