import SwiftUI

/// The panels replace only the artwork. The scrubber and transport remain usable on every tab.
struct PhonePlayer: View {
    private enum Panel: Hashable { case queue, lyrics, related, about }
    private enum Sheet: Identifiable {
        case actions(Track), credit(PlayerCredit), devices
        var id: String {
            switch self {
            case .actions(let track): return track.id
            case .credit(let target): return target.id
            case .devices: return "devices"
            }
        }
    }

    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var solid
    @State private var panel: Panel?
    @State private var sheet: Sheet?
    @Environment(\.phoneLimited) private var limited
    @State private var artworkImage: UIImage?
    private struct Preview: Identifiable {
        let id = UUID()
        let title: String
        let image: UIImage
    }
    @State private var preview: Preview?
    @State private var lyricOffset = 0
    private var lyricKey: String? { player.current.map { $0.videoId ?? $0.id } }
    @State private var dragX: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var textSize
    var palette = PhonePalette()
    private var dense: Bool { palette.dense }
    @AppStorage("phone.offline") private var offline = false
    private var remote: Bool { player.current?.isRemote == true }
    private var canSuggest: Bool { remote && !offline }

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                header.contentShape(Rectangle()).simultaneousGesture(closeSwipe)
                if let track = player.current, let panel {
                    panelContents(panel, track: track)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.horizontal, panel == .queue ? 0 : 16)
                } else {
                    artwork(side: coverSide(proxy.size)).padding(.top, 8)
                    Spacer(minLength: 12)
                    if let track = player.current { title(track).padding(.horizontal, PD.margin + 4) }
                }
                PhonePlayerTimeline(clock: player.clock)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, PD.margin + 4)
                    .id(player.current?.id)
                transport.padding(.horizontal, PD.margin + 4)
                if panel == nil && showsVolume(proxy.size) {
                    Spacer(minLength: 8)
                    PhoneVolumeRow().padding(.horizontal, PD.margin + 4)
                }
                Spacer(minLength: panel == nil ? 8 : 4).frame(maxHeight: panel == nil ? 28 : 8)
                tabs.padding(.horizontal, 12).padding(.bottom, 6)
            }
            .buttonStyle(.plain)
            .background { backdrop }
        }
        .preferredColorScheme(palette.mode)
        .task(id: player.current?.id) {
            artworkImage = nil
            guard let track = player.current else { return }
            // Show the small cover already in memory until the large one is read.
            artworkImage = CoverMemory.hit(track.thumbnail)
            var path = track.coverURL
            if path == nil, !PhonePolicy.offline, let thumbnail = track.thumbnail {
                path = await ImageCache.shared.load(thumbnail)
            }
            guard !Task.isCancelled, let path,
                  let image = await CoverMemory.picture("art:" + path.path, local: path, side: 1080),
                  !Task.isCancelled else { return }
            artworkImage = image
        }
        .onChange(of: lyricOffset) { _, value in
            if let key = lyricKey { LyricOffsets.save(value, for: key) }
        }
        .onChange(of: player.current?.id, initial: true) { _, _ in
            lyricOffset = lyricKey.map { LyricOffsets.load($0) } ?? 0
            // The actions sheet was opened for the previous song.
            if case .actions? = sheet { sheet = nil }
        }
        .onChange(of: player.current == nil) { _, empty in if empty { dismiss() } }
        .onChange(of: canSuggest) { _, online in
            if !online && panel == .related { panel = nil }
        }
        .fullScreenCover(item: $preview) { art in
            PhonePlayerArt(title: art.title, image: art.image)
        }
        .sheet(item: $sheet) { destination in
            switch destination {
            case .actions(let track):
                PhonePlayerActions(track: track, showInfo: {
                    sheet = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { show(.about) }
                })
                .phoneSheet()
            case .credit(let target): PlayerCreditPage(credit: target).phoneSheet()
            case .devices:
                NavigationStack {
                    DevicesView()
                        .phoneSurface()
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                PhoneAudioRoutePicker().frame(width: 44, height: 44)
                                    .accessibilityLabel(T("Пристрій виводу звуку"))
                            }
                            ToolbarItem(placement: .topBarTrailing) { SheetCloseButton { sheet = nil } }
                        }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .phoneSheet()
            }
        }
        .sheet(item: Binding(get: { sheet == nil ? music.addToPlaylist : nil },
                             set: { music.addToPlaylist = $0 })) { pick in
            AddToPlaylistSheet(songs: pick.songs)
        }
    }

    private var backdrop: some View {
        GeometryReader { proxy in
            ZStack {
                palette.base
                if palette.ambient && !solid && !limited, let image = artworkImage {
                    let side = max(proxy.size.width, proxy.size.height)
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: 96, height: 96)
                        .blur(radius: 7 + palette.blur / 8)
                        .drawingGroup()
                        .scaleEffect(side / 80)
                        .opacity(palette.dark ? 0.65 : 0.37)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                    LinearGradient(colors: [palette.base.opacity(0.25), palette.base.opacity(0.1), palette.base.opacity(0.95)],
                                   startPoint: .top, endPoint: .bottom)
                }
            }
        }
        .ignoresSafeArea().allowsHitTesting(false)
    }

    /// Volume only where it fits without squeezing the artwork.
    private func showsVolume(_ size: CGSize) -> Bool { size.height > 700 && !textSize.isAccessibilitySize && !dense }

    /// The artwork takes what the controls leave: full width on tall phones, smaller on SE and with large text.
    private func coverSide(_ size: CGSize) -> CGFloat {
        let controls: CGFloat = textSize.isAccessibilitySize ? 380 : 290
        let reserved = 56 + controls + (showsVolume(size) ? 52 : 0)
        return max(120, min(size.width - 2 * (PD.margin + 4), size.height - reserved))
    }

    /// With the zoom transition (iOS 18+, Reduce Motion off) the full-screen player follows a swipe down by itself.
    /// Without it (iOS 17, Reduce Motion) a swipe down on the header or the cover closes it, as the sheet did before.
    private var swipeClosesItself: Bool {
        if #available(iOS 18.0, *) { return !reduceMotion }
        return false
    }

    private var closeSwipe: some Gesture {
        DragGesture(minimumDistance: 24).onEnded { drag in
            let delta = drag.translation
            guard !swipeClosesItself, delta.height > 90, delta.height > abs(delta.width) * 1.5 else { return }
            dismiss()
        }
    }

    @ViewBuilder private var header: some View {
        if let track = player.current, panel != nil {
            HStack(spacing: 4) {
                PhonePlayerHeading(track: track, showCover: { show(nil) }, open: { sheet = .credit($0) })
                if let song = MusicLibrary.song(from: track) {
                    PhonePlayerRating(song: song, negative: false).frame(width: 44, height: 44)
                }
                more
            }.padding(.leading, PD.playerMargin).padding(.trailing, PD.tight).padding(.top, PD.tight).padding(.bottom, PD.tight)
        } else {
            ZStack {
                Capsule().fill(Color.secondary.opacity(0.5)).frame(width: 36, height: 5).accessibilityHidden(true)
                HStack {
                    Button { dismiss() } label: { icon("chevron.down") }.accessibilityLabel(T("Закрити"))
                    Spacer()
                    more
                }
            }.frame(height: 48).padding(.horizontal, 8)
        }
    }

    @ViewBuilder private func cover(_ side: CGFloat) -> some View {
        if let image = artworkImage {
            Image(uiImage: image).resizable().scaledToFill()
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: PD.heroRadius, style: .continuous))
                .accessibilityHidden(true)
        } else {
            CoverView(track: nil, size: side)
        }
    }

    private func artwork(side: CGFloat) -> some View {
        Button {
            if let image = artworkImage, let track = player.current {
                preview = Preview(title: track.displayTitle, image: image)
            }
        } label: {
            cover(side)
                .id(player.current?.id).transition(.opacity.combined(with: .scale(scale: 0.96)))
                .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: player.current?.id)
                .scaleEffect(player.isPlaying || reduceMotion ? 1 : 0.86)
                .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.75), value: player.isPlaying)
                .offset(x: dragX)
                .shadow(color: .black.opacity(0.26), radius: 18, y: 12)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(phoneText("Збільшити обкладинку", "Zoom artwork"))
        .accessibilityHidden(artworkImage == nil)
        .simultaneousGesture(DragGesture(minimumDistance: 24)
            .onChanged { drag in
                guard !reduceMotion, abs(drag.translation.width) > abs(drag.translation.height) else { return }
                dragX = drag.translation.width * 0.55
            }
            .onEnded { drag in
                let delta = drag.translation
                if abs(delta.width) > abs(delta.height), abs(delta.width) > 50 {
                    if delta.width < 0 { player.next() } else { player.previous() }
                } else if !swipeClosesItself, delta.height > 90, delta.height > abs(delta.width) * 1.5 {
                    dismiss()
                }
                withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.82)) { dragX = 0 }
            })
        .frame(maxWidth: .infinity)
    }

    private func title(_ track: Track) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(track.displayTitle).font(.title2.bold()).lineLimit(1)
                PhonePlayerByline(track: track, album: remote && track.album != track.displayTitle ? track.album : nil) { sheet = .credit($0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let song = MusicLibrary.song(from: track) {
                PhonePlayerRating(song: song, negative: false).frame(width: 44, height: 44)
            }
        }
    }

    @ViewBuilder private func panelContents(_ panel: Panel, track: Track) -> some View {
        switch panel {
        case .queue, .related:
            VStack(spacing: PD.tight) {
                if canSuggest {
                    Picker("", selection: Binding(get: { self.panel ?? .queue }, set: { show($0) })) {
                        Text(T("Черга")).tag(Panel.queue)
                        Text(T("Схожі")).tag(Panel.related)
                    }.pickerStyle(.segmented)
                    .padding(.horizontal, self.panel == .queue ? PD.playerMargin : 0)
                }
                if panel == .related { PhonePlayerRelated(track: track).id(track.id) }
                else { PhonePlayerQueue() }
            }
        case .lyrics: PhonePlayerLyrics(clock: player.clock, tenths: $lyricOffset, track: track).id(track.id)
        case .about: PhonePlayerInfo(track: track, open: { sheet = .credit($0) }).id(track.id)
        }
    }

    private var transport: some View {
        let big = panel == nil
        return HStack(spacing: 0) {
            shuffle.frame(maxWidth: .infinity)
            Button { player.previous() } label: { icon("backward.fill", size: big ? 30 : 24) }
                .accessibilityLabel(T("Попередня")).frame(maxWidth: .infinity)
            PlayPauseButton(size: big ? 30 : 22, ring: false)
                .foregroundStyle(palette.base).tint(palette.base)
                .background(Color.primary, in: Circle())
                .overlay {
                    if player.isBuffering {
                        BufferingRing(lineWidth: 2.5).foregroundStyle(palette.tint).padding(-6).accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: .infinity)
            Button { player.next() } label: { icon("forward.fill", size: big ? 30 : 24) }
                .disabled(!player.hasNext).accessibilityLabel(T("Наступна")).frame(maxWidth: .infinity)
            repeatButton.frame(maxWidth: .infinity)
        }
    }

    /// Bottom row as in Apple Music: lyrics, devices and queue (suggestions live inside the queue).
    @ViewBuilder private var tabs: some View {
        let row = HStack(spacing: 0) {
            bottomButton(.lyrics, T("Текст"), "quote.bubble").frame(maxWidth: .infinity)
            Button { sheet = .devices } label: { bottomIcon("laptopcomputer.and.iphone", active: false) }
                .accessibilityLabel(T("Пристрої поруч")).frame(maxWidth: .infinity)
            bottomButton(.queue, T("Черга"), "list.bullet").frame(maxWidth: .infinity)
        }
        if #available(iOS 26.0, *), palette.glass, !solid {
            GlassEffectContainer(spacing: 16) { row }
        } else { row }
    }

    private func bottomButton(_ target: Panel, _ label: String, _ symbol: String) -> some View {
        let active = panel == target || (target == .queue && panel == .related)
        return Button { show(active ? nil : target) } label: { bottomIcon(symbol, active: active) }
            .accessibilityLabel(label)
            .accessibilityAddTraits(active ? .isSelected : [])
    }

    @ViewBuilder private func bottomIcon(_ symbol: String, active: Bool) -> some View {
        let base = Image(systemName: symbol).font(.system(size: 19, weight: .semibold))
            .frame(width: 48, height: 48).contentShape(Circle())
        if active {
            if #available(iOS 26.0, *), palette.glass, !solid {
                base.glassEffect(.regular.tint(palette.tint.opacity(0.35)).interactive(), in: Circle())
            } else {
                base.background(Color.primary.opacity(0.14), in: Circle())
            }
        } else { base }
    }

    private var devices: some View {
        Button { sheet = .devices } label: { icon("laptopcomputer.and.iphone") }
            .accessibilityLabel(T("Пристрої поруч"))
    }

    private var more: some View {
        Button { if let track = player.current { sheet = .actions(track) } } label: {
            icon("ellipsis").rotationEffect(.degrees(dense ? 90 : 0))
        }.accessibilityLabel(T("Додатково"))
    }

    private var repeatButton: some View {
        Button { player.cycleRepeat() } label: {
            icon(player.repeatMode == .one ? "repeat.1" : "repeat")
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(player.repeatMode == .off ? Color.primary : palette.tint)
                .background(Color.primary.opacity(player.repeatMode == .off ? 0 : 0.15), in: Circle())
                .animation(PM.quick, value: player.repeatMode)
        }
        .accessibilityLabel(player.repeatMode == .one ? T("Повторювати цей трек") : player.repeatMode == .all ? T("Повторювати чергу / плейлист") : T("Повтор вимкнено"))
    }

    private var shuffle: some View {
        Button { player.toggleShuffle() } label: {
            icon("shuffle").foregroundStyle(player.shuffled ? palette.tint : Color.primary)
                .background(Color.primary.opacity(player.shuffled ? 0.15 : 0), in: Circle())
                .animation(PM.quick, value: player.shuffled)
        }.disabled(player.queue.count < 2)
        .accessibilityLabel(player.shuffled ? T("Перемішування увімкнено") : T("Перемішування вимкнено"))
    }

    private func icon(_ symbol: String, size: CGFloat = 20) -> some View {
        Image(systemName: symbol).font(.system(size: size, weight: .medium))
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }

    private func show(_ next: Panel?) {
        withAnimation(reduceMotion ? nil : PM.standard) { panel = next }
    }
}

private struct PhonePlayerByline: View {
    let track: Track
    var album: String? = nil
    /// Under a title in a row, where the full 44 points would push the two lines apart.
    var compact = false
    let open: (PlayerCredit) -> Void

    var body: some View {
        if let target = PlayerCredit(.artist, track: track) {
            Button { open(target) } label: {
                Text(album.map { track.displayArtist + " — " + $0 } ?? track.displayArtist)
                    .font(.subheadline.weight(compact ? .regular : .medium)).lineLimit(1)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: compact ? PD.hit / 2 : PD.hit, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(T("До виконавця: {0}", track.displayArtist))
            .accessibilityIdentifier("player.artist")
        } else {
            Text(album.map { track.displayArtist + " — " + $0 } ?? track.displayArtist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

struct PhonePlayerHeading: View {
    let track: Track
    var showCover: (() -> Void)? = nil
    let open: (PlayerCredit) -> Void

    var body: some View {
        HStack(spacing: PD.gap) {
            if let showCover {
                Button(action: showCover) { CoverView(track: track, size: PD.rowArt) }
                    .accessibilityLabel(T("Зараз грає"))
            } else { CoverView(track: track, size: PD.rowArt) }
            VStack(alignment: .leading, spacing: 2) { // optical: two lines of one heading
                if let showCover {
                    Button(action: showCover) { Text(track.displayTitle).lineLimit(1) }
                        .accessibilityHint(T("Зараз грає"))
                } else { Text(track.displayTitle).lineLimit(1) }
                PhonePlayerByline(track: track, compact: true, open: open)
            }.font(.headline)
            Spacer(minLength: 0)
        }.frame(minHeight: PD.sheetRow)
    }
}

private struct PhonePlayerTimeline: View {
    @EnvironmentObject private var player: PlayerController
    @GestureState private var scrub: Double? = nil
    @ObservedObject var clock: PlaybackClock

    var body: some View {
        let duration = max(0, player.duration)
        let position = min(duration, max(0, scrub ?? clock.position))
        VStack(spacing: 0) {
            GeometryReader { proxy in
                let width = max(1, proxy.size.width)
                let x = width * CGFloat(position / max(duration, 0.001))
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.22))
                    Capsule().fill(.primary.opacity(0.32))
                        .frame(width: width * CGFloat(min(1, clock.buffered / max(duration, 0.001))))
                    Capsule().fill(.primary).frame(width: x)
                    let diameter: CGFloat = scrub == nil ? 0 : 18
                    Circle().fill(.primary).frame(width: diameter, height: diameter)
                        .offset(x: min(width - diameter, max(0, x - diameter / 2)))
                }
                .frame(height: scrub == nil ? 4 : 8)
                .offset(y: scrub == nil ? -2 : -4)
                .animation(.smooth(duration: 0.2), value: scrub == nil)
                .frame(width: width, height: 44)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($scrub) { drag, value, _ in
                        value = Self.target(drag.location.x, width: width, duration: duration)
                    }
                    .onEnded { drag in
                        if duration > 0 { player.seek(to: Self.target(drag.location.x, width: width, duration: duration)) }
                    })
            }.frame(height: 40)
            HStack {
                Text(formatTime(position))
                Spacer()
                Text("−" + formatTime(duration - position))
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.72)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(T("Позиція"))
        .accessibilityValue(formatTime(position) + " / " + formatTime(duration) + (player.isBuffering ? ", " + T("Буферизація…") : ""))
        .accessibilityAdjustableAction { direction in
            guard duration > 0 else { return }
            player.seek(to: min(duration, max(0, position + (direction == .increment ? 10 : -10))))
        }
    }

    private static func target(_ x: CGFloat, width: CGFloat, duration: Double) -> Double {
        min(1, max(0, Double(x / width))) * duration
    }
}
