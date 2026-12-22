import SwiftUI

/// Long press on an album, playlist or artist card (songs have `SongMenu`).
struct ItemMenu: View {
    let item: Item
    @ObservedObject private var taste = PhoneTaste.shared
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary

    var body: some View {
        switch item {
        case .song(let song):
            SongMenu(song: song)
        case .album(let album):
            collection(album.browseId, title: album.title, copy: false)
            FilterMenuButton(key: item.id, title: album.title, hidden: RussianFilter.shared.blocks(item))
            hide
        case .playlist(let playlist):
            collection(playlist.browseId, title: playlist.title, copy: true)
            FilterMenuButton(key: item.id, title: playlist.title, hidden: RussianFilter.shared.blocks(item))
            hide
        case .artist(let found):
            let artist = TasteArtist(name: found.name, browseID: found.browseId, thumbnail: found.thumbnail)
            let selected = taste.artists.contains { $0.matches(artist) }
            Button {
                if selected { taste.setArtists(taste.artists.filter { !$0.matches(artist) }) }
                else { taste.setArtists(taste.artists + [artist]) }
            } label: {
                Label(selected ? T("Відписатися") : T("Підписатися"), systemImage: selected ? "person.badge.minus" : "person.badge.plus")
            }
            FilterMenuButton(key: RussianFilter.key(artist: found.name, channel: found.browseId), title: found.name,
                             hidden: RussianFilter.shared.blocks(item))
            hide
        }
    }

    @ViewBuilder private func collection(_ id: String, title: String, copy: Bool) -> some View {
        Button { run(id) { player.playAll($0) } } label: { Label(T("Відтворити"), systemImage: "play") }
        Button { run(id) { player.playAll($0, shuffled: true) } } label: { Label(T("Перемішати"), systemImage: "shuffle") }
        Button { run(id) { player.playNext($0.map(\.track)) } } label: { Label(T("Відтворити наступним"), systemImage: "text.insert") }
        Button { run(id) { player.enqueue($0.map(\.track)) } } label: { Label(T("Додати в чергу"), systemImage: "text.append") }
        if copy {
            Button { run(id) { _ = music.createPlaylist(title, songs: $0, description: "") } } label: {
                Label(T("Зберегти копію на пристрої"), systemImage: "plus.square.on.square")
            }
        }
        Button { run(id) { Downloads.shared.download($0) } } label: { Label(T("Завантажити"), systemImage: "arrow.down.circle") }
    }

    private var hide: some View {
        Button { taste.hideItem(item.id, title: item.title) } label: { Label(T("Не цікавить"), systemImage: "hand.thumbsdown") }
    }

    /// The whole album or playlist, read only when something was chosen.
    private func run(_ browseId: String, _ action: @escaping @MainActor ([Song]) -> Void) {
        Task { @MainActor in
            let songs = await Self.songs(browseId)
            if !songs.isEmpty { action(songs) }
        }
    }

    private static func songs(_ browseId: String) async -> [Song] {
        guard let page = try? await YTMusic.shared.browse(browseId) else { return [] }
        if let id = page.header?.playlistId, let all = try? await YTMusic.shared.playlistSongs(id), !all.isEmpty { return all }
        return page.songs
    }
}
