#if DEBUG
import Foundation

/// UI tests only: playlists and likes with short and long names, so the list screens have rows to photograph.
enum UITestSeed {
    @MainActor static func fill(_ music: MusicLibrary) {
        guard music.playlists.isEmpty, music.liked.isEmpty else { return }
        let names = ["AIR", "Adele", "Billie Eilish", "John Powell, Hans Zimmer",
                     "The London Symphony Orchestra and Chorus", "Океан Ельзи"]
        let songs = (0..<24).map { index -> Song in
            var song = Song(id: "uiseed\(index)", title: "Test Drive \(index + 1)",
                            artists: [NameRef(name: names[index % names.count])], thumbnail: nil)
            song.duration = 118 + index * 23
            return song
        }
        for song in songs.prefix(8) { music.setLiked(song, true) }
        _ = music.createPlaylist("Вечірній плейлист для довгої дороги", songs: songs,
                                 description: "Спокійні пісні для вечора, коли не хочеться нічого вибирати вручну.")
        _ = music.createPlaylist("Зал", songs: Array(songs.prefix(6)))
        _ = music.createPlaylist("Ранок", songs: Array(songs.suffix(6)))
        // A short history, so the Library has its first section.
        for song in songs.prefix(5) { _ = music.startPlay(song) }
    }
}
#endif
