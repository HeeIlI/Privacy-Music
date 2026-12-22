import AVFoundation
import SwiftUI

/// The panels replace only the artwork. The scrubber and transport remain usable on every tab.
struct PhonePlayer: View {
    private enum Panel: Hashable { case queue, lyrics, related, about }
    @State private var externalOutput = Self.hasExternalOutput
    private enum Sheet: Identifiable {
        case actions(Track), credit(PlayerCredit)
        var id: String {
            switch self {
            case .actions(let track): return track.id
            case .credit(let target): return target.id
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
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var artworkImage: UIImage?
    private struct Preview: Identifiable {
        let id = UUID()
        let title: String
        let image: UIImage
    }
    @State private var preview: Preview?
    @State private var lyricOffset = 0
    private var lyricKey: String? { player.current.map { $0.videoId ?? $0.id } }
    @Namespace private var art
    /// The song the large picture (backdrop, zoom) belongs to.
    @State private var artworkID: String?
    var palette = PhonePalette()
    @AppStorage("phone.offline") private var offline = false
    @AppStorage(Customize.backgroundKey) private var playerBackground = "cover"
    private var remote: Bool { player.current?.isRemote == true }
    private var canSuggest: Bool { remote && !offline }

    /// `startsWithQueue` is for the screenshot tests.
    init(startsWithQueue: Bool = false) {
        _panel = State(initialValue: startsWithQueue ? .queue : nil)
    }

    var body: some View {
        PlayerColumnLayout(panel: panel != nil) {
            header.contentShape(Rectangle()).simultaneousGesture(closeSwipe).phoneReveal(panel == nil)
            media
            ZStack {
                if let track = player.current {
                    title(track).id(track.id).transition(.phoneFade)
                }
            }
            .animation(PM.quick, value: player.current?.id)
            .phoneReveal(panel == nil)
            PhonePlayerTimeline(clock: player.clock)
                .fixedSize(horizontal: false, vertical: true)
                .id(player.current?.id)
            transport
            tabs
        }
        .buttonStyle(.plain)
        .background { backdrop }
        .preferredColorScheme(palette.mode)
        .task(id: player.current?.id) {
            guard let track = player.current else { return }
            // No empty frame between songs: the old picture stays until the next one is read.
            if let small = CoverMemory.hit(track.thumbnail) { artworkImage = small; artworkID = track.id }
            let image = await PlayerCoverPage.load(track)
            guard !Task.isCancelled else { return }
            if image != nil || artworkID != track.id { artworkImage = image }
            artworkID = track.id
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
                if playerBackground == "gradient" && !solid && !limited {
                    LinearGradient(colors: [palette.bright.opacity(palette.dark ? 0.35 : 0.22), palette.base],
                                   startPoint: .top, endPoint: .bottom)
                }
                if playerBackground == "cover" && palette.ambient && !solid && !limited, let image = artworkImage {
                    ZStack {
                    let side = max(proxy.size.width, proxy.size.height)
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: 96, height: 96)
                        .blur(radius: 7 + palette.blur / 8)
                        .drawingGroup()
                        .scaleEffect(side / 80)
                        .opacity(palette.dark ? 0.65 : 0.37)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                    }
                    .id(ObjectIdentifier(image)).transition(.phoneFade)
                    LinearGradient(colors: [palette.base.opacity(0.25), palette.base.opacity(0.1), palette.base.opacity(0.95)],
                                   startPoint: .top, endPoint: .bottom)
                }
            }
        }
        .animation(PM.standard, value: artworkImage.map { ObjectIdentifier($0) })
        .ignoresSafeArea().allowsHitTesting(false)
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

    private var header: some View {
        ZStack {
            Capsule().fill(Color.secondary.opacity(0.5)).frame(width: 36, height: 5).accessibilityHidden(true)
            HStack {
                Button { dismiss() } label: { icon("chevron.down").opticalWidth(glyph("chevron.down", 20)) }
                    .accessibilityLabel(T("Закрити"))
                Spacer()
                more
            }
        }.frame(height: PD.hit)
    }

    /// The cover carousel, or the open panel with its small heading.
    private var media: some View {
        ZStack {
            if let track = player.current, let panel {
                VStack(spacing: PD.tight) {
                    heading(track)
                    ZStack {
                        panelContents(panel, track: track)
                            .padding(.horizontal, panel == .queue ? 0 : PD.playerMargin)
                            .id(panel).transition(.phoneFade)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .transition(reduceMotion ? .phoneFade : .offset(y: PD.gap + PD.tight / 2).combined(with: .opacity))
            } else {
                GeometryReader { proxy in
                    artwork(side: max(0, min(proxy.size.height, proxy.size.width - 2 * PD.playerMargin)))
                        .frame(width: proxy.size.width, height: proxy.size.height)
                }
                .transition(.phoneFade)
            }
        }
    }

    private func heading(_ track: Track) -> some View {
        HStack(spacing: PD.gap) {
            PhonePlayerHeading(track: track, showCover: { show(nil) }, namespace: reduceMotion ? nil : art,
                               open: { sheet = .credit($0) })
            if let song = MusicLibrary.song(from: track) {
                PhonePlayerRating(song: song, negative: false).opticalWidth(glyph("heart", 22))
            }
            more
        }
        .padding(.horizontal, PD.playerMargin)
        .contentShape(Rectangle())
        // A swipe down on the heading brings the cover back.
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
            let delta = drag.translation
            if delta.height > 40, delta.height > abs(delta.width) * 1.5 { show(nil) }
        })
    }

    private func zoom() {
        if let image = artworkImage, let track = player.current, artworkID == track.id {
            preview = Preview(title: track.displayTitle, image: image)
        }
    }

    @ViewBuilder private func artwork(side: CGFloat) -> some View {
        if reduceMotion {
            // No carousel: a swipe past 50 points changes the song with a fade.
            Button { zoom() } label: {
                ZStack {
                    if let track = player.current {
                        PlayerCoverPage(track: track, side: side).id(track.id).transition(.phoneFade)
                    }
                }
                .animation(PM.quick, value: player.current?.id)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(phoneText("Збільшити обкладинку", "Zoom artwork"))
            .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
                let delta = drag.translation
                if abs(delta.width) > abs(delta.height), abs(delta.width) > 50 {
                    if delta.width < 0 { player.next() } else { player.previousTrack() }
                } else if delta.height > 90, delta.height > abs(delta.width) * 1.5 {
                    dismiss()
                }
            })
        } else {
            PlayerCoverCarousel(namespace: art, side: side, tap: { zoom() })
                .simultaneousGesture(closeSwipe)
        }
    }

    private func title(_ track: Track) -> some View {
        HStack(spacing: PD.gap) {
            VStack(alignment: .leading, spacing: 2) { // optical: title and artist read as one block
                Text(track.displayTitle).font(.title2.bold()).lineLimit(textSize.isAccessibilitySize ? 2 : 1)
                PhonePlayerByline(track: track, album: remote && track.album != track.displayTitle ? track.album : nil,
                                  tight: true) { sheet = .credit($0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let song = MusicLibrary.song(from: track) {
                PhonePlayerRating(song: song, negative: false).opticalWidth(glyph("heart", 22))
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
        HStack(spacing: 0) {
            shuffle
            Spacer(minLength: 0)
            Button { player.previous() } label: { icon("backward.fill", size: 30).opticalWidth(glyph("backward.fill", 30)) }
                .accessibilityLabel(T("Попередня"))
            Spacer(minLength: 0)
            PlayPauseButton(size: 26)
                .foregroundStyle(palette.base).tint(palette.base)
                .frame(width: 60, height: 60)
                .background(Color.primary, in: Circle())
            Spacer(minLength: 0)
            Button { player.next() } label: { icon("forward.fill", size: 30).opticalWidth(glyph("forward.fill", 30)) }
                .disabled(!player.canAdvance).accessibilityLabel(T("Наступна"))
            Spacer(minLength: 0)
            repeatButton
        }
    }

    private static var hasExternalOutput: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs
            .contains { $0.portType != .builtInSpeaker && $0.portType != .builtInReceiver }
    }

    /// Bottom row as in Apple Music: lyrics, sound output and queue (suggestions live inside the queue).
    @ViewBuilder private var tabs: some View {
        let row = HStack(spacing: 0) {
            bottomButton(.lyrics, T("Текст"), "quote.bubble")
            Spacer(minLength: 0)
            // Our glyph under the system picker, which opens the output list. The computer link is in "•••".
            bottomIcon("airplay.audio", active: externalOutput)
                .accessibilityHidden(true)
                .overlay {
                    PhoneAudioRoutePicker(tint: .clear, activeTint: .clear)
                        .frame(width: PD.hit, height: PD.hit)
                        .accessibilityLabel("AirPlay")
                }
            Spacer(minLength: 0)
            bottomButton(.queue, T("Черга"), "list.bullet")
        }
        Group {
            if #available(iOS 26.0, *), palette.glass, !solid {
                GlassEffectContainer(spacing: 16) { row }
            } else { row }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: DispatchQueue.main)) { _ in externalOutput = Self.hasExternalOutput }
    }

    private func bottomButton(_ target: Panel, _ label: String, _ symbol: String) -> some View {
        let active = panel == target || (target == .queue && panel == .related)
        return Button { show(active ? nil : target) } label: { bottomIcon(symbol, active: active) }
            .accessibilityLabel(label)
            .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func bottomIcon(_ symbol: String, active: Bool) -> some View {
        Image(systemName: symbol).font(.system(size: 19, weight: .semibold))
            .frame(width: PD.hit, height: PD.hit)
            .background { if active { activeCircle } }
            .opticalWidth(PlayerGlyphs.width(symbol, size: 19, weight: .semibold))
    }

    @ViewBuilder private var activeCircle: some View {
        if #available(iOS 26.0, *), palette.glass, !solid {
            Color.clear.glassEffect(.regular.tint(palette.tint.opacity(0.35)).interactive(), in: Circle())
        } else {
            Circle().fill(Color.primary.opacity(0.14))
        }
    }

    private var more: some View {
        Button { if let track = player.current { sheet = .actions(track) } } label: {
            icon("ellipsis").opticalWidth(glyph("ellipsis", 20))
        }.accessibilityLabel(T("Додатково"))
    }

    private var repeatButton: some View {
        let symbol = player.repeatMode == .one ? "repeat.1" : "repeat"
        return Button { player.cycleRepeat() } label: {
            icon(symbol)
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(player.repeatMode == .off ? Color.primary : palette.tint)
                .background { mark(player.repeatMode != .off) }
                .animation(PM.quick, value: player.repeatMode)
                .opticalWidth(glyph(symbol, 20))
        }
        .accessibilityLabel(player.repeatMode == .one ? T("Повторювати цей трек") : player.repeatMode == .all ? T("Повторювати чергу / плейлист") : T("Повтор вимкнено"))
    }

    private var shuffle: some View {
        Button { player.toggleShuffle() } label: {
            icon("shuffle").foregroundStyle(player.shuffled ? palette.tint : Color.primary)
                .background { mark(player.shuffled) }
                .animation(PM.quick, value: player.shuffled)
                .opticalWidth(glyph("shuffle", 20))
        }.disabled(player.queue.count < 2)
        .accessibilityLabel(player.shuffled ? T("Перемішування увімкнено") : T("Перемішування вимкнено"))
    }

    /// The small round mark of a switched-on mode; it does not move the glyph.
    private func mark(_ on: Bool) -> some View {
        Circle().fill(Color.primary.opacity(on ? 0.15 : 0)).frame(width: 32, height: 32)
    }

    private func glyph(_ symbol: String, _ size: CGFloat) -> CGFloat {
        PlayerGlyphs.width(symbol, size: size, weight: .medium)
    }

    private func icon(_ symbol: String, size: CGFloat = 20) -> some View {
        Image(systemName: symbol).font(.system(size: size, weight: .medium))
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }

    private func show(_ next: Panel?) {
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : PM.sheet) { panel = next }
    }
}

private struct PhonePlayerByline: View {
    let track: Track
    var album: String? = nil
    /// Under a title in a row, where the full 44 points would push the two lines apart.
    var compact = false
    /// Full touch area, but layout sees only the line of text (J11.3).
    var tight = false
    let open: (PlayerCredit) -> Void

    private var overlap: CGFloat {
        tight ? min(0, (UIFont.preferredFont(forTextStyle: .subheadline).lineHeight - PD.hit) / 2) : 0
    }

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
            .padding(.vertical, overlap)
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
    /// The large cover flies into this small one (TR).
    var namespace: Namespace.ID? = nil
    let open: (PlayerCredit) -> Void

    var body: some View {
        HStack(spacing: PD.gap) {
            if let showCover {
                Button(action: showCover) { matched(CoverView(track: track, size: PD.rowArt)) }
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

    @ViewBuilder private func matched(_ cover: CoverView) -> some View {
        if let namespace { cover.matchedGeometryEffect(id: "art", in: namespace) } else { cover }
    }
}
