import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Own playlists

extension MusicLibrary {
    var likedPlaylist: UserPlaylist {
        UserPlaylist(id: "", name: T("Вподобані"), songs: liked, created: 0, modified: 0, addedAt: likedAt)
    }
}

struct PlaylistsView: View {
    @EnvironmentObject private var music: MusicLibrary
    @State private var naming = false
    @State private var importing = false
    @State private var query = ""
    @AppStorage("playlist.order") private var order = PlaylistOrder.updated
    @State private var deleting: UserPlaylist?
    @State private var backups = false

    var body: some View {
        let lists = order.sorted(music.playlists.filter { $0.matches(query) })
        let likes = music.likedPlaylist
        List {
            Section {
                HStack(spacing: 10) {
                    Button { naming = true } label: { Label(T("Створити"), systemImage: "plus").frame(maxWidth: .infinity) }
                        .phoneAction()
                    Button { importing = true } label: {
                        Label(T("Імпорт"), systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
                    }.phoneAction()
                }
                .font(.subheadline.bold())
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            }
            Section {
                if likes.matches(query) { link(likes) }
                ForEach(lists) { list in
                    link(list).swipeActions(allowsFullSwipe: false) {
                        Button(T("Видалити"), role: .destructive) { deleting = list }
                    }
                }
                if !likes.matches(query) && lists.isEmpty { PhoneEmptyState(T("Нічого не знайдено"), symbol: "magnifyingglass", message: query) }
            }.phoneRows()
        }
        // The search field already stands clear of the buttons: the list's own top margin doubled the gap (L2).
        .contentMargins(.top, PD.tight, for: .scrollContent)
        .navigationTitle(T("Плейлисти")).phonePageTitle()
        .scrollDismissesKeyboard(.interactively)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: T("Плейлист, пісня або виконавець"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker(T("Сортування"), selection: $order) {
                        ForEach(PlaylistOrder.allCases, id: \.self) { Text(T($0.rawValue)).tag($0) }
                    }
                    Divider()
                    Button { backups = true } label: { Label(T("Резервні копії"), systemImage: "externaldrive") }
                } label: { Image(systemName: "ellipsis") }
                .accessibilityLabel(T("Більше"))
            }
        }
        .navigationDestination(isPresented: $backups) { PhoneBackupView().phoneBack() }
        .modifier(PlaylistActionPresentation(naming: $naming, importing: $importing))
        .alert(T("Видалити плейлист?"), isPresented: Binding(get: { deleting != nil },
               set: { if !$0 { deleting = nil } }), presenting: deleting) { list in
            Button(T("Видалити"), role: .destructive) {
                music.deletePlaylist(list.id)
                try? PlaylistArt.save(nil, for: list.id)
            }
            Button(T("Скасувати"), role: .cancel) {}
        } message: { list in Text(list.name) }
    }

    private func link(_ list: UserPlaylist) -> some View {
        NavigationLink {
            UserPlaylistView(id: list.id.isEmpty ? nil : list.id).phoneSurface().phoneBack()
        } label: {
            HStack(spacing: 12) {
                PlaylistCover(playlist: list).frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text(list.name).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                    Text(T("Пісень: {0}", list.songs.count)).font(.caption).foregroundStyle(.secondary)
                    if list.modified > 0 {
                        Text(Date(timeIntervalSince1970: Double(list.modified) / 1000).formatted(
                            Date.FormatStyle(date: .long, time: .omitted)
                                .locale(Locale(identifier: I18n.current == "zh" ? "zh-Hans" : I18n.current))))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

struct PlaylistActionPresentation: ViewModifier {
    @EnvironmentObject private var music: MusicLibrary
    @Binding var naming: Bool
    @Binding var importing: Bool

    init(naming: Binding<Bool>, importing: Binding<Bool>) {
        _naming = naming
        _importing = importing
    }

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $naming) {
                NameSheet(title: T("Новий плейлист"), confirm: T("Створити")) { name, _ in music.createPlaylist(name) }.phoneSheet()
            }
            .sheet(isPresented: $importing) { ImportPlaylistSheet().phoneSheet() }
    }
}

struct UserPlaylistView: View {
    let id: String?
    @EnvironmentObject private var music: MusicLibrary
    private var player: PlayerController { PlayerController.shared! } // no state read here: not observed
    @EnvironmentObject private var downloads: Downloads
    @EnvironmentObject private var library: LibraryStore
    @State private var renaming = false
    @State private var query = ""
    @State private var offline = false
    /// Every song that plays without the network: downloads, the trip and the songs saved ahead.
    @State private var playable: Set<String>?
    @State private var order = PlaylistSongOrder.original
    @State private var editingCover = false
    @State private var editMode: EditMode = .inactive
    @State private var showArtwork = false
    @State private var exportedFile: BackupDocument?
    @State private var exporting = false
    @State private var exportFailed = false
    @State private var titleHidden = false
    @State private var searchHidden = false
    @State private var removed = RemovalStack()

    var body: some View {
        let playlist = id == nil ? music.likedPlaylist : id.flatMap(music.playlist)
        Group {
            if let playlist { content(playlist) }
            else { PhoneEmptyState(T("Плейлист недоступний"), symbol: "music.note.list") }
        }
        .navigationTitle(UIDevice.current.userInterfaceIdiom != .phone || titleHidden ? playlist?.name ?? "" : "")
        .scrollDismissesKeyboard(.interactively)
        .navigationBarTitleDisplayMode(.inline)
        .padSearch($query)
    }

    private final class RowCache {
        weak var library: MusicLibrary?
        var generation: UInt64?
        var id: String?
        var rows: [PlaylistRow] = []
        var keys: [String] = []
    }
    @State private var cache = RowCache()

    private func content(_ list: UserPlaylist) -> some View {
        let downloaded = downloads.songIDs
        let original = order == .original && query.isEmpty && !offline
        let movable = id != nil && original
        let songs: [Song]
        let rows: [PlaylistRow]
        let coverKeys: [String]
        if original {
            songs = list.songs
            if cache.library !== music || cache.generation != music.playlistGeneration || cache.id != id {
                cache.library = music
                cache.generation = music.playlistGeneration
                cache.id = id
                cache.rows = PlaylistRow.rows(songs)
                cache.keys = songs.prefix(200).map(\.id)
            }
            rows = cache.rows
            coverKeys = cache.keys
        } else {
            let indices = order.indices(list, query: query, offline: offline ? playable ?? downloaded : nil)
            songs = indices.map { list.songs[$0] }
            rows = PlaylistRow.rows(songs)
            coverKeys = songs.prefix(200).map(\.id)
        }
        return List {
            if UIDevice.current.userInterfaceIdiom == .phone {
                Section {
                    phoneHeader(list, songs: songs)
                        .listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
                }.listRowBackground(Color.clear)
            } else {
                Section {
                    header(list, songs: songs)
                }.phoneRows().listRowBackground(Color.clear)
            }
            Section {
                if songs.isEmpty {
                    if list.songs.isEmpty {
                        Text(id == nil ? T("Натисніть серце в плеєрі, щоб додати пісню сюди.")
                             : T("Щоб додати пісню, утримуйте її назву та виберіть «Додати до плейлиста»."))
                            .foregroundStyle(.secondary)
                    } else if offline && query.isEmpty {
                        PhoneEmptyState(T("Тут немає пісень, що грають без інтернету"), symbol: "wifi.slash")
                    } else { PhoneEmptyState(T("Немає збігів"), symbol: "magnifyingglass") }
                }
                ForEach(rows) { row in
                    Button {
                        if let start = PlaylistRow.index(of: row.id, in: songs) { player.playSongs(songs, startAt: start, from: id) }
                    } label: {
                        SongRow(song: row.song, marksDownload: true, factsKey: mapKey(row.song))
                            .animation(PM.quick, value: downloaded.contains(row.song.id))
                    }.buttonStyle(.plain).moveDisabled(!movable)
                    .swipeToRemove(T("Прибрати")) { remove(row) }
                }
                .onMove { from, to in
                    guard movable, let id else { return }
                    music.edit(id) { if $0.songs == list.songs { $0.songs.move(fromOffsets: from, toOffset: to) } }
                }
            } header: {
                // The phone has these in the header above.
                if UIDevice.current.userInterfaceIdiom != .phone { sortRow.textCase(nil) }
            }.phoneRows()
        }
        .listSectionSpacing(UIDevice.current.userInterfaceIdiom == .phone ? .custom(0) : .default)
        .pinnedSearch($query, shown: searchHidden && UIDevice.current.userInterfaceIdiom == .phone)
        .undoBar(count: removed.count, undo: restore, expired: { removed.clear() })
        .environment(\.editMode, $editMode)
        .onAppear { if UIDevice.current.userInterfaceIdiom == .phone { player.preheat(songs) } }
        .task(id: coverKeys) { await CoverWarmup.ahead(songs.prefix(200).map { YTParser.resize($0.thumbnail, 120) }) }
        // Looking for the files touches the disk: once per change, never in body.
        .task(id: "\(offline) \(downloads.songs.count) \(list.songs.count)") {
            guard offline else { playable = nil; return }
            let ids = list.songs.map(\.id)
            let found = await Task.detached(priority: .userInitiated) {
                Set(ids.filter { OfflineAudio.file($0) != nil })
            }.value
            if !Task.isCancelled { playable = found }
        }
        .toolbar {
            if editMode == .active { ToolbarItem(placement: .confirmationAction) { Button(T("Готово")) { editMode = .inactive } } }
            ToolbarItem(placement: .primaryAction) {
                Menu { actions(list) } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .sheet(isPresented: $renaming) {
            NameSheet(title: T("Редагувати плейлист"), confirm: T("Зберегти"), initial: list.name, details: list.description) { name, details in
                if let id { music.edit(id) { $0.name = name; $0.description = details } }
            }.phoneSheet()
        }
        .sheet(isPresented: $editingCover) { PlaylistArtPicker(playlist: list).phoneSheet() }
        .fileExporter(isPresented: $exporting, document: exportedFile, contentType: .json,
                      defaultFilename: "PrivacyMusic.pmplaylist.json") { result in
            exportedFile = nil
            if case .failure = result { exportFailed = true }
        }
        .alert(T("Не вдалося експортувати плейлист"), isPresented: $exportFailed) {
            Button(T("Закрити"), role: .cancel) {}
        }
        .fullScreenCover(isPresented: $showArtwork) {
            PhonePlayerArt(title: list.name, thumbnail: YTParser.resize(list.songs.first?.thumbnail, 544),
                           playlistID: list.id)
        }
    }

    /// What the song's map is saved under: the video id, or an imported file's path.
    private func mapKey(_ song: Song) -> String? {
        song.id.hasPrefix("local:") ? historyTrack(song, library: library)?.fileURL?.path : song.id
    }

    private func remove(_ row: PlaylistRow) {
        withAnimation(PM.standard) {
            if let id {
                music.edit(id, soon: true) { list in
                    guard let index = PlaylistRow.index(of: row.id, in: list.songs) else { return }
                    removed.push(list.songs[index], at: index)
                    list.songs.remove(at: index)
                }
            } else if let gone = music.unlike(row.song.id) {
                removed.push(gone.song, at: gone.index, likedAt: gone.likedAt)
            }
        }
    }

    private func restore() {
        let entries = removed.popAll()
        if let id {
            music.edit(id, soon: true) { RemovalStack.restore(entries, into: &$0.songs) }
        } else {
            for entry in entries { music.relike(entry.song, at: entry.index, likedAt: entry.likedAt) }
        }
    }

    private func phoneHeader(_ list: UserPlaylist, songs: [Song]) -> some View {
        var facts = [songCount(list.songs.count)]
        if list.seconds > 0 { facts.append(collectionLength(list.seconds)) }
        return CollectionHeader(title: list.name, meta: facts.joined(separator: " · "), note: list.description,
                                canPlay: !songs.isEmpty,
                                play: { player.playAll(songs, from: id) },
                                shuffle: { player.playAll(songs, shuffled: true, from: id) },
                                controls: AnyView(VStack(spacing: PD.gap) {
                                    sortRow
                                    CollectionSearchField(text: $query)
                                        .onGeometryChange(for: Bool.self) { $0.frame(in: .global).maxY < collectionBarBottom }
                                            action: { searchHidden = $0 }
                                }),
                                side: 0,
                                titleHidden: { titleHidden = $0 }) {
            coverButton(list)
        }
    }

    private var sortRow: some View {
        HStack {
            Menu {
                Picker(T("Сортування"), selection: $order) {
                    ForEach(PlaylistSongOrder.allCases, id: \.self) { Text(T($0.rawValue)).tag($0) }
                }
            } label: {
                HStack(spacing: PD.tight / 2) {
                    Text(T(order.rawValue)).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2)
                }
                .foregroundStyle(Color.primary).font(.subheadline.weight(.semibold))
                .frame(minHeight: PD.hit).contentShape(Rectangle())
            }
            .accessibilityLabel(T("Сортування"))
            Spacer(minLength: PD.tight)
            Button { offline.toggle() } label: {
                Label(T("Офлайн"), systemImage: offline ? "checkmark" : "arrow.down.circle")
                    .font(.subheadline)
            }
            .buttonStyle(PMCapsule(prominent: offline, small: true))
            .accessibilityAddTraits(offline ? .isSelected : [])
        }
    }

    private func created(_ list: UserPlaylist) -> String {
        T("Створено {0}", Date(timeIntervalSince1970: Double(list.created) / 1000)
            .formatted(Date.FormatStyle(date: .long, time: .omitted)
                .locale(Locale(identifier: I18n.current == "zh" ? "zh-Hans" : I18n.current))))
    }

    private func coverButton(_ list: UserPlaylist) -> some View {
        Button {
            if (list.id.isEmpty || list.songs.first?.thumbnail == nil) &&
                !FileManager.default.fileExists(atPath: PlaylistArt.file(list.id).path) { editingCover = true }
            else { showArtwork = true }
        } label: {
            PlaylistCover(playlist: list)
        }.buttonStyle(.plain).accessibilityLabel(T("Обкладинка"))
    }

    private func header(_ list: UserPlaylist, songs: [Song]) -> some View {
        VStack(spacing: 10) {
            Button {
                if (list.id.isEmpty || list.songs.first?.thumbnail == nil) &&
                    !FileManager.default.fileExists(atPath: PlaylistArt.file(list.id).path) { editingCover = true }
                else { showArtwork = true }
            } label: {
                PlaylistCover(playlist: list).frame(width: 220, height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: PD.heroRadius, style: .continuous)).shadow(radius: 7, y: 4)
            }.buttonStyle(.plain).accessibilityLabel(T("Обкладинка"))
            Text(list.name).font(.title2.bold())
            if !list.description.isEmpty { Text(list.description).font(.footnote).foregroundStyle(.secondary) }
            Text(T("Пісень: {0}", list.songs.count) + (list.seconds > 0 ? " · " + formatTime(list.seconds) : ""))
                .font(.subheadline).foregroundStyle(.secondary)
            if list.created > 0 {
                Text(T("Створено {0}", Date(timeIntervalSince1970: Double(list.created) / 1000)
                    .formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(Locale(identifier: I18n.current == "zh" ? "zh-Hans" : I18n.current))))).font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: PD.gap) {
                Button { player.playAll(songs, from: id) } label: {
                    Label(T("Відтворити"), systemImage: "play.fill")
                        .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
                }.phoneAction(prominent: true)
                Button { player.playAll(songs, shuffled: true, from: id) } label: {
                    Label(T("Перемішати"), systemImage: "shuffle")
                        .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
                }.phoneAction()
            }
            .padding(.horizontal, PD.margin - 4)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .disabled(songs.isEmpty)
        }.multilineTextAlignment(.center).frame(maxWidth: .infinity)
    }

    @ViewBuilder private func actions(_ p: UserPlaylist) -> some View {
        Button { editingCover = true } label: { Label(T("Змінити обкладинку"), systemImage: "photo") }
        if id != nil {
            Button { withAnimation(PM.standard) { editMode = editMode == .active ? .inactive : .active } } label: {
                Label(T("Редагувати"), systemImage: "arrow.up.arrow.down")
            }
            Button { renaming = true } label: {
                Label(T("Редагувати плейлист"), systemImage: "pencil")
            }
        }
        Button { downloads.download(p.songs) } label: { Label(T("Завантажити"), systemImage: "arrow.down.circle") }
            .disabled(p.songs.isEmpty)
        if let link = PlaylistShare.link(name: p.name, songs: p.songs) {
            ShareLink(item: link) { Label(T("Поділитися посиланням"), systemImage: "link") }
        }
        Button {
            let data = PlaylistShare.fileData(name: p.name, description: p.description, songs: p.songs)
            guard !data.isEmpty else { exportFailed = true; return }
            exportedFile = BackupDocument(data)
            exporting = true
        } label: {
            Label(T("Експорт плейлиста (.json)"), systemImage: "square.and.arrow.up")
        }.disabled(p.songs.isEmpty)
        ShareLink(item: PlaylistShare.asText(name: p.name, songs: p.songs)) { Label(T("Текстом"), systemImage: "text.alignleft") }
        if p.created > 0 {
            Divider()
            Button(created(p)) {}.disabled(true)
        }
    }
}

/// "Add to playlist" for one or more songs.
struct AddToPlaylistSheet: View {
    let songs: [Song]
    var palette = PhonePalette()
    @EnvironmentObject private var music: MusicLibrary
    @Environment(\.dismiss) private var dismiss
    @AppStorage("phone.heartTarget") private var heartTarget = ""
    @State private var name = ""
    @State private var naming = false
    @FocusState private var focused: Bool

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    /// The heart's playlist first, then the most recently changed.
    private var ordered: [UserPlaylist] {
        let lists = music.playlists.sorted { $0.modified > $1.modified }
        guard let heart = music.heartPlaylist(heartTarget) else { return lists }
        return lists.filter { $0.id == heart.id } + lists.filter { $0.id != heart.id }
    }

    var body: some View {
        PhoneCompactSheet(title: T("Додати до плейлиста")) {
            LazyVStack(spacing: PD.gap) {
                newPlaylist
                ForEach(ordered) { list in row(list) }
            }
        }
    }

    private var newPlaylist: some View {
        VStack(spacing: PD.tight) {
            Button {
                withAnimation(PM.standard) { naming.toggle() }
            } label: {
                HStack(spacing: PD.gap) {
                    Image(systemName: "plus").font(.title3.bold()).foregroundStyle(.white)
                        .frame(width: PD.rowArt, height: PD.rowArt)
                        .background(palette.tint, in: RoundedRectangle(cornerRadius: PD.rowArtRadius, style: .continuous))
                    Text(T("Новий плейлист")).font(.body.weight(.semibold)).foregroundStyle(palette.tint)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: PD.sheetRow - PD.gap)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if naming {
                HStack(spacing: PD.tight) {
                    TextField(T("Новий плейлист"), text: $name)
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit(create)
                        .frame(minHeight: PD.hit)
                    Button(T("Створити"), action: create)
                        .phoneAction(prominent: true)
                        .phoneReveal(!trimmed.isEmpty)
                }
                .onAppear { focused = true }
                .transition(.phoneFade)
            }
        }
        .padding(PD.gap)
        .phoneGlass(radius: PD.cardRadius)
    }

    private func create() {
        guard !trimmed.isEmpty else { return }
        music.createPlaylist(trimmed, songs: songs)
        dismiss()
    }

    private func row(_ list: UserPlaylist) -> some View {
        let ids = Set(list.songs.map(\.id))
        let added = !songs.isEmpty && songs.allSatisfy { ids.contains($0.id) }
        return Button { music.add(songs, to: list.id); dismiss() } label: {
            HStack(spacing: PD.gap) {
                PlaylistCover(playlist: list).frame(width: PD.rowArt, height: PD.rowArt)
                VStack(alignment: .leading, spacing: PD.tight / 2) {
                    Text(list.name).font(.body).lineLimit(1)
                    Text(T("Пісень: {0}", list.songs.count)).font(.footnote).foregroundStyle(palette.secondaryText)
                }
                Spacer(minLength: PD.tight)
                if added {
                    Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(palette.tint)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: PD.sheetRow - PD.gap)
            .padding(PD.gap / 2) // optical: 64-pt row around a 48-pt cover
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(added ? .isSelected : [])
        .phoneGlass(radius: PD.cardRadius)
    }
}

/// A shared playlist: paste its link, or open its file. Shown, then saved to the library.
struct ImportPlaylistSheet: View {
    @EnvironmentObject private var music: MusicLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var found: (name: String, description: String, songs: [Song])?
    @State private var working = false
    @State private var error: String?
    @State private var picking = false
    @State private var pending: (name: String, ids: [String])?

    var body: some View {
        NavigationStack {
            Form {
                if let f = found {
                    Section(f.name.isEmpty ? T("Плейлист від друга") : f.name) {
                        Text(T("Пісень: {0}", f.songs.count)).foregroundStyle(.secondary)
                        ForEach(Array(f.songs.prefix(8).enumerated()), id: \.offset) { _, s in
                            Text("\(s.artistText) — \(s.title)").lineLimit(1)
                        }
                    }.phoneRows()
                    Button(T("Зберегти в медіатеку")) {
                        music.createPlaylist(f.name.isEmpty ? T("Плейлист від друга") : f.name, songs: f.songs, description: f.description)
                        dismiss()
                    }
                } else {
                    Section {
                        TextField(T("Посилання на плейлист"), text: $text, axis: .vertical)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button(T("Відкрити")) { openLink() }.disabled(text.isEmpty || working)
                    } footer: {
                        Text(T("Посилання з Privacy Music (воно ж відкривається в YouTube) або посилання на плейлист YouTube Music."))
                    }.phoneRows()
                    Section {
                        Button(T("Вибрати файл плейлиста")) { picking = true }.disabled(working)
                        if let pending {
                            Button(T("Знайти в YouTube Music · {0}", pending.ids.count)) { resolve(pending) }
                                .disabled(working)
                        }
                    } footer: {
                        Text(T("Виберіть .pmplaylist.json або файл .m3u, .m3u8 чи .txt з HTTPS-посиланнями на пісні YouTube. Локальні шляхи пропускаються."))
                    }.phoneRows()
                    if working { PhoneLoading(rows: 2) }
                    if let error { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle(T("Імпортувати плейлист"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { SheetCloseButton { dismiss() } } }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.json, .data]) { result in
                do { load(try result.get()) }
                catch { self.error = error.userMessage }
            }
        }
    }

    private func load(_ url: URL) {
        working = true
        pending = nil
        error = nil
        Task {
            defer { working = false }
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let file = try FileHandle(forReadingFrom: url)
                    defer { try? file.close() }
                    let limit = 16 * 1024 * 1024
                    let data = try file.read(upToCount: limit + 1) ?? Data()
                    guard data.count <= limit else { throw CocoaError(.fileReadTooLarge) }
                    return data
                }.value
                if let list = PlaylistShare.parseFile(data), !list.songs.isEmpty {
                    found = list
                } else if ["m3u", "m3u8", "txt"].contains(url.pathExtension.lowercased()),
                          let text = String(data: data, encoding: .utf8) {
                    let ids = PlaylistText.videoIDs(text)
                    if ids.isEmpty { error = T("У файлі немає посилань на пісні YouTube") }
                    else { pending = (url.deletingPathExtension().lastPathComponent, ids) }
                } else {
                    error = T("Для копії медіатеки відкрийте «Резервні копії». Тут можна імпортувати один плейлист.")
                }
            } catch { self.error = error.userMessage }
        }
    }

    private func resolve(_ list: (name: String, ids: [String])) {
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                let songs = try await YTMusic.shared.songs(ids: list.ids)
                if songs.isEmpty { error = T("Не вдалося отримати пісні. Перевірте з'єднання.") }
                else { found = (list.name, "", songs) }
            } catch { self.error = error.userMessage }
        }
    }

    private func openLink() {
        error = nil; working = true
        let t = text
        if let shared = PlaylistShare.parseLink(t) { resolve(shared); return }
        Task {
            defer { working = false }
            do {
                if let list = t.firstMatch(#"[?&]list=([A-Za-z0-9_-]+)"#) {
                    let page = try await YTMusic.shared.browse("VL" + list)
                    let songs = try await YTMusic.shared.playlistSongs(list)
                    let all = songs.isEmpty ? page.songs : songs
                    if all.isEmpty { error = T("У плейлисті немає доступних пісень") }
                    else { found = (page.header?.title ?? "", page.header?.description ?? "", all) }
                } else {
                    error = T("Невідоме посилання")
                }
            } catch { self.error = error.userMessage }
        }
    }
}

// MARK: - Downloads, history

struct DownloadsView: View {
    @EnvironmentObject private var downloads: Downloads
    private var player: PlayerController { PlayerController.shared! } // no state read here: not observed
    /// Swiped away but not yet deleted: the file stays until the undo bar has gone.
    @State private var removing: [String] = []

    @State private var query = ""
    @State private var titleHidden = false
    @State private var searchHidden = false

    var body: some View {
        let songs = downloads.songs.filter { $0.matchesPlaylistQuery(query) && !removing.contains($0.id) }
        List {
            if UIDevice.current.userInterfaceIdiom == .phone && !downloads.songs.isEmpty {
                Section {
                    CollectionHeader(title: T("Завантажено"),
                                     meta: songCount(downloads.songs.count) + " · "
                                        + collectionLength(downloads.songs.reduce(0) { $0 + (LengthBook.shared.seconds(for: $1) ?? 0) }),
                                     canPlay: true,
                                     play: { player.playAll(downloads.songs) },
                                     shuffle: { player.playAll(downloads.songs, shuffled: true) },
                                     controls: AnyView(CollectionSearchField(text: $query)
                                        .onGeometryChange(for: Bool.self) { $0.frame(in: .global).maxY < collectionBarBottom }
                                            action: { searchHidden = $0 }),
                                     side: 0,
                                     titleHidden: { titleHidden = $0 }) {
                        RemoteImage(url: YTParser.resize(downloads.songs.first?.thumbnail, 544))
                    }
                    .listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
                }.listRowBackground(Color.clear)
            }
            if downloads.songs.isEmpty && downloads.progress.isEmpty {
                PhoneEmptyState(T("Немає завантажень"), symbol: "arrow.down.circle",
                                message: T("Завантажені пісні грають без інтернету. Завантажити можна з меню пісні або плейлиста."))
            }
            if !downloads.progress.isEmpty {
                Section(T("Завантажується")) {
                    ForEach(downloads.progress.sorted(by: { $0.key < $1.key }), id: \.key) { id, p in
                        HStack {
                            ProgressView(value: p) { Text(downloads.titles[id] ?? id).font(.subheadline).lineLimit(1) }
                            Button { downloads.cancel(id) } label: {
                                Image(systemName: "xmark.circle").frame(width: 44, height: 44)
                            }
                            .accessibilityLabel(T("Скасувати завантаження"))
                        }
                    }
                }.phoneRows()
            }
            Section {
                if songs.isEmpty && !query.isEmpty { PhoneEmptyState(T("Нічого не знайдено"), symbol: "magnifyingglass", message: query) }
                ForEach(Array(songs.enumerated()), id: \.element.id) { i, s in
                    Button { player.playSongs(songs, startAt: i) } label: { SongRow(song: s) }.buttonStyle(.plain)
                    .swipeToRemove(T("Прибрати")) { withAnimation(PM.standard) { removing.append(s.id) } }
                }
            } footer: {
                if !downloads.songs.isEmpty { Text(sizeText(downloads.bytesUsed)) }
            }.phoneRows()
        }
        .navigationTitle(UIDevice.current.userInterfaceIdiom != .phone || titleHidden || downloads.songs.isEmpty
                         ? T("Завантажено") : "")
        .phonePageTitle()
        .scrollDismissesKeyboard(.interactively)
        .listSectionSpacing(UIDevice.current.userInterfaceIdiom == .phone ? .custom(0) : .default)
        .pinnedSearch($query, shown: searchHidden && UIDevice.current.userInterfaceIdiom == .phone)
        .padSearch($query)
        .undoBar(count: removing.count, undo: { removing = [] }, expired: commit)
        .onDisappear(perform: commit)
        .coversAhead(songs)
    }

    private func commit() {
        let ids = removing
        for id in ids { downloads.remove(id) }
        removing = []
    }
}

@MainActor
func historyTrack(_ song: Song, library: LibraryStore) -> Track? {
    song.id.hasPrefix("local:") ? library.track(id: String(song.id.dropFirst(6))) : song.track
}

private struct HistoryEntry: Identifiable {
    let song: Song
    let track: Track
    var id: String { track.id }
}

struct HistoryView: View {
    @EnvironmentObject private var music: MusicLibrary
    @ObservedObject private var log = PlayLog.shared // redraws when a song is added to the log
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var library: LibraryStore
    @State private var confirm = false
    /// Swiped away but not yet removed: the plays are gone for good once removed, so the undo bar comes first.
    @State private var removing: [String] = []

    var body: some View {
        let current = PrivateSession.isOn() ? nil : log.current
        let entries = MusicLibrary.withCurrent(current, music.history).prefix(300).filter { !removing.contains($0.id) }.compactMap { song in
            historyTrack(song, library: library).map { HistoryEntry(song: song, track: $0) }
        }
        let tracks = entries.map(\.track)
        List {
            if music.statsUnavailable { StatsUnavailableRow() }
            else if tracks.isEmpty { PhoneEmptyState(T("Історія порожня"), symbol: "clock") }
            ForEach(Array(entries.enumerated()), id: \.element.id) { i, entry in
                Button { player.play(tracks, startAt: i) } label: {
                    TrackRow(track: entry.track, isCurrent: player.current?.id == entry.track.id)
                }.buttonStyle(.plain)
                .swipeToRemove(T("Видалити з історії")) { withAnimation(PM.standard) { removing.append(entry.song.id) } }
            }
        }
        .undoBar(count: removing.count, undo: { removing = [] }, expired: commit)
        .onDisappear(perform: commit)
        .navigationTitle(T("Історія")).phonePageTitle()
        .toolbar { if !music.plays.isEmpty || current != nil { Button(T("Очистити")) { confirm = true } } }
        .confirmationDialog(T("Очистити історію"), isPresented: $confirm, titleVisibility: .visible) {
            Button(T("Очистити"), role: .destructive) { music.clearHistory() }
            Button(T("Скасувати"), role: .cancel) {}
        }
    }

    private func commit() {
        let ids = removing
        for id in ids { music.removeFromHistory(id) }
        removing = []
    }
}

// MARK: - Lyrics

struct LyricsSheet: View {
    let track: Track
    @State private var lyrics: (text: String, source: String)?
    @State private var state = 0 // 0 loading, 1 none, 2 error

    var body: some View {
        NavigationStack {
            ScrollView {
                if let l = lyrics {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(l.text).font(.title3.weight(.semibold)).lineSpacing(6)
                        if !l.source.isEmpty { Text(l.source).font(.caption).foregroundStyle(.secondary) }
                    }
                    .padding(PD.margin)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .overlay {
                ZStack {
                    if lyrics == nil {
                        if state == 0 { PhoneLoading().transition(.phoneFade) }
                        else { PhoneEmptyState(state == 1 ? T("Тексту немає") : T("Не вдалося завантажити"), symbol: "text.quote").transition(.phoneFade) }
                    }
                }
                .animation(PM.standard, value: state)
            }
            .navigationTitle(track.displayTitle)
            .navigationBarTitleDisplayMode(.inline)
            .task {
                guard let id = track.videoId else { state = 1; return }
                do { lyrics = try await YTMusic.shared.lyrics(id); state = lyrics == nil ? 1 : 0 } catch { state = 2 }
            }
        }
    }
}

struct StatsUnavailableRow: View {
    @EnvironmentObject private var music: MusicLibrary
    @State private var confirm = false
    @State private var retryFailed = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(T("Статистика тимчасово недоступна, пробуємо ще раз…"), systemImage: "lock.fill")
            Button(T("Спробувати ще раз")) { retryFailed = !music.retryStats() }.font(.subheadline.bold())
            Button(T("Почати заново")) { confirm = true }.font(.subheadline.bold())
                .phoneReveal(retryFailed && music.canStartStatsOver)
        }
        .task { music.retryStats() }
        .confirmationDialog(T("Почати заново"), isPresented: $confirm) {
            Button(T("Почати заново"), role: .destructive) { music.startStatsOver() }
            Button(T("Скасувати"), role: .cancel) {}
        } message: { Text(T("Стара статистика залишиться у файлі на пристрої, нова почнеться з нуля.")) }
    }
}
