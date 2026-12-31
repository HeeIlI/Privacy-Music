import SwiftUI

struct PhonePlayerQueue: View {
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @Environment(\.displayScale) private var scale
    /// The rows each of the two lists has built, to open the other one at the same place.
    @State private var listRows = QueueSeenRows()
    @State private var editRows = QueueSeenRows()
    /// The order is being changed: rows get handles and stop playing on a tap (F25).
    @Binding var editing: Bool
    /// The playing song has been scrolled off: a button over the list brings it back.
    @State private var away = false
    @State private var jump = 0
    @State private var currentVisible = true
    private struct Removed: Equatable {
        let track: Track
        let index: Int
        let id = UUID()
    }
    /// The song just swiped away, so it can be put back.
    @State private var removed: Removed?
    var palette = PhonePalette()
    /// The mix panel, opened by a transition's chip.
    @State private var mixPanel = false
    /// The list's way to a new song; a newer one takes over.
    @State private var following: Task<Void, Never>?
    /// The song the list stands at. A song further than the neighbouring one is a jump: the list is not slid there.
    private struct Followed { let id: String; let index: Int }
    @State private var followed: Followed?

    private struct Row: Identifiable {
        let id: String
        let index: Int
        let track: Track
    }

    private final class Snapshot {
        var generation: UInt64?
        var rows: [Row] = []
        var ids: [String] = []
        var ordered: [(String, Int)] = []
        var items: [Item] = []
        var shown: Int?
        var mix = false
    }
    @State private var snapshot = Snapshot()

    private var rows: [Row] {
        if snapshot.generation != player.queueGeneration {
            let tracks = player.queue
            let ids = PhoneQueueIDs.stable(tracks.map(\.id))
            snapshot.ids = ids
            snapshot.ordered = Array(zip(ids, tracks.indices))
            snapshot.rows = tracks.indices.map { Row(id: ids[$0], index: $0, track: tracks[$0]) }
            snapshot.generation = player.queueGeneration
            snapshot.shown = nil
        }
        return snapshot.rows
    }

    /// A row of the list: a song, or the "Up next" line that stands on its own instead of making one row taller
    /// and another shorter.
    private enum Item: Identifiable {
        case song(Row), nextHeader(after: Row), transition(after: Row)
        var id: String {
            switch self {
            case .song(let row): return row.id
            // A new line for a new song: it fades in at its place instead of travelling across a row.
            case .nextHeader(let row): return "queue.next." + row.id
            case .transition(let row): return "queue.mix." + row.id
            }
        }
    }

    private var autoplayTitle: String {
        if let seed = player.seedID, let track = player.queue.first(where: { $0.videoId == seed }) {
            return T("Автоплей · схоже на {0}", track.displayTitle)
        }
        return T("Автоплей")
    }

    /// The row, and above the first song the app added by itself the "Autoplay" line.
    private func queueRow(index: Int, track: Track, shown: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if index == player.autoplayFrom {
                Text(autoplayTitle).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                    .transition(.phoneFade)
            }
            Button { player.jump(to: index) } label: {
                TrackRow(track: track, isCurrent: index == shown, playingMark: true, showsFacts: true)
                    .queuePlayingPlate(index == shown)
                    .contentShape(Rectangle())
            }
            .opacity(index < shown ? 0.5 : 1)
            .contextMenu {
                // Liking and saving need no playing first, and work on the playing song too.
                if let song = MusicLibrary.song(from: track) {
                    Button { SongMenu.toggleLike(song, in: music) } label: {
                        Label(music.isLiked(song.id) ? T("Прибрати лайк") : T("Подобається"),
                              systemImage: music.isLiked(song.id) ? "heart.fill" : "heart")
                    }
                    Button { music.addToPlaylist = MusicLibrary.Pick(songs: [song]) } label: {
                        Label(T("У плейлист"), systemImage: "text.badge.plus")
                    }
                }
                if index != player.index {
                    Button { player.move(from: IndexSet(integer: index), to: player.index + 1) } label: {
                        Label(T("Наступною"), systemImage: "text.insert")
                    }
                    Button(role: .destructive) { remove(index) } label: {
                        Label(T("Прибрати"), systemImage: "minus.circle")
                    }
                }
            } preview: {
                // The row's own picture: a preview does not wait for one to load.
                MenuPreview(artwork: track.thumbnail, title: track.title, subtitle: track.artist ?? "",
                            ready: CoverMemory.hit((track.thumbnail ?? track.id) + "#square"
                                                   + String(CoverMemory.pixels(48, scale: scale))))
            }
        }
    }

    private func remove(_ index: Int) {
        guard player.queue.indices.contains(index), index != player.index else { return }
        let gone = Removed(track: player.queue[index], index: index)
        withAnimation(PM.standard) {
            player.remove(at: IndexSet(integer: index))
            removed = gone
        }
        Haptics.impact(.rigid)
    }

    private var list: some View {
        let rows = self.rows
        let current = rows.indices.contains(player.index) ? rows[player.index].id : ""
        return ZStack {
            if editing {
                PhoneQueueReorderList(ids: snapshot.ids, ordered: snapshot.ordered, autoplayTitle: autoplayTitle,
                                      top: listRows.rows.min(), seen: editRows)
                    .transition(.phoneFade)
            } else {
                ScrollViewReader { proxy in
                    queueList(rows: rows, current: current, proxy: proxy)
                }
                .transition(.phoneFade)
            }
        }
        .animation(PM.standard, value: editing)
    }

    private func songRow(_ row: Row, shown: Int) -> some View {
        queueRow(index: row.index, track: row.track, shown: shown)
            .onAppear {
                listRows.rows.insert(row.index)
                if row.index == player.index { currentVisible = true }
            }
            .onDisappear {
                listRows.rows.remove(row.index)
                if row.index == player.index { currentVisible = false }
            }
            // As in Telegram: swipe the row away. The playing song stays.
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                if row.index != player.index {
                    Button(role: .destructive) { remove(row.index) } label: {
                        Label(T("Прибрати"), systemImage: "minus.circle.fill")
                    }
                }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 6, leading: PD.playerMargin, bottom: 6, trailing: PD.playerMargin)) // optical: row rhythm
    }

    @ViewBuilder private func transitionRow(after row: Row) -> some View {
        if row.index == player.index {
            MixNextChip { mixPanel = true }
        } else {
            let chip = player.laterChip(after: row.index)
            MixChip(text: chip.text, kind: chip.album ? .album : .auto,
                    note: chip.edited ? T("ви змінили") : nil,
                    action: { mixPanel = true })
        }
    }

    private func queueList(rows: [Row], current: String, proxy: ScrollViewProxy) -> some View {
        // The same value the title reads, so the title, the plate and the "Up next" line change in one update.
        let shown = player.index
        let mix = MixSettings.active && !editing
        // With the mixer on, a transition's chip stands under each song from the shown one on.
        if snapshot.shown != shown || snapshot.mix != mix {
            snapshot.shown = shown
            snapshot.mix = mix
            snapshot.items = PhoneQueueLayout.order(count: rows.count, shown: shown).flatMap { index -> [Item] in
                guard let index else { return [.nextHeader(after: rows[shown])] }
                let row = rows[index]
                guard mix, index >= shown, index + 1 < rows.count else { return [.song(row)] }
                return [.song(row), .transition(after: row)]
            }
        }
        let items = snapshot.items
        // Rows moving to new places and the scroll to a far song at once drew rows over each other (video 1418).
        let jumped = followed.map { $0.id != current && abs($0.index - shown) > 1 } ?? false
        return List {
            ForEach(items) { item in
                switch item {
                case .nextHeader:
                    Text(T("Далі · {0}", rows.count - shown - 1)).font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        // Further from the row above than from its own songs: it heads what follows.
                        .listRowInsets(EdgeInsets(top: 14, leading: PD.playerMargin, bottom: 2, trailing: PD.playerMargin)) // optical: row rhythm
                case .song(let row):
                    songRow(row, shown: shown)
                case .transition(let row):
                    transitionRow(after: row)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 0, leading: PD.playerMargin, bottom: 0, trailing: PD.playerMargin))
                }
            }
        }
        .diagScroll()
        .listStyle(.plain).scrollContentBackground(.hidden)
        // The "Up next" line is a row of its own, lower than a row may be by default.
        .environment(\.defaultMinListRowHeight, 1)
        .animation(PM.standard, value: player.queue.count)
        .animation(PM.standard, value: player.autoplayFrom)
        .animation(jumped ? nil : PM.standard, value: player.index)
        .opacity(jumped ? 0 : 1)
        .contentMargins(.vertical, PD.gap, for: .scrollContent)
        // Rows dissolve under the switch above and before the timeline below instead of being cut.
        .mask { PhoneFadedEdges() }
        .onAppear {
            // Back from changing the order: stay where the finger left the list.
            if let top = editRows.rows.min(), rows.indices.contains(top) {
                editRows.rows.removeAll()
                proxy.scrollTo(rows[top].id, anchor: .top)
            } else {
                proxy.scrollTo(current, anchor: .center)
            }
            followed = Followed(id: current, index: shown)
        }
        .onChange(of: shown) { _, now in
            // The same song at another place: rows were added or removed above it.
            if followed?.id == current { followed = Followed(id: current, index: now) }
        }
        .onChange(of: jump) { _, _ in
            proxy.scrollTo(current, anchor: .center)
            currentVisible = true
        }
        .onChange(of: current) { _, _ in
            currentVisible = true
            following?.cancel()
            following = Task { @MainActor in
                // The list takes its new rows first. Scrolled in the same update, in which rows leave it, the
                // collection view was sent to a row it no longer had and the app ended.
                try? await Task.sleep(nanoseconds: 80_000_000)
                guard !Task.isCancelled else { return }
                // Whatever happens below, the list is shown again.
                defer { withAnimation(PM.quick) { followed = Followed(id: current, index: player.index) } }
                guard snapshot.generation == player.queueGeneration,
                      snapshot.ids.indices.contains(player.index), snapshot.ids[player.index] == current else { return }
                if jumped { proxy.scrollTo(current, anchor: .center) }
                else { withAnimation(PM.standard) { proxy.scrollTo(current, anchor: .center) } }
            }
        }
        .onDisappear { following?.cancel(); following = nil; followed = nil }
    }

    var body: some View {
        let _ = Diag.count("queue.body")
        list
        .overlay(alignment: .bottom) {
            VStack(spacing: PD.tight) {
                // Over the list, not in the heading: there it took width from the title even while hidden (IMG_0983).
                if away && !editing {
                    Button { jump += 1 } label: { Image(systemName: "scope") }
                        .buttonStyle(.pmIcon).accessibilityLabel(T("До поточної"))
                        .background { PhoneBacking().clipShape(Circle()) }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.trailing, PD.playerMargin)
                        .transition(.phoneFade)
                }
                if let removed {
                    HStack(spacing: PD.gap) {
                        Text(T("Прибрано")).font(.subheadline)
                        Button(T("Повернути")) {
                            withAnimation(PM.standard) {
                                player.restore(removed.track, at: removed.index)
                                self.removed = nil
                            }
                        }
                        .font(.subheadline.bold()).foregroundStyle(palette.tint).frame(minHeight: PD.hit)
                    }
                    .padding(.horizontal, PD.margin)
                    .background { PhoneBacking().clipShape(Capsule()) }
                    .transition(.phoneFade)
                }
            }
            .padding(.bottom, PD.tight)
        }
        .animation(PM.standard, value: removed)
        .animation(PM.quick, value: away)
        .task(id: removed?.id) {
            guard removed != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { removed = nil }
        }
        // A moment later, so the button does not blink while scrolling.
        .task(id: currentVisible) {
            if currentVisible { away = false; return }
            try? await Task.sleep(for: .milliseconds(150))
            if !Task.isCancelled { away = true }
        }
        .sheet(isPresented: $mixPanel) { MixSheet().phoneSheet() }
        .onDisappear { editing = false; away = false }
    }
}

/// A mask: clear at the very top and bottom, solid between.
struct PhoneFadedEdges: View {
    var top: CGFloat = 16
    var bottom: CGFloat = 32
    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: top)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: bottom)
        }
    }
}

/// The queue's own actions, a section of the player's "•••" (F35.9).
struct PhoneQueueActions: View {
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @State private var clearing = false

    var body: some View {
        VStack(spacing: 0) {
            if !player.queue.isEmpty && player.queue.allSatisfy(\.isRemote) {
                Button {
                    let songs = player.queue.compactMap { MusicLibrary.song(from: $0) }
                    music.addToPlaylist = MusicLibrary.Pick(songs: songs)
                } label: { PhoneActionRow(title: T("Зберегти як плейлист"), symbol: "text.badge.plus") }
            }
            PhoneQueueEndRow()
            Button(role: .destructive) { clearing = true } label: {
                PhoneActionRow(title: T("Очистити наступні"), symbol: "trash")
            }
            .disabled(player.index + 1 >= player.queue.count)
        }
        .confirmationDialog(T("Очистити наступні"), isPresented: $clearing, titleVisibility: .visible) {
            Button(T("Очистити наступні"), role: .destructive) {
                let next = player.index + 1
                if next < player.queue.count { player.remove(at: IndexSet(integersIn: next..<player.queue.count)) }
            }
        }
    }
}

/// «Коли черга закінчилась» as the rows around it: icon, title, the value in grey under the title.
private struct PhoneQueueEndRow: View {
    @EnvironmentObject private var player: PlayerController

    private var options: [(PlayerController.QueueEnd, String)] {
        [(.similar, T("Схожі пісні")), (.restart, T("Почати спочатку")), (.stop, T("Зупинитись"))]
    }

    var body: some View {
        let title = T("Коли черга закінчилась")
        Menu {
            Picker(title, selection: Binding(get: { player.queueEnd }, set: { player.setQueueEnd($0) })) {
                ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
            }
        } label: {
            PhoneStateRow(title: title, symbol: "infinity",
                          state: options.first { $0.0 == player.queueEnd }?.1 ?? "")
        }
        .tint(Color.primary)
        .foregroundStyle(Color.primary)
        .accessibilityLabel(title)
    }
}

enum PhoneQueueLayout {
    /// The queue's list: indices of songs, with nil where the "Up next" line stands, after the shown song.
    static func order(count: Int, shown: Int) -> [Int?] {
        var order: [Int?] = (0..<count).map { $0 }
        if shown >= 0, shown + 1 < count { order.insert(nil, at: shown + 1) }
        return order
    }
}

/// Row ids that survive removing or moving other rows: the n-th occurrence of a track keeps its id.
enum PhoneQueueIDs {
    /// The queue and the cover carousel ask several times per redraw with the same list (P7).
    private static let lock = NSLock()
    private static var last: (input: [String], output: [String]) = ([], [])

    static func stable(_ ids: [String]) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        if ids == last.input { return last.output }
        var seen: [String: Int] = [:]
        let output = ids.map { id in
            seen[id, default: 0] += 1
            return "\(id)#\(seen[id] ?? 1)"
        }
        last = (ids, output)
        return output
    }
}

/// Preserve radio ranking within each group. Refresh favours unseen alternatives.
enum PhoneQueueChoices {
    static func request(shown: Bool, refresh: Int, loaded: Int?) -> Int? {
        shown && loaded != refresh ? refresh : nil
    }

    static func select(_ songs: [Song], excluding: Set<String>, previous: Set<String>, hidden: Set<String> = []) -> [Song] {
        var seen = Set<String>()
        var fresh: [Song] = []
        var older: [Song] = []
        for song in songs {
            guard !song.id.isEmpty, !song.isVideo, !excluding.contains(song.id), !hidden.contains(song.id),
                  seen.insert(song.id).inserted else { continue }
            if previous.contains(song.id) { older.append(song) } else { fresh.append(song) }
        }
        return fresh + older
    }
}

struct PhonePlayerRelated: View {
    @EnvironmentObject private var player: PlayerController
    @ObservedObject private var taste = PhoneTaste.shared
    let track: Track
    /// Counted up by the button beside «Черга / Схожі».
    let refresh: Int
    let shown: Bool
    @State private var loaded: Int?
    @State private var activeLoad: UUID?
    @ObservedObject private var store = PhoneRelatedStore.shared
    private var key: String? { track.videoId.map { PhoneRelatedStore.key(videoID: $0, seed: player.seedID) } }
    private var stored: PhoneRelatedStore.Page? { key.flatMap { store.pages[$0] } }
    private var songs: [Song] { stored?.songs ?? [] }
    private var continuation: String? { stored?.continuation }
    /// Songs shown before the last «Оновити»: the new list puts the unseen ones first.
    @State private var previous = Set<String>()
    private var loading: Bool { activeLoad != nil }
    @State private var failed = false
    @State private var retry = 0
    /// Counted up at a swap: the list goes to its top without motion.
    @State private var toTop = 0
    /// The list as it was, kept on screen while «Оновити» is asking.
    @State private var frozen: [Song]?
    /// Songs just added with «+»: they stay a moment with a tick, then fold away (the queue already has them).
    @State private var justAdded = Set<String>()
    @State private var addedNotice: String?
    /// The key whose list is on screen: after a song change it stays until the new song's list is ready.
    @State private var shownKey: String?
    /// The key whose list has been taken (the answer for this song has come).
    @State private var loadedKey: String?
    private var source: [Song] {
        guard let key else { return [] }
        if let frozen { return frozen }
        if let page = store.pages[key] { return page.songs }
        if let shownKey, let page = store.pages[shownKey] { return page.songs } // the previous song's list
        return []
    }
    /// An older list stands while a new one is asked for: it is dimmed a little.
    private var showingOld: Bool { frozen != nil || (stored == nil && !source.isEmpty) }

    var body: some View {
        let _ = Diag.count("related.body")
        let choices: [Song] = source.isEmpty ? [] : PhoneQueueChoices.select(
            source, excluding: player.queuedVideoIDs.subtracting(justAdded), previous: previous, hidden: taste.hiddenSongIDs)
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 12) { // the queue's row pitch
                        Color.clear.frame(height: 1).id("top")
                        ForEach(choices) { song in
                            // The duration ends on the same edge as in the queue; "+" stands before it (F35.11).
                            HStack(spacing: 0) {
                                Button {
                                    player.playNext(song.track)
                                    player.jump(to: player.index + 1)
                                } label: { SongRow(song: song, showsDuration: false, art: 48, artRadius: PD.rowArtRadius) }
                                Button { add(song) } label: {
                                    Image(systemName: justAdded.contains(song.id) ? "checkmark.circle.fill" : "plus.circle")
                                        .contentTransition(.symbolEffect(.replace))
                                        .font(.title3).frame(width: 44, height: 44)
                                }
                                .disabled(justAdded.contains(song.id))
                                .accessibilityLabel(T("Додати в чергу") + " · " + song.title)
                                if let seconds = LengthBook.shared.seconds(for: song) {
                                    Text(formatTime(seconds)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                                        .fixedSize().padding(.leading, PD.tight)
                                }
                            }
                        }
                        if failed {
                            Button(T("Спробувати ще раз")) {
                                if loaded != refresh + retry { retry += 1 } else { failed = false }
                            }.frame(minHeight: 44).transition(.phoneFade)
                        } else if let token = continuation {
                            PhoneLoading(rows: choices.isEmpty ? 6 : 2, delay: source.isEmpty ? 0 : 0.4)
                                // Also restarts once the first page is taken: it can be on screen before that.
                                .task(id: shown && loaded == refresh + retry ? token : nil) {
                                    guard loaded == refresh + retry else { return }
                                    await more(token)
                                }.transition(.phoneFade)
                        } else if loading && !showingOld {
                            PhoneLoading(rows: choices.isEmpty ? 6 : 2, delay: source.isEmpty ? 0 : 0.4).transition(.phoneFade)
                        } else if choices.isEmpty {
                            // «Nothing» only when this song's own answer came; until then the rows to come.
                            if !loading && loadedKey == key {
                                PhoneEmptyState(title: T("Схожих поки немає"), symbol: "music.note.list") {
                                    Button(T("Оновити")) { retry += 1 }.phoneAction()
                                }
                                .transition(.phoneFade)
                            } else {
                                PhoneLoading(rows: 6, delay: source.isEmpty ? 0 : 0.4).transition(.phoneFade)
                            }
                        }
                    }
                    .animation(PM.standard, value: failed)
                }
                .onChange(of: toTop) { _, _ in
                    var still = Transaction()
                    still.disablesAnimations = true
                    withTransaction(still) { proxy.scrollTo("top", anchor: .top) }
                }
                // While a new list is asked for, the old one stands still, only dimmed. The animation is for the
                // opacity alone: rows that change in the same update must not move.
                .animation(PM.quick) { $0.opacity(showingOld ? 0.5 : 1) }
                .mask { PhoneFadedEdges(top: 8) }
            }
        }
        .phoneToast($addedNotice, symbol: "checkmark.circle")
        .onChange(of: shown) { _, visible in
            if !visible {
                activeLoad = nil
                frozen = nil
            }
        }
        .task(id: shown ? (key ?? "") + "#\(refresh + retry)" : nil) {
            if loadedKey != key { // another song
                loaded = nil
                loadedKey = nil
                previous = []
                justAdded = []
                frozen = nil
                failed = false
            }
            guard let request = PhoneQueueChoices.request(shown: shown, refresh: refresh + retry, loaded: loaded)
            else { return }
            await load(replacing: request)
        }
    }

    @MainActor private func add(_ song: Song) {
        guard !justAdded.contains(song.id) else { return }
        withAnimation(PM.quick) { _ = justAdded.insert(song.id) }
        player.enqueue(song.track)
        guard player.queuedVideoIDs.contains(song.id) else {
            // Not added: the row stays as it was.
            withAnimation(PM.quick) { _ = justAdded.remove(song.id) }
            addedNotice = T("Не вдалося додати в чергу")
            return
        }
        addedNotice = T("Додано в кінець черги")
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.9 / PM.rate)) // the tick's moment, at the pace of the motion
            // The row folds away quietly; the rows under it close the gap.
            withAnimation(PM.standard) { _ = justAdded.remove(song.id) }
        }
    }

    @MainActor private func load(replacing: Int) async {
        guard shown, !Task.isCancelled, !PhonePolicy.offline, let id = track.videoId else { return }
        let request = UUID()
        activeLoad = request
        failed = false
        defer {
            if activeLoad == request {
                activeLoad = nil
                frozen = nil
            }
        }
        // A press of «Оновити» (or «Оновити» on the empty list) after a list was shown asks for new songs.
        let refreshing = loaded != nil
        let before = Set(songs.map(\.id))
        let hidden = Set(taste.hidden.map(\.id))
        if refreshing { frozen = frozen ?? songs }
        // Another song's list is on screen meanwhile, so the new song starts first: music before lists.
        if !refreshing, !source.isEmpty, stored == nil {
            while !Task.isCancelled, player.isBuffering { try? await Task.sleep(nanoseconds: 300_000_000) }
            await MediaFirst.wait()
            guard activeLoad == request, !Task.isCancelled else { return }
        }
        if refreshing, let key, let token = continuation {
            // Further songs of the same radio: one request, and they are songs not yet shown.
            let ok = await store.more(key, token: token)
            guard activeLoad == request else { return }
            guard ok else {
                if !Task.isCancelled { failed = true }
                return
            }
            await warmCovers(before: before)
            guard activeLoad == request else { return }
            replaceShown(before: before, replacing: replacing)
            return
        }
        guard await store.first(videoID: id, seed: player.seedID, hidden: hidden, force: refreshing) != nil else {
            if activeLoad == request, !Task.isCancelled { failed = true }
            return
        }
        guard activeLoad == request else { return }
        guard refreshing else {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                loaded = replacing
                loadedKey = key
                shownKey = key
                toTop += 1
            }
            return
        }
        await warmCovers(before: before)
        guard activeLoad == request else { return }
        replaceShown(before: before, replacing: replacing)
    }

    /// The first pictures of the new list, so its rows do not arrive gray. Never holds the swap for long.
    @MainActor private func warmCovers(before: Set<String>) async {
        let urls = PhoneQueueChoices.select(songs, excluding: player.queuedVideoIDs, previous: before, hidden: taste.hiddenSongIDs)
            .prefix(6).compactMap { YTParser.resize($0.thumbnail, 120) }
        _ = await PhoneRelatedStore.value(of: Task<Void, Never> { for url in urls { _ = await ImageCache.shared.load(url) } }, within: 0.6)
    }

    @MainActor private func replaceShown(before: Set<String>, replacing: Int) {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            previous = before
            loaded = replacing
            frozen = nil
            loadedKey = key
            shownKey = key
            toTop += 1
        }
    }

    @MainActor private func more(_ token: String) async {
        guard shown, !loading, let key else { return }
        let request = UUID()
        activeLoad = request
        failed = false
        defer { if activeLoad == request { activeLoad = nil } }
        let ok = await store.more(key, token: token)
        if !ok, activeLoad == request, !Task.isCancelled { failed = true }
    }
}

struct PhonePlayerInfo: View {
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var downloads: Downloads
    @State private var details: PhoneTrackDetails?
    @State private var credits: Song?
    @State private var albumYear: String?
    private var artist: String {
        if let name = track.artist, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return name }
        if let names = credits?.artistText, !names.isEmpty { return names }
        return details?.artist ?? track.displayArtist
    }
    @State private var expanded = false
    @State private var comments: PhoneSongComments?
    @State private var requestedComments = false
    @State private var failed = false
    @State private var attempt = 0
    let track: Track
    let open: (PlayerCredit) -> Void
    @Environment(\.dynamicTypeSize) private var type
    var palette = PhonePalette()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: type.isAccessibilitySize ? 240 : 132))], spacing: 8) {
                    stat("clock", T("Тривалість"), formatTime(player.duration))
                    if let count = details?.views {
                        stat("eye", T("переглядів"), count.formatted(.number.notation(.compactName)))
                    }
                    if let likes = comments?.likes {
                        stat("heart", T("лайків"), likes)
                    }
                    if let date = details?.published {
                        stat("calendar", T("опубліковано"), date)
                    }
                }
                if let reason = RussianFilter.shared.reason(track) {
                    Label(T("Приховано фільтром") + ": " + reason.label, systemImage: "nosign")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 2) {
                    field(T("Виконавець"), artist,
                          link: PlayerCredit(.artist, track: track, credits: credits, fallbackArtist: details?.artist))
                    if let album = track.album ?? credits?.album?.name {
                        field(T("Альбом"), album, link: PlayerCredit(.album, track: track, credits: credits))
                    }
                    if let albumYear = albumYear ?? track.year.map({ String($0) }) { field(T("Рік виходу альбому"), albumYear) }
                    if let id = track.videoId {
                        if music.statsOn && !music.statsUnavailable {
                            let duration = (LengthBook.shared.seconds(for: track) ?? player.duration) * 1000
                            let count = music.playCount(id, durationMs: duration)
                            field(T("Кількість прослуховувань"), count.formatted())
                        }
                        if downloads.isDownloaded(id) {
                            Label(T("Завантажено"), systemImage: "checkmark.circle")
                        }
                    } else {
                        Text(T("Файл: {0}", track.fileName)).font(.footnote)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: PD.heroRadius))
                if let id = track.videoId, !PhonePolicy.offline {
                    VStack(alignment: .leading, spacing: 10) { remoteInfo(id) } // optical: same rhythm as the stack above
                        .animation(PM.standard, value: details == nil)
                        .animation(PM.standard, value: comments == nil)
                        .animation(PM.standard, value: requestedComments)
                }
            }.padding(.vertical, 4)
        }
        .task(id: track.id) {
            guard !PhonePolicy.offline, let id = track.videoId else { return }
            if track.album == nil || track.artist == nil {
                let matches = try? await YTMusic.shared.songs(ids: [id])
                guard !Task.isCancelled else { return }
                credits = matches?.first
            }
            if track.year == nil, let albumID = track.albumID ?? credits?.album?.id,
               let album = try? await YTMusic.shared.browse(albumID), !Task.isCancelled,
               let header = album.header {
                albumYear = PhoneTrackDetails.year(in: header.subtitle)
            }
        }
        .task(id: attempt) {
            guard !PhonePolicy.offline, let id = track.videoId else { return }
            failed = false
            do {
                let result = try await PhoneTrackDetails.load(id)
                if !Task.isCancelled { details = result }
            } catch { if !Task.isCancelled { failed = true } }
        }
    }

    @ViewBuilder private func field(_ label: String, _ value: String, link: PlayerCredit? = nil) -> some View {
        if let link {
            Button { open(link) } label: {
                HStack(spacing: 6) {
                    fieldText(label, value)
                    Image(systemName: "chevron.forward").font(.caption.bold())
                        .foregroundStyle(.secondary).accessibilityHidden(true)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label + ", " + value)
            .accessibilityIdentifier(link.kind == .artist ? "player.info.artist" : "player.info.album")
        } else {
            fieldText(label, value).textSelection(.enabled).padding(.vertical, 5)
        }
    }

    private func fieldText(_ label: String, _ value: String) -> some View {
        let stacked = VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.footnote).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.medium))
        }
        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        return Group {
            if type.isAccessibilitySize { stacked }
            else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        Text(label).font(.footnote).foregroundStyle(.secondary).fixedSize()
                        Spacer(minLength: 0)
                        Text(value).font(.subheadline.weight(.medium)).fixedSize()
                    }
                    stacked
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func remoteInfo(_ id: String) -> some View {
        if let details {
            if let text = details.description, !text.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text(text).font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(expanded ? nil : 5).textSelection(.enabled)
                    if text.count > 120 || text.filter({ $0 == "\n" }).count > 4 {
                        Button(expanded ? T("Сховати") : T("Більше")) { withAnimation(PM.standard) { expanded.toggle() } }
                            .font(.subheadline.bold()).contentTransition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(14).background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: PD.heroRadius))
                .clipped().transition(.phoneFade)
            }
        } else if failed {
            Button(T("Спробувати ще раз")) { attempt += 1 }.transition(.phoneFade)
        } else {
            PhoneLoading(rows: 3).transition(.phoneFade)
        }
        commentSection(id)
    }

    @ViewBuilder private func commentSection(_ id: String) -> some View {
        if requestedComments {
            HStack {
                Text(T("Коментарі")).font(.headline)
                Spacer()
                if let url = PhoneTrackDetails.comments(id) {
                    SwiftUI.Link(destination: url) { Label("YouTube", systemImage: "arrow.up.right.square") }
                }
            }
            if let comments {
                if comments.rows.isEmpty {
                    Text(T("Коментарів немає або їх вимкнено.")).font(.footnote).foregroundStyle(.secondary)
                } else {
                    ForEach(comments.rows.indices, id: \.self) { index in
                        let comment = comments.rows[index]
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(verbatim: comment.author).bold()
                                Text(verbatim: comment.published).foregroundStyle(.secondary)
                            }.font(.caption).lineLimit(1)
                            Text(verbatim: comment.text).font(.subheadline).textSelection(.enabled)
                        }.padding(.vertical, 4)
                    }
                }
            } else {
                PhoneLoading(rows: 2)
                    .task {
                        let result = try? await PhoneSongComments.load(id)
                        guard !Task.isCancelled else { return }
                        comments = result ?? PhoneSongComments(rows: [], likes: nil)
                    }
            }
        } else {
            Button { requestedComments = true } label: {
                HStack {
                    Label(T("Коментарі") + " · YouTube", systemImage: "bubble.left.and.bubble.right")
                    Spacer()
                    Image(systemName: "chevron.down")
                }.padding(PD.gap).phoneGlass(radius: PD.heroRadius)
            }
        }
    }

    private func stat(_ icon: String, _ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(value, systemImage: icon).font(.subheadline.bold())
                .foregroundStyle(.primary, palette.tint)
            Text(label).foregroundStyle(.secondary).font(.caption)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: PD.heroRadius))
        .accessibilityElement(children: .combine)
    }
}

/// Read only the public metadata on demand. Local files never trigger an online lookup.
struct PhoneTrackDetails {
    let views: Int?
    let artist: String?
    let description: String?
    let published: String?

    init(_ response: JSONObj) {
        let video = response.o("videoDetails")
        views = video?.s("viewCount").flatMap(Int.init)
        artist = video?.s("author")
        description = video?.s("shortDescription")
        let metadata = response.o("microformat", "playerMicroformatRenderer")
        published = (metadata?.s("publishDate") ?? metadata?.s("uploadDate")).map { String($0.prefix(10)) }
    }

    static func year(in subtitle: String) -> String? {
        subtitle.components(separatedBy: "•").last?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .firstMatch(#"^((?:19|20)[0-9]{2})$"#)
    }

    static func load(_ id: String) async throws -> Self {
        let response = try await YTMusic.shared.post("player", ["videoId": id])
        return Self(response)
    }

    static func comments(_ id: String) -> URL? {
        var url = URLComponents(string: "https://www.youtube.com/watch")
        url?.queryItems = [URLQueryItem(name: "v", value: id)]
        url?.fragment = "comments"
        return url?.url
    }
}
