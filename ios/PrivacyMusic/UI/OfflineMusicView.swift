import SwiftUI

/// Settings → Offline music: what takes the space, and what to keep on the iPhone (whole playlists, single songs or
/// the next songs of the queue).
struct OfflineMusicView: View {
    private enum Source: Hashable { case playlists, albums, songs, queue }

    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var downloads: Downloads
    @ObservedObject private var cache = TripCache.shared
    @AppStorage("phone.offlineWifiOnly") private var wifiOnly = true
    @AppStorage(StreamQuality.downloadKey) private var quality = ""
    @AppStorage(StreamQuality.saverKey) private var dataSaver = false
    var palette = PhonePalette()

    @State private var source = Source.playlists
    @State private var query = ""
    @State private var marked = Set<String>()
    @State private var count = 10.0
    @State private var chosen: Set<String>?
    @State private var done = false
    @State private var fetching: String?
    @State private var error: String?
    @State private var low = false

    var body: some View {
        ScrollView {
            VStack(spacing: PD.gap) {
                if low { freeSpaceLink(T("Мало місця — звільнити")).phoneGlass(radius: PD.cardRadius) }
                StorageSection()
                settings
                Picker(T("Що завантажити"), selection: $source) {
                    Text(T("Плейлисти")).tag(Source.playlists)
                    Text(T("Альбоми")).tag(Source.albums)
                    Text(T("Пісні")).tag(Source.songs)
                    Text(T("Черга")).tag(Source.queue)
                }
                .pickerStyle(.segmented)
                .padding(.vertical, PD.tight)
                switch source {
                case .playlists: playlists
                case .albums: albumPicker
                case .songs: songPicker
                case .queue: queuePicker
                }
                if !downloads.progress.isEmpty { progress }
                if !downloads.failedSongs.isEmpty { failures }
            }
            .padding(.horizontal, PD.margin)
            .padding(.vertical, PD.gap)
        }
        .contentMargins(.bottom, PD.section, for: .scrollContent)
        .phoneSurface()
        .phoneChoiceHost()
        .navigationTitle(T("Офлайн-музика"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            let free = await Task.detached(priority: .utility) { Downloads.freeBytes() }.value
            // 0 means the system did not answer.
            low = free > 0 && free < FreeSpace.lowBytes
        }
    }

    private func freeSpaceLink(_ title: String) -> some View {
        NavigationLink { FreeSpaceView().phoneBack() } label: {
            LabeledContent(title) { Image(systemName: "chevron.forward").font(.footnote.bold()).foregroundStyle(.secondary) }
                .frame(minHeight: PD.hit).padding(.horizontal, low ? PD.margin - PD.gap / 3 : 0)
        }
        .buttonStyle(.plain)
    }

    // MARK: playlists

    private var playlists: some View {
        let saved = Set(downloads.songs.map(\.id))
        return card {
            playlistRow(Downloads.likedID, T("Вподобані пісні"), saved: saved)
            ForEach(music.playlists) { list in
                playlistRow(list.id, list.name, saved: saved)
            }
        }
    }

    private func playlistRow(_ id: String, _ title: String, saved: Set<String>) -> some View {
        let songs = Downloads.songs(of: id, in: music)
        return HStack(spacing: PD.gap) {
            RemoteImage(url: YTParser.resize(songs.first?.thumbnail, 240))
                .frame(width: PD.rowArt, height: PD.rowArt)
                .clipShape(RoundedRectangle(cornerRadius: PD.rowArtRadius))
            VStack(alignment: .leading, spacing: PD.tight / 2) {
                Text(title).lineLimit(1)
                Text(T("{0} з {1} завантажено", songs.filter { saved.contains($0.id) }.count, songs.count))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: PD.tight)
            Toggle(T("Тримати офлайн"), isOn: Binding(get: { downloads.offlinePlaylists.contains(id) },
                                                      set: { downloads.setOffline(id, $0, music: music) }))
                .labelsHidden()
                .tint(palette.switchTint)
                .accessibilityLabel(T("Тримати офлайн") + ", " + title)
        }
        .frame(minHeight: PD.hit)
    }

    // MARK: albums

    /// Every song the library knows (liked, playlists, listened), each once.
    private var librarySongs: [Song] {
        var lists = [music.liked] + music.playlists.map(\.songs)
        lists.append(music.history)
        let usable = lists.map { $0.filter { Downloads.validID($0.id) && !$0.isVideo } }
        return Downloads.missing(usable, known: [], room: .max)
    }

    private struct Album: Identifiable {
        let id: String
        let name: String
        let songs: [Song]
    }

    private var albums: [Album] {
        let groups = Dictionary(grouping: librarySongs) { $0.album?.id ?? $0.album?.name ?? "" }
        return groups.compactMap { key, songs -> Album? in
            guard !key.isEmpty, let name = songs.first?.album?.name else { return nil }
            return Album(id: key, name: name, songs: songs)
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var albumPicker: some View {
        let saved = Set(downloads.songs.map(\.id))
        let shown = albums.filter { album in query.isEmpty || album.name.localizedStandardContains(query)
            || album.songs.contains { $0.matchesPlaylistQuery(query) } }
        return card(glass: false) {
            searchField
            if shown.isEmpty {
                Text(T("Поки немає даних")).font(.footnote).foregroundStyle(.secondary).transition(.phoneFade)
            }
            LazyVStack(spacing: PD.tight) {
                ForEach(shown) { album in albumRow(album, saved: saved) }
            }
        }
    }

    private func albumRow(_ album: Album, saved: Set<String>) -> some View {
        let missing = album.songs.filter { !saved.contains($0.id) && downloads.progress[$0.id] == nil }
        let ready = album.songs.filter { saved.contains($0.id) }.count
        return HStack(spacing: PD.gap) {
            RemoteImage(url: YTParser.resize(album.songs.first?.thumbnail, 240))
                .frame(width: PD.rowArt, height: PD.rowArt)
                .clipShape(RoundedRectangle(cornerRadius: PD.rowArtRadius))
            VStack(alignment: .leading, spacing: PD.tight / 2) {
                Text(album.name).lineLimit(1)
                Text(T("{0} з {1} завантажено", ready, album.songs.count)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: PD.tight)
            Button { Task { await downloadWhole(album) } } label: {
                Image(systemName: ready == album.songs.count ? "checkmark.circle.fill" : "arrow.down.circle")
                    .font(.title2).frame(width: PD.hit, height: PD.hit)
            }
            .buttonStyle(.plain)
            .foregroundStyle(palette.tint)
            .disabled(blocked || fetching != nil)
            .accessibilityLabel(T("Завантажити") + ", " + album.name)
        }
        .frame(minHeight: PD.hit)
    }

    /// The whole album from YouTube Music, not only the songs the library knows; those when it cannot be had.
    private func downloadWhole(_ album: Album) async {
        fetching = album.id
        defer { fetching = nil }
        var songs: [Song] = []
        if album.id.hasPrefix("MPRE"), let page = try? await YTMusic.shared.browse(album.id),
           let playlist = page.header?.playlistId {
            songs = (try? await YTMusic.shared.playlistSongs(playlist)) ?? []
        }
        downloads.download(songs.isEmpty ? album.songs : songs)
    }

    // MARK: single songs

    /// Downloading from this screen respects "Wi‑Fi only".
    private var blocked: Bool { PhonePolicy.offline || (wifiOnly && !PhoneResources.shared.unmetered) }

    private var searchField: some View {
        VStack(alignment: .leading, spacing: PD.tight) {
            CollectionSearchField(text: $query)
            if blocked && !PhonePolicy.offline {
                Text(T("Лише через Wi‑Fi")).font(.caption).foregroundStyle(.secondary).transition(.phoneFade)
            }
        }
    }

    /// Library songs that are not on the iPhone yet.
    private var candidates: [Song] {
        let known = Set(downloads.songs.map(\.id)).union(downloads.progress.keys)
        return librarySongs.filter { !known.contains($0.id) }
    }

    private var songPicker: some View {
        let all = candidates
        let shown = all.filter { $0.matchesPlaylistQuery(query) }
        let selected = all.filter { marked.contains($0.id) }
        let megabytes = Self.megabytes(selected.map { LengthBook.shared.seconds(for: $0) })
        return card(glass: false) {
            searchField
            Button {
                downloads.download(selected)
                marked = []
            } label: {
                // Always drawn: a hidden button left a hole between the search field and the first song.
                Text(selected.isEmpty ? T("Завантажити") : T("Завантажити {0} · {1} МБ", selected.count, megabytes))
                    .contentTransition(.numericText())
                    .font(.headline).frame(maxWidth: .infinity)
            }
            .phoneAction(prominent: true)
            .disabled(selected.isEmpty || blocked)
            if shown.isEmpty {
                Text(T("Нічого не знайдено")).font(.footnote).foregroundStyle(.secondary).transition(.phoneFade)
            }
            LazyVStack(spacing: PD.tight) {
                ForEach(shown) { song in
                    let on = marked.contains(song.id)
                    Button {
                        if on { marked.remove(song.id) } else { marked.insert(song.id) }
                    } label: {
                        HStack(spacing: PD.gap) {
                            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                .font(.title3).foregroundStyle(on ? palette.tint : Color.secondary)
                            SongRow(song: song)
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    // MARK: the queue

    private var upcoming: [Track] {
        var seen = Set<String>()
        let rest = player.queue.dropFirst(player.index).filter { track in
            guard let id = track.videoId, PlaylistShare.isID(id) else { return false }
            return seen.insert(id).inserted
        }
        return Array(rest.prefix(TripCache.maxSongs))
    }

    private var selection: [Track] {
        if let chosen { return upcoming.filter { chosen.contains($0.id) } }
        return Array(upcoming.prefix(Int(count)))
    }

    /// ≈128 kbit/s AAC; 3.5 min when YouTube did not give a length.
    private static func megabytes(_ durations: [Double?]) -> Int {
        Int((durations.reduce(0) { $0 + ($1 ?? 210) } * 16_000 / 1_000_000).rounded())
    }

    private var queuePicker: some View {
        card {
            Text(T("Пісень із черги: {0}", Int(count))).font(.headline)
            Slider(value: $count, in: 5...Double(TripCache.maxSongs), step: 1)
                .accessibilityLabel(T("Пісень із черги: {0}", Int(count)))
                .onChange(of: count) { _, _ in chosen = nil }
            NavigationLink {
                TripPicker(songs: upcoming, chosen: Binding(get: { chosen ?? Set(upcoming.prefix(Int(count)).map(\.id)) },
                                                            set: { chosen = $0 })).phoneBack()
            } label: {
                LabeledContent(T("Вибрати"), value: T("Вибрано: {0}", selection.count)).frame(minHeight: PD.hit)
            }.disabled(upcoming.isEmpty)
            Text(T("Пісень: {0}", selection.count) + " • " + T("{0} МБ", Self.megabytes(selection.map { LengthBook.shared.seconds(for: $0) })))
                .font(.footnote).foregroundStyle(.secondary)
                .contentTransition(.numericText())
                .animation(PM.quick, value: selection.count)
                .phoneReveal(!selection.isEmpty)
            ZStack {
            if cache.busy {
                Button(T("Зупинити"), role: .cancel) { cache.cancel() }.frame(minHeight: PD.hit).transition(.phoneFade)
            } else {
                Button {
                    cache.prepare(selection, count: selection.count)
                    done = false
                } label: {
                    Label(cache.failed ? T("Спробувати ще раз") : T("Підготувати в дорогу"),
                          systemImage: cache.failed ? "arrow.clockwise" : "suitcase.fill")
                        .font(.headline).frame(maxWidth: .infinity)
                }
                .phoneAction(prominent: true)
                .disabled(PhonePolicy.offline || selection.isEmpty)
                .transition(.phoneFade)
            }
            }
            .animation(PM.standard, value: cache.busy)
            if !cache.message.isEmpty && !done { Text(cache.message).font(.footnote) }
            Text(T("Від поточної пісні, до 400 МБ. Використовує інтернет. iOS може звільнити цей кеш. Для тривалого зберігання виберіть «Завантажити»."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: progress and settings

    private var progress: some View {
        card {
            Text(T("Завантажується")).font(.headline)
            ForEach(downloads.progress.sorted(by: { $0.key < $1.key }).prefix(20), id: \.key) { id, value in
                HStack(spacing: PD.gap) {
                    ProgressView(value: min(1, value)) {
                        HStack {
                            Text(downloads.titles[id] ?? id).font(.subheadline).lineLimit(1)
                            Spacer(minLength: PD.tight)
                            Text("\(Int(min(1, value) * 100))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    Button { downloads.cancel(id) } label: {
                        Image(systemName: "xmark.circle").frame(width: PD.hit, height: PD.hit)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(T("Скасувати завантаження"))
                }
            }
        }
    }

    private var failures: some View {
        card {
            Text(T("Не вдалося завантажити")).font(.headline)
            ForEach(downloads.failedSongs.prefix(5)) { song in
                Text(song.title).font(.subheadline).lineLimit(1).foregroundStyle(.secondary)
            }
            Button { downloads.download(downloads.failedSongs) } label: {
                Label(T("Спробувати ще раз"), systemImage: "arrow.clockwise").frame(minHeight: PD.hit)
            }.disabled(blocked)
        }
    }

    private func captioned(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { // optical: name and explanation
            Text(title)
            Text(subtitle).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var settings: some View {
        card {
            Toggle(T("Завантажувати вподобані"), isOn: Binding(
                get: { downloads.offlinePlaylists.contains(Downloads.likedID) },
                set: { downloads.setOffline(Downloads.likedID, $0, music: music) }))
                .tint(palette.switchTint).frame(minHeight: PD.hit)
            // Songs tapped by hand are downloaded on any network; this is about the ones kept offline by themselves.
            Toggle(isOn: Binding(get: { !wifiOnly }, set: { wifiOnly = !$0; downloads.syncOffline(music) })) {
                captioned(T("Завантажувати через мобільну мережу"), T("Вимкнено: вподобані й плейлисти чекають на Wi‑Fi"))
            }.tint(palette.switchTint).frame(minHeight: PD.hit)
            Toggle(isOn: $dataSaver) {
                captioned(T("Економити мобільні дані"), T("У мобільній мережі: економна якість, малі обкладинки, без підвантаження наперед і без автозавантажень"))
            }.tint(palette.switchTint).frame(minHeight: PD.hit)
                .onChange(of: dataSaver) { _, _ in
                    player.clearPreloading()
                    downloads.syncOffline(music)
                }
            HStack {
                Text(T("Якість завантажень"))
                Spacer(minLength: PD.gap)
                PhoneChoice(title: T("Якість завантажень"), selection: Binding(
                    get: { quality.isEmpty ? StreamQuality.value(StreamQuality.downloadKey) : quality },
                    set: { quality = $0 }),
                            options: [PhoneOption("auto", T("Авто")), PhoneOption("high", T("Висока")),
                                      PhoneOption("low", T("Економна"))])
            }.frame(minHeight: PD.hit)
            NavigationLink { DownloadsView().phoneSurface().phoneBack() } label: {
                LabeledContent(T("Завантажено"), value: "\(downloads.songs.count)").frame(minHeight: PD.hit)
            }
            NavigationLink { FreeSpaceView().phoneBack() } label: {
                LabeledContent(T("Звільнити місце")) { EmptyView() }.frame(minHeight: PD.hit)
            }
        }
    }

    @ViewBuilder private func card<Content: View>(glass: Bool = true, @ViewBuilder content: () -> Content) -> some View {
        let stack = VStack(alignment: .leading, spacing: PD.gap) { content() }
            .padding(PD.margin - PD.gap / 3)
            .frame(maxWidth: .infinity, alignment: .leading)
        // A very long list is drawn as a plain card: glass over thousands of points of height is costly.
        if glass { stack.phoneGlass(radius: PD.cardRadius) }
        else { stack.background { PhoneCardFill(palette: palette) } }
    }
}
