import SwiftUI

/// Long press on an album, playlist or artist card (songs have `SongMenu`).
struct ItemMenu: View {
    let item: Item
    @ObservedObject private var taste = PhoneTaste.shared
    private var player: PlayerController { PlayerController.shared! } // no state read here: not observed
    @EnvironmentObject private var music: MusicLibrary

    var body: some View {
        switch item {
        case .song(let song):
            SongMenu(song: song)
        case .album(let album):
            collection(album.browseId, title: album.title, key: item.id,
                       link: "https://music.youtube.com/browse/" + album.browseId)
        case .playlist(let playlist):
            let list = playlist.browseId.hasPrefix("VL") ? String(playlist.browseId.dropFirst(2)) : playlist.browseId
            collection(playlist.browseId, title: playlist.title, key: item.id,
                       link: "https://music.youtube.com/playlist?list=" + list)
        case .artist(let found):
            let artist = TasteArtist(name: found.name, browseID: found.browseId, thumbnail: found.thumbnail)
            let selected = taste.artists.contains { $0.matches(artist) }
            ControlGroup { playActions(found.browseId) }
            Button {
                if selected { taste.setArtists(taste.artists.filter { !$0.matches(artist) }) }
                else { taste.setArtists(taste.artists + [artist]) }
            } label: {
                Label(selected ? T("Відписатися") : T("Підписатися"), systemImage: selected ? "person.badge.minus" : "person.badge.plus")
            }
            Menu {
                FilterMenuButton(key: RussianFilter.key(artist: found.name, channel: found.browseId), title: found.name,
                                 hidden: RussianFilter.shared.blocks(item))
                hide
                share("https://music.youtube.com/channel/" + found.browseId)
            } label: { Label(T("Ще"), systemImage: "ellipsis") }
        }
    }

    @ViewBuilder private func playActions(_ id: String) -> some View {
        Button { run(id) { player.playAll($0) } } label: { Label(T("Слухати"), systemImage: "play") }
        Button { run(id) { player.playAll($0, shuffled: true) } } label: { Label(T("Перемішати"), systemImage: "shuffle") }
        Button { run(id) { if let first = $0.first { player.playRadio(first) } } } label: {
            Label(T("Радіо"), systemImage: "dot.radiowaves.left.and.right")
        }
    }

    @ViewBuilder private func collection(_ id: String, title: String, key: String, link: String) -> some View {
        ControlGroup { playActions(id) }
        Button { run(id) { _ = music.createPlaylist(title, songs: $0, description: "") } } label: {
            Label(T("Зберегти в медіатеку"), systemImage: "plus.square.on.square")
        }
        Button { run(id) { Downloads.shared.download($0) } } label: { Label(T("Завантажити"), systemImage: "arrow.down.circle") }
        Menu {
            Button { run(id) { player.playNext($0.map(\.track)) } } label: { Label(T("Відтворити наступним"), systemImage: "text.insert") }
            Button { run(id) { player.enqueue($0.map(\.track)) } } label: { Label(T("Додати в чергу"), systemImage: "text.append") }
            FilterMenuButton(key: key, title: title, hidden: RussianFilter.shared.blocks(item))
            hide
            share(link)
        } label: { Label(T("Ще"), systemImage: "ellipsis") }
    }

    private var hide: some View {
        Button { taste.hideItem(item.id, title: item.title) } label: { Label(T("Не цікавить"), systemImage: "hand.thumbsdown") }
    }

    @ViewBuilder private func share(_ link: String) -> some View {
        if let url = URL(string: link) {
            ShareLink(item: url) { Label(T("Поділитися"), systemImage: "square.and.arrow.up") }
        }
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
