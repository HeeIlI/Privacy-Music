import SwiftUI

enum HomeTileText {
    static func title(_ tile: HomeTile) -> String {
        switch tile.kind {
        case .liked: return T("Вподобані")
        case .downloads: return T("Завантажено")
        case .history: return T("Історія")
        default: return tile.title
        }
    }
}

/// "New tile" (HM-6): playlists, albums and artists from the person's own library.
struct HomePinSheet: View {
    private enum Kind: Hashable { case playlists, albums, artists }
    @EnvironmentObject private var music: MusicLibrary
    @ObservedObject var session = HomeEditSession.shared
    @State private var kind = Kind.playlists
    @State private var query = ""
    var palette = PhonePalette()

    var body: some View {
        let all = candidates
        let needle = query.trimmingCharacters(in: .whitespaces)
        let found = needle.isEmpty ? all : all.filter { HomeTileText.title($0.tile).localizedStandardContains(needle) }
        PhoneCompactSheet(title: T("Нова плитка")) {
            Picker(T("Нова плитка"), selection: $kind) {
                Text(T("Плейлисти")).tag(Kind.playlists)
                Text(T("Альбоми")).tag(Kind.albums)
                Text(T("Виконавці")).tag(Kind.artists)
            }
            .pickerStyle(.segmented)
            if all.count > 8 {
                TextField(T("Пошук"), text: $query)
                    .autocorrectionDisabled().submitLabel(.search)
                    .padding(.horizontal, 16).frame(minHeight: PD.hit)
                    .background(Color.primary.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: PD.heroRadius, style: .continuous))
            }
            if !found.isEmpty {
                LazyVStack(spacing: 0) {
                    ForEach(found, id: \.tile.id) { item in
                        if item.tile.id != found.first?.tile.id { PhoneDivider() }
                        row(item)
                    }
                }
                .background(Color.primary.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: PD.heroRadius, style: .continuous))
            }
            Text(T("До 8 плиток. Нова стає в кінець, звідти її можна перетягнути."))
                .font(.footnote).foregroundStyle(palette.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private struct Candidate {
        let tile: HomeTile
        let note: String
    }

    private func row(_ item: Candidate) -> some View {
        let tile = item.tile
        let pinned = session.draft.tiles.contains { $0.id == tile.id }
        let full = session.draft.tiles.count >= HomeTiles.limit
        return Button {
            withAnimation(PM.standard) {
                if pinned { session.draft.remove(tile: tile.id) } else { session.draft.pin(tile) }
            }
        } label: {
            HStack(spacing: PD.gap) {
                HomeTileCover(tile: tile)
                VStack(alignment: .leading, spacing: 2) {
                    Text(HomeTileText.title(tile)).font(.body.weight(.semibold)).lineLimit(2)
                    Text(item.note).font(.footnote).foregroundStyle(palette.secondaryText).lineLimit(1)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: pinned ? "checkmark.circle.fill" : "plus.circle").font(.title2)
                    .foregroundStyle(pinned ? palette.tint : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, PD.gap).padding(.vertical, PD.tight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!pinned && full)
        .opacity(!pinned && full ? 0.4 : 1)
        .accessibilityAddTraits(pinned ? .isSelected : [])
    }

    private var candidates: [Candidate] {
        switch kind {
        case .playlists:
            let built = [HomeTile(kind: .liked), HomeTile(kind: .downloads), HomeTile(kind: .history)]
            let counts = [music.liked.count, Downloads.shared.songs.count, music.history.count]
            var list: [Candidate] = zip(built, counts).map { Candidate(tile: $0, note: songCount($1)) }
            list += music.playlists.map {
                Candidate(tile: HomeTile(kind: .playlist, ref: $0.id, title: $0.name),
                          note: T("Плейлист") + " · " + songCount($0.songs.count))
            }
            return list
        case .albums:
            var seen = Set<String>()
            return (music.liked + music.playlists.flatMap(\.songs) + music.history).compactMap { song -> Candidate? in
                guard let album = song.album, let id = album.id, seen.insert(id).inserted else { return nil }
                return Candidate(tile: HomeTile(kind: .album, ref: id, title: album.name, thumbnail: song.thumbnail),
                                 note: T("Альбом"))
            }
        case .artists:
            var seen = Set<String>()
            let chosen = PhoneTaste.shared.artists.compactMap { artist -> HomeTile? in
                guard let id = artist.browseID, seen.insert(id).inserted else { return nil }
                return HomeTile(kind: .artist, ref: id, title: artist.name, thumbnail: artist.thumbnail)
            }
            let heard = (music.liked + music.history).flatMap(\.artists).compactMap { artist -> HomeTile? in
                guard let id = artist.id, seen.insert(id).inserted else { return nil }
                return HomeTile(kind: .artist, ref: id, title: artist.name)
            }
            return (chosen + heard).map { Candidate(tile: $0, note: T("Виконавець")) }
        }
    }
}

/// The 44-pt picture of a tile in the sheets.
struct HomeTileCover: View {
    let tile: HomeTile
    @EnvironmentObject private var music: MusicLibrary
    var palette = PhonePalette()

    var body: some View {
        content.frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: tile.kind == .artist ? 22 : 8, style: .continuous))
            .accessibilityHidden(true)
    }

    @ViewBuilder private var content: some View {
        switch tile.kind {
        case .liked: symbol("heart.fill")
        case .downloads: symbol("arrow.down.circle.fill")
        case .history: symbol("clock.fill")
        case .playlist:
            if let list = music.playlists.first(where: { $0.id == tile.ref }) { PlaylistCover(playlist: list) }
        case .artist:
            TastePortrait(artist: TasteArtist(name: tile.title, browseID: tile.ref, thumbnail: tile.thumbnail))
        case .album, .mix: RemoteImage(url: YTParser.resize(tile.thumbnail, 144))
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).foregroundStyle(palette.onTint)
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(palette.tint)
    }
}
