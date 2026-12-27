import SwiftUI

/// Settings → Offline music, top: where the space goes, as a ring and rows; what to clear; the cache rules (SG).
struct StorageSection: View {
    var palette = PhonePalette()
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var downloads: Downloads
    @ObservedObject private var cache = TripCache.shared
    @AppStorage(CacheSettings.limitKey) private var limit = 430
    @AppStorage(CacheSettings.autoKey) private var autoDays = 0
    /// The sizes of the last measurement: the next visit starts from them, not from zeros (L4).
    @MainActor private static var last: [StorageCategory: Int] = [:]
    @State private var sizes: [StorageCategory: Int] = [:]
    @State private var free = 0
    @State private var measured = false
    @State private var chosen = StorageCategory.preselected
    @State private var clearing = false
    @State private var done = false
    @State private var confirm = false
    @State private var error: String?

    private func color(_ category: StorageCategory) -> Color {
        switch category {
        case .downloads: return palette.tint
        case .trip: return .orange
        case .audio: return .teal
        case .covers: return .indigo
        case .temporary: return .gray
        }
    }

    private var total: Int { sizes.values.reduce(0, +) }
    private var selectedBytes: Int { chosen.reduce(0) { $0 + (sizes[$1] ?? 0) } }

    var body: some View {
        VStack(spacing: PD.gap) {
            card {
                ring
                    .frame(width: 176, height: 176)
                    .frame(maxWidth: .infinity)
                if free > 0 {
                    Text(T("Вільно на iPhone: {0}", sizeText(Int64(free))))
                        .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
                VStack(spacing: 0) {
                    ForEach(StorageCategory.allCases) { row($0) }
                }
                // Nothing to clear: no empty place for the button either (L2).
                if done || selectedBytes > 0 { ZStack {
                    if done {
                        Text(T("Кеш очищено")).font(.headline).frame(minHeight: PD.action).transition(.phoneFade)
                    } else {
                        Button {
                            if chosen.contains(.downloads) || chosen.contains(.trip) { confirm = true }
                            else { Task { await purge() } }
                        } label: {
                            Text(T("Очистити") + " · " + sizeText(Int64(selectedBytes)))
                                .font(.headline).frame(maxWidth: .infinity)
                        }
                        .phoneAction(prominent: true)
                        .disabled(clearing || cache.busy)
                        .transition(.phoneFade)
                    }
                }
                .animation(PM.standard, value: done) }
                if let error { Text(error).font(.footnote) }
            }
            card {
                HStack {
                    Text(T("Кеш")).font(.headline)
                    InfoTip(title: T("Кеш"), text: T("Кеш — пісні наперед, обкладинки й тимчасові файли. Завантажені пісні й «У дорогу» автоочищення ніколи не видаляє. Якщо на iPhone закінчується місце, iOS може сама звільнити кеш — це нормально, музика завантажиться знову."))
                    Spacer()
                }
                LoadAheadRow()
                PhoneChoiceRow(title: T("Ліміт кешу"), selection: $limit,
                               options: CacheSettings.choices.map { ($0, Self.limitName($0)) })
                PhoneChoiceRow(title: T("Очищати автоматично"), selection: $autoDays,
                               options: [(0, T("Ніколи")), (7, T("Раз на тиждень")), (30, T("Раз на місяць"))])
                    .onChange(of: autoDays) { _, _ in UserDefaults.standard.set(Date(), forKey: CacheSettings.stampKey) }
            }
        }
        .onAppear {
            guard !measured, !Self.last.isEmpty else { return }
            sizes = Self.last
            measured = true
        }
        .task(id: "\(cache.busy)|\(downloads.songs.count)") { await refresh() }
        .confirmationDialog(T("Видалити всі завантаження?"), isPresented: $confirm, titleVisibility: .visible) {
            Button(T("Очистити"), role: .destructive) { Task { await purge() } }
        } message: { Text(T("Пісні зникнуть з iPhone, але залишаться в медіатеці.")) }
    }

    static func limitName(_ value: Int) -> String {
        if value == 0 { return T("Без ліміту") }
        return sizeText(Int64(value) * 1_000_000)
    }

    private var ring: some View {
        let shares = StorageCategory.allCases.map { Double(sizes[$0] ?? 0) }
        let slices = StorageRing.slices(shares)
        return ZStack {
            if slices.allSatisfy({ $0.to <= $0.from }) {
                Circle().stroke(Color.gray.opacity(0.25), lineWidth: 18)
            }
            ForEach(Array(StorageCategory.allCases.enumerated()), id: \.element) { i, category in
                Circle().trim(from: slices[i].from, to: slices[i].to)
                    .stroke(color(category), style: StrokeStyle(lineWidth: 18, lineCap: .butt))
                    .opacity(chosen.contains(category) ? 1 : 0.25)
                    .rotationEffect(.degrees(-90))
            }
            VStack(spacing: 2) {
                if measured {
                    Text(sizeText(Int64(total))).font(.title.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
                        .contentTransition(.numericText())
                } else {
                    ProgressView()
                }
                Text(T("Сховище")).font(.footnote).foregroundStyle(palette.secondaryText)
            }
            .padding(PD.margin)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
        .padding(9)
        .opacity(measured ? 1 : 0.4)
        .animation(PM.standard, value: sizes)
        .animation(PM.standard, value: chosen)
        .accessibilityElement(children: .combine)
    }

    private func row(_ category: StorageCategory) -> some View {
        let on = chosen.contains(category)
        let size = sizes[category] ?? 0
        return HStack(spacing: PD.tight) {
            Button {
                if on { chosen.remove(category) } else { chosen.insert(category) }
                done = false
            } label: {
                HStack(spacing: PD.tight) {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(color(category))
                    // The share sits under the name, so the name has the whole width (F7.3).
                    VStack(alignment: .leading, spacing: 2) {
                        Text(category.title).lineLimit(1).minimumScaleFactor(0.75)
                        // "0%" says nothing. The row is 56 pt either way, and a name alone stands in its middle.
                        if total > 0, size > 0 {
                            Text(verbatim: "\(size * 100 / total)%").font(.footnote).foregroundStyle(palette.secondaryText)
                        }
                    }
                    Spacer(minLength: PD.tight)
                    if measured {
                        Text(sizeText(Int64(size))).font(.body.monospacedDigit()).lineLimit(1).fixedSize().contentTransition(.numericText())
                    } else {
                        ProgressView()
                    }
                }
                .frame(minHeight: PD.trackRow)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(on ? .isSelected : [])
            // Every row keeps the chevron's place, so the sizes stand in one column.
            ZStack {
                if category == .downloads {
                    NavigationLink { LargestDownloads().phoneSurface().phoneBack() } label: {
                        Image(systemName: "chevron.forward").font(.footnote.bold()).foregroundStyle(.secondary)
                            .opticalWidth(PD.gap)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(T("Найбільші завантаження"))
                }
            }
            .frame(width: PD.gap)
        }
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: PD.gap) { content() }
            .padding(PD.margin - PD.gap / 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .phoneGlass(radius: PD.panelRadius)
    }

    private func refresh() async {
        let result = await Task.detached(priority: .utility) {
            (StorageUsage.measure(), Int(Downloads.freeBytes()))
        }.value
        withAnimation(PM.standard) {
            sizes = result.0
            measured = true
        }
        free = result.1
        Self.last = result.0
    }

    private func purge() async {
        guard let player = PlayerController.shared else { return }
        clearing = true
        error = nil
        let selected = chosen
        do {
            try await StorageCleaner.clean(selected, player: player, downloads: downloads)
            done = true
        } catch { self.error = error.userMessage }
        await refresh()
        clearing = false
        try? await Task.sleep(for: .seconds(2))
        done = false
    }
}

/// The ring's arcs: fixed order, 2° between them, never thinner than 3°.
enum StorageRing {
    static func slices(_ values: [Double]) -> [(from: CGFloat, to: CGFloat)] {
        let total = values.reduce(0, +)
        guard total > 0 else { return values.map { _ in (0, 0) } }
        let count = values.filter { $0 > 0 }.count
        let gap = count > 1 ? 2.0 : 0
        let least = 3.0
        var degrees = values.map { $0 > 0 ? max(least, $0 / total * 360) : 0 }
        let room = 360 - gap * Double(count)
        let sum = degrees.reduce(0, +)
        degrees = degrees.map { $0 * room / sum }
        var start = 0.0
        return degrees.map { width in
            let slice = (from: CGFloat(start / 360), to: CGFloat((start + width) / 360))
            start += width > 0 ? width + gap : 0
            return slice
        }
    }
}

@MainActor
enum StorageCleaner {
    /// The playing song and the next three are never removed.
    static func protected(_ player: PlayerController) -> Set<String> {
        var next = Array(player.queue.dropFirst(max(0, player.index)).prefix(4))
        // With the queue going round, what follows the last song is the first one (D2).
        if player.wraps { next += player.queue.prefix(4 - next.count) }
        return Set(next.compactMap(\.videoId))
    }

    static func clean(_ categories: Set<StorageCategory>, player: PlayerController, downloads: Downloads,
                      automatic: Bool = false) async throws {
        var keeping = protected(player)
        var folders = StorageFolders()
        if automatic {
            // Covers of songs kept for offline stay with them (N1).
            let kept = downloads.songs.map(\.thumbnail)
                + player.queue.filter { $0.videoId.flatMap(TripCache.local) != nil }.map(\.thumbnail)
                // Trip songs no longer in the queue are known by their ids only: the library has their covers.
                + MusicLibrary.shared.songs.values.filter { TripCache.local($0.id) != nil }.map(\.thumbnail)
            keeping.formUnion(coverNames(kept.compactMap { $0 }))
            folders.keepsPinned = true
            folders.sparesNewerThan = Date().addingTimeInterval(-600)
        }
        if categories.contains(.downloads) {
            for song in downloads.songs where !keeping.contains(song.id) { downloads.remove(song.id) }
        }
        if categories.contains(.audio) {
            player.clearPreloading()
            AheadCache.shared.cancel()
        }
        if categories.contains(.covers) { await ImageCache.shared.clear() }
        if categories.contains(.temporary) {
            await StreamResolver.shared.clear()
            URLCache.shared.removeAllCachedResponses()
        }
        let chosen = categories.subtracting([.downloads])
        try await Task.detached(priority: .utility) { [keeping, folders] in
            for category in chosen { try StorageUsage.clean(category, keeping: keeping, folders: folders) }
        }.value
    }

    /// The cache file names a picture can have, in the sizes the app asks for.
    private static func coverNames(_ urls: [String]) -> Set<String> {
        let all = urls.flatMap { url in
            [url] + [120, 240, 400, 544].compactMap { YTParser.resize(url, $0) } + YTParser.videoThumbnails(url)
        }
        return Set((all + all.map(ImageCache.reduced)).map { ImageCache.file(for: $0).deletingPathExtension().lastPathComponent })
    }

    /// On launch and on return: caches only, and never while music plays.
    static func autoCleanIfDue(player: PlayerController) {
        guard CacheSettings.autoCleanDue(), !player.isPlaying else { return }
        UserDefaults.standard.set(Date(), forKey: CacheSettings.stampKey)
        Task { try? await clean(StorageCategory.preselected, player: player, downloads: .shared, automatic: true) }
    }
}

/// Downloads by what they belong to, biggest first; a swipe removes a whole group.
struct LargestDownloads: View {
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var downloads: Downloads

    private struct SizeGroup: Identifiable {
        let id: String
        let title: String
        let thumbnail: String?
        let songs: [String]
        let bytes: Int
    }

    private var groups: [SizeGroup] {
        var left = Dictionary(downloads.songs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [SizeGroup] = []
        func add(_ id: String, _ title: String, _ ids: [String]) {
            let songs = ids.compactMap { left.removeValue(forKey: $0) }
            guard !songs.isEmpty else { return }
            let bytes = songs.reduce(0) { $0 + (Downloads.localFile($1.id).map { StorageUsage.bytes($0) } ?? 0) }
            result.append(SizeGroup(id: id, title: title, thumbnail: songs.first?.thumbnail, songs: songs.map(\.id), bytes: bytes))
        }
        add("liked", T("Вподобані"), music.liked.map(\.id))
        for list in music.playlists { add("list:" + list.id, list.name, list.songs.map(\.id)) }
        let albums = Dictionary(grouping: left.values.filter { $0.album != nil }) { $0.album?.name ?? "" }
        for (name, songs) in albums where songs.count > 1 { add("album:" + name, name, songs.map(\.id)) }
        for song in Array(left.values) { add(song.id, song.title, [song.id]) }
        return result.sorted { $0.bytes > $1.bytes }
    }

    var body: some View {
        List {
            if downloads.songs.isEmpty {
                PhoneEmptyState(T("Немає завантажень"), symbol: "arrow.down.circle")
            }
            ForEach(groups) { group in
                HStack(spacing: PD.gap) {
                    RemoteImage(url: YTParser.resize(group.thumbnail, 240))
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: PD.rowArtRadius))
                    Text(group.title).lineLimit(2)
                    Spacer(minLength: PD.tight)
                    Text(sizeText(Int64(group.bytes))).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                }
                .swipeActions {
                    Button(T("Видалити завантаження"), role: .destructive) {
                        for id in group.songs { downloads.remove(id) }
                    }
                }
            }
            .phoneRows()
        }
        .navigationTitle(T("Найбільші завантаження"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// «Завантажувати наперед»: each choice says what it does, the «і» says what it costs.
private struct LoadAheadRow: View {
    @AppStorage(LoadAhead.preheatKey) private var preheat = true
    @AppStorage(LoadAhead.key) private var stored = LoadAhead.normal.rawValue
    @AppStorage("phone.official") private var official = false

    private var selection: Binding<LoadAhead> {
        Binding(get: { preheat ? LoadAhead(rawValue: stored) ?? .normal : .off },
                set: { LoadAhead.choose($0); PlayerController.shared?.loadAheadChanged() })
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: PD.tight) {
                Text(T("Завантажувати наперед")).fixedSize()
                tip
                Spacer(minLength: PD.gap)
                choice
            }
            VStack(alignment: .leading, spacing: 4) { // optical: value sits under its title
                HStack(spacing: PD.tight) {
                    Text(T("Завантажувати наперед"))
                    tip
                }
                // The value stands on the right, as in the rows next to this one.
                choice.frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: PD.hit)
        .disabled(official)
    }

    private var tip: InfoTip {
        InfoTip(title: T("Завантажувати наперед"),
                text: T("«Економно»: лише початок наступної пісні, вся — в останні 2 хвилини поточної; найменше інтернету й нагріву, але без мережі наступна може не заграти. «Звичайно»: наступна вся після 30 секунд поточної. «Із запасом»: 3 наступні пісні, музика переживе метро, але більше трафіку й заряду. В енергозбереженні, при економії даних і на теплому iPhone діє «Економно»."),
                privacy: T("YouTube бачить, які пісні застосунок готує наперед."))
    }

    private var choice: some View {
        PhoneChoice(title: T("Завантажувати наперед"), selection: selection, options: [
            PhoneOption(.economy, T("Економно"), T("Початок наступної, решта під кінець")),
            PhoneOption(.normal, T("Звичайно"), T("Наступна пісня через 30 с")),
            PhoneOption(.reserve, T("Із запасом"), T("3 пісні наперед, і в мобільній мережі")),
            PhoneOption(.off, T("Нічого"), T("Пісні не готуються наперед"))
        ])
    }
}
