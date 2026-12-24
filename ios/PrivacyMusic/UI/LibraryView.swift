import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerController
    @State private var importing = false
    @State private var importingHere = false
    @State private var namingPlaylist = false
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var downloads: Downloads

    var body: some View {
        let _ = Diag.mark("library")
        Group {
            if UIDevice.current.userInterfaceIdiom == .phone {
                phoneLibrary
            } else {
                tabletLibrary
            }
        }
        .navigationTitle(T("Медіатека"))
        .phoneRootTitle()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { importing = true } label: { Label(T("Додати музику"), systemImage: "plus") }
                    .disabled(library.isImporting)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio], allowsMultipleSelection: true,
                      onCompletion: handleImport)
        .overlay {
            ZStack {
                if library.isImporting {
                    PhoneToast(text: T("Імпорт…"), symbol: "square.and.arrow.down")
                        .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, UIDevice.current.userInterfaceIdiom == .phone ? PD.tight : PD.overlayBottom)
                        .transition(.phoneFade)
                }
            }
            .animation(PM.standard, value: library.isImporting)
        }
        .alert(T("Не вдалося імпортувати"), isPresented: errorsShown) {
            Button(T("Закрити"), role: .cancel) {}
        } message: {
            Text(library.importErrors.joined(separator: "\n\n"))
        }
    }

    var palette = PhonePalette()

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls): Task { await library.importFiles(urls) }
        case .failure(let error): library.importErrors = [error.userMessage]
        }
    }

    private var collection: [Track] {
        var seen = Set<String>()
        let songs = music.liked + downloads.songs + music.playlists.flatMap(\.songs)
        return songs.filter { seen.insert($0.id).inserted }.map(\.track) + library.tracks
    }

    private var phoneLibrary: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if palette.dense {
                    ScrollView(.horizontal, showsIndicators: false) {
                        Group {
                            if #available(iOS 26.0, *), palette.glass {
                                GlassEffectContainer(spacing: 10) { HStack(spacing: 10) { categories } }
                            } else {
                                HStack(spacing: 10) { categories }
                            }
                        }.padding(.horizontal).padding(.vertical, 4)
                    }.scrollClipDisabled()
                } else {
                    VStack(spacing: 0) { categories }
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .phoneGlass(radius: PD.cardRadius).padding(.horizontal)
                }
                if palette.dense && !music.playlists.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), spacing: 16, alignment: .top)], spacing: 20) {
                        ForEach(music.playlists) { list in
                            NavigationLink {
                                UserPlaylistView(id: list.id).phoneBack().phoneSurface()
                            } label: {
                                // The count follows the name at once; a row's tiles are aligned by their tops.
                                VStack(alignment: .leading, spacing: 2) {
                                    Color.clear.aspectRatio(1, contentMode: .fit)
                                        .overlay { PlaylistCover(playlist: list) }
                                        .clipShape(RoundedRectangle(cornerRadius: PD.heroRadius))
                                        .padding(.bottom, 6)
                                    Text(list.name).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                                    Text(songCount(list.songs.count)).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        // An odd count left a hole beside the last tile (F35.7).
                        if music.playlists.count % 2 == 1 { newPlaylistTile }
                    }.padding(.horizontal)
                }
                HomeTrackShelf(title: T("Колекція"), tracks: Array(collection.prefix(24)))
            }.padding(.vertical, 10)
        }
        .buttonStyle(.plain)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                NavigationLink { SettingsView().phoneBack() } label: {
                    Label(T("Налаштування"), systemImage: "gearshape")
                }
            }
        }
    }

    private var newPlaylistTile: some View {
        Button { namingPlaylist = true } label: {
            VStack(alignment: .leading, spacing: 2) {
                RoundedRectangle(cornerRadius: PD.heroRadius)
                    .strokeBorder(Color.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .aspectRatio(1, contentMode: .fit)
                    .overlay { Image(systemName: "plus").font(.title).foregroundStyle(palette.tint) }
                    .padding(.bottom, 6)
                Text(T("Новий плейлист")).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
            }
        }
        .sheet(isPresented: $namingPlaylist) {
            NameSheet(title: T("Новий плейлист"), confirm: T("Створити")) { name, _ in music.createPlaylist(name) }.phoneSheet()
        }
    }

    @ViewBuilder private var categories: some View {
        category(T("Плейлисти"), "music.note.list", music.playlists.count) { PlaylistsView() }
        category(T("Вподобані"), "heart.fill", music.liked.count) { LikedSongsView() }
        category(T("Альбоми"), "square.stack.fill") { LibraryGroups(tracks: collection, albums: true) }
        category(T("Виконавці"), "music.mic") { LibraryGroups(tracks: collection, albums: false) }
        category(T("Завантажено"), "arrow.down.circle.fill", downloads.songs.count) { DownloadsView() }
        category(T("Історія"), "clock.fill") { HistoryView() }
        category(T("На цьому пристрої"), "iphone", library.tracks.count) {
            List {
                Section {
                    if library.tracks.isEmpty { emptyState { importingHere = true } }
                    importedTracks
                }.phoneRows()
            }.navigationTitle(T("На цьому пристрої")).phonePageTitle()
                .toolbar {
                    Button { importingHere = true } label: { Label(T("Додати музику"), systemImage: "plus") }
                        .disabled(library.isImporting)
                }
                // Presented from this screen: the Library root underneath is not on screen while this is open.
                .fileImporter(isPresented: $importingHere, allowedContentTypes: [.audio], allowsMultipleSelection: true,
                              onCompletion: handleImport)
                .overlay {
                    ZStack {
                        if library.isImporting {
                            PhoneToast(text: T("Імпорт…"), symbol: "square.and.arrow.down")
                                .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, UIDevice.current.userInterfaceIdiom == .phone ? PD.tight : PD.overlayBottom)
                                .transition(.phoneFade)
                        }
                    }
                    .animation(PM.standard, value: library.isImporting)
                }
        }
    }

    private func category<Destination: View>(_ title: String, _ icon: String, _ count: Int? = nil,
                                             @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink {
            destination().phoneSurface().phoneBack()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(palette.tint).frame(width: 26)
                Text(title).font(palette.dense ? .subheadline.bold() : .headline)
                if !palette.dense {
                    Spacer()
                    if let count { Text("\(count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary) }
                    Image(systemName: "chevron.forward").font(.caption.bold()).foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, palette.dense ? 14 : 2)
            .frame(minHeight: palette.dense || palette.compact ? 46 : 54)
            .modifier(LibraryChip(on: palette.dense))
            .contentShape(Rectangle())
        }
    }

    private var tabletLibrary: some View {
        List {
            Section {
                likedLink
                NavigationLink { PlaylistsView() } label: {
                    Label(T("Плейлисти"), systemImage: "music.note.list")
                }
                downloadsLink
                historyLink
                statisticsLink
                queueLink
            }.phoneRows()
            if library.tracks.isEmpty {
                Section {
                    emptyState { importing = true }
                }.phoneRows()
            }
            if !library.tracks.isEmpty {
                Section(T("Пісні")) { importedTracks }.phoneRows()
            }
        }
    }

    private var likedLink: some View {
        NavigationLink { LikedSongsView() } label: {
            Label(T("Вподобані"), systemImage: "heart.fill")
        }
    }

    private var downloadsLink: some View {
        NavigationLink { DownloadsView() } label: {
            Label(T("Завантажено"), systemImage: "arrow.down.circle.fill")
        }
    }

    private var historyLink: some View {
        NavigationLink { HistoryView() } label: {
            Label(T("Історія"), systemImage: "clock.fill")
        }
    }

    private var statisticsLink: some View {
        NavigationLink { StatsView().phoneBack() } label: {
            Label(T("Статистика"), systemImage: "chart.bar.fill")
        }
    }

    private var queueLink: some View {
        NavigationLink { QueueView().phoneSurface().phoneBack() } label: {
            Label(T("Черга"), systemImage: "list.bullet")
        }
    }

    private var importedTracks: some View {
        ForEach(Array(library.tracks.enumerated()), id: \.element.id) { i, track in
            TrackRow(track: track, isCurrent: player.current?.id == track.id)
                .contentShape(Rectangle())
                .onTapGesture { player.play(library.tracks, startAt: i) }
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { player.play(library.tracks, startAt: i) }
                .swipeActions(edge: .leading) {
                    Button(T("Відтворити наступним")) { player.playNext(track) }.tint(.indigo)
                    Button(T("Додати в чергу")) { player.enqueue(track) }.tint(.teal)
                }
                .swipeActions(edge: .trailing) {
                    Button(T("Видалити"), role: .destructive) {
                        player.forget(track)
                        library.delete(track)
                    }
                }
        }
    }

    private func emptyState(_ add: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(T("Медіатека порожня"), systemImage: "music.note.house")
                .font(.headline)
            Button(action: add) { Label(T("Додати музику"), systemImage: "plus.circle.fill") }
                .buttonStyle(.pmPrimary)
        }
        .padding(.vertical, 8)
    }

    private var errorsShown: Binding<Bool> {
        Binding(get: { !library.importErrors.isEmpty }, set: { shown in if !shown { library.importErrors = [] } })
    }
}

struct TrackRow: View {
    let track: Track
    let isCurrent: Bool
    var showsDuration = true
    /// The queue draws a moving wave over the playing song's cover.
    var playingMark = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var filter = RussianFilter.shared

    var body: some View {
        let hidden = filter.blocks(track)
        TrackColumns(title: track.displayTitle, subtitle: track.displayArtist,
                     duration: showsDuration ? LengthBook.shared.seconds(for: track) : nil,
                     isCurrent: isCurrent, emphasized: isCurrent) {
            CoverView(track: track, size: 48)
                .clipShape(RoundedRectangle(cornerRadius: PD.rowArtRadius, style: .continuous))
                .overlay {
                    if playingMark && isCurrent {
                        Image(systemName: "waveform").font(.body.weight(.bold)).foregroundStyle(.white)
                            .symbolEffect(.variableColor.iterative, isActive: NowPlayingMark.shared.isPlaying && !reduceMotion)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: PD.rowArtRadius, style: .continuous))
                    }
                }
        } marks: {
            if hidden {
                Image(systemName: "nosign").font(.caption2).foregroundStyle(.secondary)
                    .accessibilityLabel(T("Приховано фільтром"))
            }
        }
        .opacity(hidden ? 0.45 : 1)
        .accessibilityElement(children: .combine)
    }
}

private struct LibraryGroups: View {
    let tracks: [Track]
    let albums: Bool

    private struct Row: Identifiable {
        let id: String
        let title: String
        let browseID: String?
        let cover: Track
        let tracks: [Track]
    }

    private var rows: [Row] {
        guard albums else {
            return LibraryArtists.groups(tracks).compactMap { group in
                group.cover.map { Row(id: group.key, title: group.name, browseID: group.channel, cover: $0, tracks: group.tracks) }
            }
        }
        return Dictionary(grouping: tracks) { $0.albumID ?? $0.album ?? "" }.compactMap { key, items -> Row? in
            guard !key.isEmpty, let first = items.first else { return nil }
            return Row(id: key, title: first.album ?? "", browseID: first.albumID, cover: first, tracks: items)
        }
        .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    var body: some View {
        let rows = rows
        List {
            Section {
                if rows.isEmpty { PhoneEmptyState(T("Поки немає даних"), symbol: "music.note") }
                ForEach(rows) { row in
                    NavigationLink {
                        LibraryGroupPage(title: row.title, browseID: row.browseID, tracks: row.tracks)
                    } label: {
                        HStack(spacing: 14) {
                            CoverView(track: row.cover, size: 54)
                                .clipShape(RoundedRectangle(cornerRadius: albums ? 9 : 27))
                            VStack(alignment: .leading) {
                                Text(row.title).font(.headline)
                                Text(T("Пісень: {0}", row.tracks.count)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }.phoneRows()
        }.navigationTitle(albums ? T("Альбоми") : T("Виконавці")).phonePageTitle()
    }
}

/// The songs of one album or artist of the Library.
private struct LibraryGroupPage: View {
    let title: String
    let browseID: String?
    let tracks: [Track]
    @EnvironmentObject private var player: PlayerController

    var body: some View {
        List {
            Section {
                if let id = browseID {
                    NavigationLink { BrowsePageView(browseId: id).phoneSurface().phoneBack() } label: {
                        Label(title, systemImage: "music.note.house")
                    }
                }
                ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                    Button { player.play(tracks, startAt: index) } label: {
                        TrackRow(track: track, isCurrent: player.current?.id == track.id)
                    }.buttonStyle(.plain)
                }
            }.phoneRows()
        }.navigationTitle(title).phonePageTitle().phoneSurface().phoneBack()
    }
}

/// Library categories as Liquid Glass chips in the dense layout; rows otherwise.
private struct LibraryChip: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.phoneGlass(radius: PD.cardRadius, interactive: true) } else { content }
    }
}
