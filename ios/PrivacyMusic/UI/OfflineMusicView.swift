import SwiftUI

/// Settings → Offline music: what takes the space, and what to keep on the iPhone (whole playlists, single songs or
/// the next songs of the queue).
struct OfflineMusicView: View {
    private enum Source: Hashable { case playlists, songs, queue }

    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var downloads: Downloads
    @ObservedObject private var cache = TripCache.shared
    @AppStorage("phone.offlineWifiOnly") private var wifiOnly = true
    @AppStorage("phone.quality") private var quality = "auto"
    var palette = PhonePalette()

    @State private var source = Source.playlists
    @State private var query = ""
    @State private var marked = Set<String>()
    @State private var count = 10.0
    @State private var chosen: Set<String>?
    @State private var bytes = 0
    @State private var usage = (downloads: 0, trip: 0, cache: 0, free: 0)
    @State private var clearing = false
    @State private var done = false
    @State private var confirm = false
    @State private var error: String?
    private static let directories = [Storage.imageCache, Storage.playerJSCache, TripCache.directory, AheadCache.directory]

    var body: some View {
        ScrollView {
            VStack(spacing: PD.gap) {
                storage
                Picker(T("Що завантажити"), selection: $source) {
                    Text(T("Плейлисти")).tag(Source.playlists)
                    Text(T("Пісні")).tag(Source.songs)
                    Text(T("Черга")).tag(Source.queue)
                }
                .pickerStyle(.segmented)
                .padding(.vertical, PD.tight)
                switch source {
                case .playlists: playlists
                case .songs: songPicker
                case .queue: queuePicker
                }
                if !downloads.progress.isEmpty { progress }
                settings
            }
            .padding(.horizontal, PD.margin)
            .padding(.vertical, PD.gap)
        }
        .phoneSurface()
        .navigationTitle(T("Офлайн-музика"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(cache.busy)|\(downloads.songs.count)") { await refresh() }
        .confirmationDialog(T("Очистити кеш"), isPresented: $confirm, titleVisibility: .visible) {
            Button(T("Очистити"), role: .destructive) { Task { await purge() } }
        }
    }

    // MARK: storage

    private var storage: some View {
        card {
            StorageBar(downloads: usage.downloads, trip: usage.trip, cache: usage.cache, free: usage.free)
            LabeledContent(T("Обкладинки й тимчасові файли"),
                           value: ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
                .font(.footnote)
            Button(role: .destructive) { confirm = true } label: {
                HStack {
                    Label(done ? T("Кеш очищено") : T("Очистити кеш"), systemImage: done ? "checkmark.circle.fill" : "trash")
                    Spacer()
                    if clearing { ProgressView() }
                }.frame(minHeight: PD.hit)
            }.disabled(cache.busy || clearing)
            if let error { Text(error).font(.footnote) }
            Text(T("Завантаження, власні обкладинки, плейлисти й історія залишаться."))
                .font(.caption).foregroundStyle(.secondary)
        }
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
                .accessibilityLabel(T("Тримати офлайн") + ", " + title)
        }
        .frame(minHeight: PD.hit)
    }

    // MARK: single songs

    /// Liked songs and the songs of the playlists that are not on the iPhone yet.
    private var candidates: [Song] {
        let lists = [music.liked] + music.playlists.map(\.songs)
        let usable = lists.map { $0.filter { Downloads.validID($0.id) && !$0.isVideo } }
        return Downloads.missing(usable, known: Set(downloads.songs.map(\.id)).union(downloads.progress.keys), room: .max)
    }

    private var songPicker: some View {
        let all = candidates
        let shown = all.filter { $0.matchesPlaylistQuery(query) }
        let selected = all.filter { marked.contains($0.id) }
        let megabytes = Self.megabytes(selected.map { $0.duration.map(Double.init) })
        let blocked = PhonePolicy.offline || (wifiOnly && !PhoneResources.shared.unmetered)
        return card(glass: false) {
            TextField(phoneText("Пісня, виконавець або альбом", "Song, artist or album"), text: $query)
                .textFieldStyle(.roundedBorder).autocorrectionDisabled()
            Button {
                downloads.download(selected)
                marked = []
            } label: {
                Text(T("Завантажити {0} · {1} МБ", selected.count, megabytes))
                    .font(.headline).frame(maxWidth: .infinity)
            }
            .phoneAction(prominent: true)
            .disabled(selected.isEmpty || blocked)
            if wifiOnly && blocked && !PhonePolicy.offline {
                Text(T("Лише через Wi‑Fi")).font(.caption).foregroundStyle(.secondary)
            }
            if shown.isEmpty {
                Text(T("Нічого не знайдено")).font(.footnote).foregroundStyle(.secondary)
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
            if !selection.isEmpty {
                Text(T("{0} пісень • {1} МБ", selection.count, Self.megabytes(selection.map(\.duration))))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if cache.busy {
                Button(T("Зупинити"), role: .cancel) { cache.cancel() }.frame(minHeight: PD.hit)
            } else {
                Button {
                    cache.prepare(selection, count: selection.count)
                    done = false
                } label: {
                    Label(T("Підготувати в дорогу"), systemImage: "suitcase.fill").font(.headline).frame(maxWidth: .infinity)
                }
                .phoneAction(prominent: true)
                .disabled(PhonePolicy.offline || clearing || selection.isEmpty)
            }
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

    private var settings: some View {
        card {
            Toggle(T("Лише через Wi‑Fi"), isOn: $wifiOnly).frame(minHeight: PD.hit)
                .onChange(of: wifiOnly) { _, _ in downloads.syncOffline(music) }
            Picker(T("Якість звуку"), selection: $quality) {
                Text(T("Авто")).tag("auto")
                Text(T("Висока")).tag("high")
                Text(T("Економна")).tag("low")
            }.frame(minHeight: PD.hit)
            NavigationLink { DownloadsView().phoneSurface().phoneBack() } label: {
                LabeledContent(T("Завантажено"), value: "\(downloads.songs.count)").frame(minHeight: PD.hit)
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

    // MARK: cache

    private func refresh() async {
        let folders = Self.directories
        let result = await Task.detached(priority: .utility) { () -> (Int, Int, Int, Int, Int) in
            let all = folders.reduce(0) { $0 + TripCache.bytes($1) }
            let trip = TripCache.bytes(TripCache.directory)
            let downloads = TripCache.bytes(Storage.downloads)
            let free = Int(Downloads.freeBytes())
            return (all, downloads, trip, all - trip, free)
        }.value
        bytes = result.0
        usage = (downloads: result.1, trip: result.2, cache: result.3, free: result.4)
    }

    private func purge() async {
        clearing = true
        error = nil
        done = false
        player.clearPreloading()
        AheadCache.shared.cancel()
        await ImageCache.shared.clear()
        await StreamResolver.shared.clear()
        let folders = Self.directories
        do {
            try await Task.detached(priority: .utility) {
                let fm = FileManager.default
                for folder in folders where fm.fileExists(atPath: folder.path) {
                    for file in try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
                        try fm.removeItem(at: file)
                    }
                }
            }.value
            withAnimation(.easeOut(duration: 0.2)) { done = true }
        } catch { self.error = error.userMessage }
        await refresh()
        clearing = false
    }
}
