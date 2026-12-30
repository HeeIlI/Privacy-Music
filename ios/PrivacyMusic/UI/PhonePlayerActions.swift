import SwiftUI

struct PhonePlayerRating: View {
    var palette = PhonePalette()
    @EnvironmentObject private var music: MusicLibrary
    @ObservedObject private var taste = PhoneTaste.shared
    let song: Song
    let negative: Bool
    var asRow = false
    @AppStorage("phone.heartTarget") private var heartTarget = ""
    /// Bounces the heart once when the person likes a song, not when a liked song is shown.
    @State private var liked = 0
    @Environment(\.heartPicker) private var picker
    @GestureState private var pressing = false
    @State private var hold: Task<Void, Never>?
    @State private var started = false
    @State private var moved = false
    @State private var heart = CGRect.zero

    private var target: UserPlaylist? { negative ? nil : music.heartPlaylist(heartTarget) }
    private var active: Bool {
        if negative { return taste.isHidden(song.id) }
        return target.map { music.inPlaylist(song.id, $0.id) } ?? music.isLiked(song.id)
    }
    private var title: String {
        if negative { return active ? T("Прибрати «Не цікавить»") : T("Не цікавить") }
        if let target { return active ? T("Прибрати з «{0}»", target.name) : T("Зберегти в «{0}»", target.name) }
        return active ? T("Прибрати лайк") : T("Подобається")
    }

    var body: some View {
        if negative || asRow || picker == nil {
            Button(action: tap) { label }
                .accessibilityLabel(title)
                .accessibilityAddTraits(active ? .isSelected : [])
        } else {
            holdable
        }
    }

    private var holdable: some View {
        label
            .contentShape(Rectangle())
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("player")) } action: { heart = $0 }
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("player"))
                .updating($pressing) { _, state, _ in state = true }
                .onChanged(changed)
                .onEnded(ended))
            .onChange(of: pressing) { _, now in if !now { cancelLater() } }
            .onDisappear {
                hold?.cancel()
                if picker?.session?.song.id == song.id { picker?.close() }
            }
            .accessibilityElement()
            .accessibilityLabel(title)
            .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { tap() }
            .accessibilityActions {
                ForEach(HeartPickerModel.choices(music.playlists, liked: T("Вподобані"))) { choice in
                    Button(HeartPickerModel.contains(choice.id, song: song.id, music: music)
                           ? T("Прибрати з «{0}»", choice.name) : T("Додати до «{0}»", choice.name)) { commit(choice) }
                }
                Button(T("Усі плейлисти")) { music.addToPlaylist = MusicLibrary.Pick(songs: [song]) }
            }
    }

    private func changed(_ value: DragGesture.Value) {
        guard let picker else { return }
        if !started {
            started = true
            moved = false
            hold = Task { @MainActor in
                try? await Task.sleep(for: HeartPickerModel.delay)
                guard !Task.isCancelled, !moved else { return }
                picker.open(song: song, choices: HeartPickerModel.choices(music.playlists, liked: T("Вподобані")), heart: heart)
            }
        }
        if picker.session != nil { picker.move(to: value.location); return }
        if hypot(value.translation.width, value.translation.height) > HeartPickerModel.slop {
            moved = true
            hold?.cancel()
        }
    }

    private func ended(_ value: DragGesture.Value) {
        hold?.cancel()
        hold = nil
        let wasMoved = moved
        started = false
        moved = false
        guard let picker, let session = picker.session else {
            if !wasMoved { tap() }
            return
        }
        picker.move(to: value.location)
        let row = picker.hovered
        picker.close()
        guard let row else { return }
        if row < session.choices.count { commit(session.choices[row]) }
        else { music.addToPlaylist = MusicLibrary.Pick(songs: [song]) }
    }

    /// A gesture the system took away (a call, the Control Centre) ends without `ended`.
    private func cancelLater() {
        Task { @MainActor in
            await Task.yield()
            guard started else { return }
            hold?.cancel()
            hold = nil
            started = false
            moved = false
            picker?.close()
        }
    }

    private func commit(_ choice: HeartChoice) {
        if taste.isHidden(song.id), !HeartPickerModel.contains(choice.id, song: song.id, music: music) { taste.toggleHidden(song) }
        let added = HeartPickerModel.apply(choice.id, song: song, music: music)
        if added, choice.id == (target?.id ?? "") { liked += 1 }
        picker?.show(added ? T("Додано в «{0}»", choice.name) : T("Прибрано з «{0}»", choice.name), song: song, choice: choice.id)
    }

    private func tap() {
        if negative {
            if !active && music.isLiked(song.id) { music.setLiked(song, false) }
            taste.toggleHidden(song)
        } else {
            if !active && taste.isHidden(song.id) { taste.toggleHidden(song) }
            if !active { liked += 1 }
            if let target { music.toggle(song, in: target.id) } else { music.toggleLike(song) }
        }
    }

    @ViewBuilder private var label: some View {
        let symbol = (negative ? "heart.slash" : "heart") + (active ? ".fill" : "")
        if asRow {
            PhoneActionRow(title: title, symbol: symbol)
        } else {
            Image(systemName: symbol).font(.title2.weight(.medium)).frame(width: 44, height: 44)
                .foregroundStyle(active && !negative ? palette.tint : Color.primary)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: liked)
                .animation(PM.quick, value: active)
        }
    }
}

/// The sleep timer unfolds in place: a system submenu without a name lay over the sheet (F35.12).
struct PhoneSleepRow: View {
    @EnvironmentObject private var player: PlayerController
    @State private var open = false

    var body: some View {
        let minutes = player.sleepMinutes
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(PM.standard) { open.toggle() } } label: {
                PhoneStateRow(title: T("Таймер сну"), symbol: minutes > 0 || player.sleepAfterSong ? "moon.fill" : "moon",
                              state: player.sleepAfterSong ? T("До кінця пісні")
                                  : (minutes > 0 ? T("{0} хв", minutes) : T("Вимк.")))
            }
            if open {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: PD.tight) {
                        ForEach([5, 10, 15, 30, 45, 60, 90], id: \.self) { value in
                            Button(T("{0} хв", value)) { choose(value) }.buttonStyle(.pmSecondary)
                        }
                        Button(T("До кінця пісні")) {
                            player.stopAfterSong()
                            withAnimation(PM.standard) { open = false }
                        }.buttonStyle(.pmSecondary)
                        if minutes > 0 || player.sleepAfterSong { Button(T("Вимкнути таймер")) { choose(0) }.buttonStyle(.pmSecondary) }
                    }
                    .padding(.horizontal, 10).padding(.bottom, PD.tight)
                }
                .transition(.phoneFade)
            }
        }
    }

    private func choose(_ minutes: Int) {
        player.setSleepTimer(minutes)
        withAnimation(PM.standard) { open = false }
    }
}

struct PhoneActionRow: View {
    let title: String
    let symbol: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.title3).frame(width: 44)
                .contentTransition(.symbolEffect(.replace))
            Text(title).contentTransition(.numericText()).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }
}

/// A menu row that shows where it stands: the value in small grey under the title, the same in every such row.
struct PhoneStateRow: View {
    let title: String
    let symbol: String
    let state: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.title3).frame(width: 44)
                .contentTransition(.symbolEffect(.replace))
            VStack(alignment: .leading, spacing: 2) { // optical: value sits under its title
                Text(title).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                if !state.isEmpty {
                    Text(state).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                        .contentTransition(.numericText())
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .frame(minHeight: 60)
        .contentShape(Rectangle())
    }
}

private struct PhoneDownloadButton: View {
    @EnvironmentObject private var downloads: Downloads
    @State private var confirm = false
    let song: Song

    var body: some View {
        let saved = downloads.isDownloaded(song.id)
        let pending = downloads.progress[song.id] != nil
        let title = saved ? T("Видалити завантаження") : pending ? T("Завантажується") : T("Завантажити")
        let symbol = saved ? "trash" : pending ? "arrow.down.circle.dotted" : "arrow.down.to.line"
        Button {
            if saved { confirm = true } else { downloads.download([song]) }
        } label: {
            PhoneActionRow(title: title, symbol: symbol)
        }
        .disabled(pending)
        .confirmationDialog(T("Видалити завантаження"), isPresented: $confirm, titleVisibility: .visible) {
            Button(T("Видалити завантаження"), role: .destructive) { downloads.remove(song.id) }
            Button(T("Скасувати"), role: .cancel) {}
        } message: { Text(song.title) }
    }
}

extension Track {
    var phoneShareURL: URL? {
        guard let videoId else { return fileURL }
        var address = URLComponents(string: "https://music.youtube.com/watch")
        address?.queryItems = [URLQueryItem(name: "v", value: videoId)]
        return address?.url
    }
}

/// Capture the track when opening the sheet so that autoplay cannot change the action's target.
struct PhonePlayerActions: View {
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @ObservedObject private var taste = PhoneTaste.shared
    @Environment(\.dismiss) private var dismiss
    @State private var equalizer = false
    @State private var credit: PlayerCredit?
    let track: Track
    var palette = PhonePalette()
    /// Takes an album or artist to the open tab; false = show it here as a sheet.
    var route: (PlayerCredit) -> Bool = { _ in false }
    var showInfo: (() -> Void)? = nil
    /// Shows the mix panel from the player, once this menu has closed.
    var openMix: () -> Void = {}
    var afterDismiss: (@escaping () -> Void) -> Void

    private var song: Song? { MusicLibrary.song(from: track) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    shortcuts
                    actionCard {
                        if let showInfo { Button(action: showInfo) { PhoneActionRow(title: T("Про пісню"), symbol: "info.circle") } }
                        if let song {
                            action(T("Почати радіо"), "dot.radiowaves.left.and.right") { player.playRadio(song) }
                        }
                        action(T("Додати в чергу"), "text.append") { player.enqueue(track) }
                    }
                    if let song { actionCard { songActions(song) } }
                    let album = PlayerCredit(.album, track: track)
                    let artist = PlayerCredit(.artist, track: track)
                    if album != nil || artist != nil {
                        actionCard {
                            if let album {
                                Button { open(album) } label: {
                                    PhoneActionRow(title: T("Перейти до альбому"), symbol: "opticaldisc")
                                }
                            }
                            if let artist {
                                Button { open(artist) } label: {
                                    PhoneActionRow(title: T("До виконавця: {0}", track.displayArtist), symbol: "person.fill")
                                }
                            }
                        }
                    }
                    if player.queue.count > 1 { actionCard { PhoneQueueActions() } }
                    actionCard { mixRow }
                    actionCard {
                        Button { player.toggleShuffle() } label: {
                            PhoneActionRow(title: T("Перемішати"), symbol: player.shuffled ? "shuffle.circle.fill" : "shuffle")
                        }.disabled(player.queue.count < 2)
                        PhoneSleepRow()
                        Button { equalizer = true } label: {
                            PhoneActionRow(title: T("Еквалайзер"), symbol: "slider.horizontal.3")
                        }
                        NavigationLink { DevicesView().phoneSurface() } label: {
                            PhoneActionRow(title: T("Пристрої поруч"), symbol: "laptopcomputer.and.iphone")
                        }
                        PhoneAudioRouteRow()
                    }
                }
                .padding(.horizontal, PD.margin).padding(.top, 4)
                .buttonStyle(.plain)
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                PhonePlayerHeading(track: track, open: { open($0) })
                    .padding(.horizontal, PD.margin)
                    .padding(.top, 22).padding(.bottom, 10)
                    .background(palette.base)
            }
            .background(palette.base.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .musicDestinations()
        }
        .presentationDetents([.fraction(0.78), .large])
        .presentationDragIndicator(.visible)
        .sheet(item: $credit) { PlayerCreditPage(credit: $0).phoneSheet() }
        .sheet(isPresented: $equalizer) { EqualizerSheet().phoneSheet() }
        .sheet(item: Binding(get: { credit == nil ? music.addToPlaylist : nil },
                             set: { if credit == nil { music.addToPlaylist = $0 } })) { pick in
            AddToPlaylistSheet(songs: pick.songs)
        }
    }

    /// One line for the mix: what it is doing, and the way to its panel.
    private var mixRow: some View {
        let status = player.mixStatus
        return Button {
            openMix()
        } label: {
            PhoneStateRow(title: T("Мікс переходів"), symbol: "waveform.path",
                          state: status == .off ? T("Вимк.") : status.chip)
        }
        .accessibilityIdentifier("actions.mix")
        .onAppear { player.mixWatched(true) }
        .onDisappear { player.mixWatched(false) }
    }

    private func open(_ target: PlayerCredit) {
        if !route(target) { credit = target }
    }

    private var shortcuts: some View {
        PhoneGlassRow { shortcutTiles }
    }

    private var shortcutTiles: some View {
        HStack(spacing: 8) {
            Button {
                // Other names: a local cannot take its own property's name inside a closure.
                let controller = player, song = track
                afterDismiss { controller.playNext(song) }
            } label: {
                tile(T("Наступною"), "text.insert")
            }
            if let song {
                Button { music.addToPlaylist = MusicLibrary.Pick(songs: [song]) } label: {
                    tile(T("У плейлист"), "text.badge.plus")
                }
            }
            if let url = track.phoneShareURL {
                ShareLink(item: url) { tile(T("Поділитися"), "square.and.arrow.up") }
            }
        }
    }

    @ViewBuilder private func songActions(_ song: Song) -> some View {
        PhonePlayerRating(song: song, negative: false, asRow: true)
        PhonePlayerRating(song: song, negative: true, asRow: true)
        PhoneDownloadButton(song: song)
        let pinned = taste.isPinned(song.id)
        Button { taste.togglePin(song) } label: {
            PhoneActionRow(title: pinned ? T("Відкріпити з головної") : T("Закріпити на головній"),
                           symbol: pinned ? "pin.slash" : "pin.fill")
        }
    }

    private func tile(_ title: String, _ symbol: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.title3)
            Text(title).font(.caption).lineLimit(2).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 72)
        .phoneGlass(radius: PD.heroRadius, interactive: true)
    }

    private func actionCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }.padding(.horizontal, 6).phoneGlass(radius: PD.cardRadius)
    }

    private func action(_ title: String, _ symbol: String, perform: @escaping () -> Void) -> some View {
        // The sheet starts leaving first: it stood still until the action was done (V11).
        Button {
            afterDismiss(perform)
        } label: { PhoneActionRow(title: title, symbol: symbol) }
    }
}
