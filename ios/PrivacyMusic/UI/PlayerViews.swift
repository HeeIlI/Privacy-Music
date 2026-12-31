import AVKit
import SwiftUI

@available(iOS 26.0, *)
struct PlayerAccessory: View {
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    var palette = PhonePalette()
    let open: () -> Void

    var body: some View {
        MiniPlayer(open: open, accessory: true, inline: placement == .inline)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        // No backing of our own: the system's accessory is already the bar's glass, and a material plus the theme
        // colour over it made a matte dark slab (IMG_0988, IMG_1018). The list is faded under it by the scroll edge effect.
        // Only the glass slider thickens it, and at 100 % there is nothing here.
            .background { Capsule().fill(palette.base.opacity(0.8 * palette.opacity)) }
            .background { CoverTint(shape: Capsule()) }
    }
}

/// The colour of the playing cover under the mini-player's glass, in dark themes («Колір плеєра від обкладинки»).
private struct CoverTint<S: Shape>: View {
    let shape: S
    var palette = PhonePalette()
    @ObservedObject private var light = CoverLight.shared
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        if palette.ambient && palette.dark && !solid && !light.glows.isEmpty {
            shape.fill(Color(rgb: CoverColors.tint(light.glows)).opacity(0.38))
                .id(light.key).transition(.opacity)
        }
    }
}

/// The bar above the tab bar while something is loaded.
struct MiniPlayer: View {
    @EnvironmentObject private var player: PlayerController
    let open: () -> Void
    var accessory = false
    var inline = false
    /// In the app's own dock: a capsule of the tab bar's width in every style.
    var docked = false
    var palette = PhonePalette()
    @AppStorage(PrivateSession.key) private var privateUntil = 0.0
    @Environment(PlayerTransition.self) private var transition: PlayerTransition?
    /// A finger is pulling the player up out of this bar.
    @State private var lifting = false
    @GestureState private var touching = false
    private var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    private var compact: Bool { phone && (inline || palette.compact) }

    var body: some View {
        bar.task(id: "\(LibraryTone.key(player.current) ?? "")|\(palette.current.bg)|\(palette.dark)") {
            if phone { CoverLight.shared.follow(player.current, base: palette.current.bg, dark: palette.dark) }
        }
    }

    @ViewBuilder private var bar: some View {
        if accessory {
            phoneContent.dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        } else if docked {
            phoneContent
                .frame(minHeight: palette.dense ? 52 : 56)
                .overlay(alignment: .bottom) { progress.padding(.horizontal, 16).padding(.bottom, 1).opacity(0.7) }
                .modifier(DockGlass())
                .background { CoverTint(shape: Capsule()) }
                .shadow(color: .black.opacity(0.14), radius: 10, y: 3)
        } else if phone {
            if palette.dense {
                phoneContent
                    .background(.regularMaterial)
                    .background { CoverTint(shape: Rectangle()) }
                    .background(palette.base)
                    .overlay(alignment: .top) { progress }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { measure($0) }
            } else {
                phoneContent
                    .overlay(alignment: .bottom) { progress.padding(.horizontal, 18).padding(.bottom, 1).opacity(0.7) }
                    .phoneGlass(radius: PD.cardRadius)
                    .background { CoverTint(shape: RoundedRectangle(cornerRadius: PD.cardRadius, style: .continuous)) }
                    .shadow(color: .black.opacity(0.14), radius: 10, y: 3)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { measure($0) }
                    .padding(.horizontal, 10).padding(.vertical, 5)
            }
        } else {
            content.padding(.horizontal, 16).padding(.vertical, 8)
                .background(.bar).overlay(alignment: .top) { Divider() }
        }
    }

    private func measure(_ frame: CGRect) {
        if !frame.isEmpty { transition?.miniFrame = frame }
    }

    private var phoneContent: some View {
        content
            .padding(.leading, accessory ? 12 : 10).padding(.trailing, accessory ? 8 : 6).padding(.vertical, accessory ? 0 : (compact ? 2 : 4))
            .buttonStyle(.plain)
            .simultaneousGesture(swipe)
            .onChange(of: touching) { _, now in
                // The system cancelled the drag, which never calls `onEnded`.
                if !now { DispatchQueue.main.async { if lifting { lifting = false; transition?.cancelDrag() } } }
            }
    }

    /// Sideways changes the song; upwards the large player follows the finger.
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 16, coordinateSpace: .global)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { drag in
                let delta = drag.translation
                guard phone, let transition else { return }
                if !lifting {
                    guard delta.height < -16, -delta.height > abs(delta.width) else { return }
                    transition.still = UIAccessibility.isReduceMotionEnabled
                    lifting = true
                }
                transition.drag(by: delta.height)
            }
            .onEnded { drag in
                let delta = drag.translation
                if lifting {
                    lifting = false
                    transition?.endDrag(velocity: drag.velocity.height)
                } else if abs(delta.width) > abs(delta.height), abs(delta.width) > 45 {
                    if delta.width < 0 { player.next() } else { player.previous() }
                } else if delta.height < -40 { open() }
            }
    }

    @ViewBuilder private var progress: some View {
        if phone, let transition, transition.shown && !transition.moving {
            MiniProgress(position: player.clock.position, duration: player.duration)
        } else {
            MiniClock(clock: player.clock, duration: player.duration)
        }
    }

    private var titleText: some View {
        Text(player.current?.displayTitle ?? "").font(.subheadline.weight(.semibold)).lineLimit(1)
    }
    private var artistText: some View {
        Text(player.current?.displayArtist ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
    }

    private var content: some View {
        HStack(spacing: phone ? 1 : 8) {
            Button(action: open) {
                HStack(spacing: inline ? 6 : 10) {
                    CoverView(track: player.current, size: accessory || compact ? 32 : 40)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { transition?.miniCover = $0 }
                        .modifier(MiniCoverHandoff())
                    // By the height there really is: the accessory placement can lag behind the tab bar.
                    ViewThatFits(in: .vertical) {
                        VStack(alignment: .leading, spacing: 2) { titleText; artistText } // optical: two-line label
                        titleText
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { transition?.miniTitle = $0 }
                    if PrivateSession.active(privateUntil) {
                        Image(systemName: "eye.slash.fill").font(.caption).foregroundStyle(.secondary)
                            .accessibilityLabel(T("Приватний сеанс"))
                    }
                }
                .contentShape(Rectangle())
                .expiresPrivateSession()
            }
            .buttonStyle(.plain)
            if phone && palette.dense && !inline && !accessory {
                Button { player.previous() } label: {
                    Image(systemName: "backward.end.fill").font(.system(size: 19)).frame(width: 44, height: 44)
                }.accessibilityLabel(T("Попередня"))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { transition?.miniPrevious = $0 }
                .onDisappear { transition?.miniPrevious = .zero }
            }
            PlayPauseButton(size: 20)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { transition?.miniPlay = $0 }
            Button { player.next() } label: { Image(systemName: phone && palette.dense ? "forward.end.fill" : "forward.fill").font(.system(size: 18)).frame(width: 40, height: 40) }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { transition?.miniNext = $0 }
                .disabled(!player.canAdvance)
                .accessibilityLabel(T("Наступна"))
        }
    }
}

private struct MiniCoverHandoff: ViewModifier {
    @Environment(PlayerTransition.self) private var model: PlayerTransition?

    func body(content: Content) -> some View {
        let carried = model?.moving == true && model?.still == false && model?.coverReady == true
        content.opacity(carried ? 0 : 1).animation(nil, value: carried)
    }
}

/// The docked mini player wears the tab bar's glass: the system bar is always the regular kind, so this is too,
/// with the theme's colour only as far as the glass slider asks (IMG_0988).
/// A warm phone, «Зменшити прозорість», more contrast, glass switched off and iOS 17–18 keep the app's own surface.
private struct DockGlass: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.phoneLimited) private var limited
    var palette = PhonePalette()

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), palette.glass, !solid, contrast != .increased {
            let glass = palette.opacity > 0.01 ? Glass.regular.tint(palette.glassTint(minimum: 0)) : Glass.regular
            content.glassEffect(limited || reduceMotion ? glass : glass.interactive(), in: Capsule())
        } else {
            content.phoneGlass(radius: 28, interactive: true)
        }
    }
}

/// Play/pause. It shows the person's intent at once. A start or a stall that takes longer than a moment draws a
/// turning ring around the button (owner 23.12: «пауза на 0:00» looked like a frozen player).
struct PlayPauseButton: View {
    @EnvironmentObject private var player: PlayerController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let size: CGFloat
    @State private var loading = false

    var body: some View {
        Button { player.togglePlayPause() } label: {
            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: size))
                .contentTransition(.symbolEffect(.replace))
                .animation(PM.quick, value: player.isPlaying)
                .frame(width: size * 2, height: size * 2)
                .overlay {
                    if loading { LoadingRing(diameter: size * 2, reduceMotion: reduceMotion).transition(.opacity) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .task(id: player.isPlaying && player.isBuffering) {
            guard player.isPlaying && player.isBuffering else {
                if loading { withAnimation(PM.soft) { loading = false } }
                return
            }
            // A quick start shows nothing; only a wait the person would notice.
            try? await Task.sleep(for: .milliseconds(900))
            if !Task.isCancelled { withAnimation(PM.soft) { loading = true } }
        }
        .accessibilityLabel(player.isPlaying ? T("Пауза") : T("Відтворити"))
        .accessibilityValue(player.isBuffering ? T("Буферизація…") : "")
    }
}

/// A thin faint ring with a soft light going round it while audio is loading; with Reduce Motion only the ring.
struct LoadingRing: View {
    let diameter: CGFloat
    let reduceMotion: Bool
    @State private var turned = false

    var body: some View {
        Circle()
            .stroke(AngularGradient(colors: [.primary.opacity(reduceMotion ? 0.22 : 0.06), .primary.opacity(reduceMotion ? 0.22 : 0.38),
                                             .primary.opacity(reduceMotion ? 0.22 : 0.06)], center: .center),
                    lineWidth: max(1.5, diameter / 40))
            .frame(width: diameter, height: diameter)
            .rotationEffect(.degrees(turned ? 360 : 0))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(PM.spin) { turned = true }
            }
            .accessibilityHidden(true)
    }
}

struct NowPlayingView: View {
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var scrub: Double?
    @State private var showQueue = false
    @State private var showLyrics = false
    @State private var showEq = false

    var body: some View {
        if UIDevice.current.userInterfaceIdiom == .phone {
            PhonePlayer()
        } else {
            tablet
        }
    }

    private var tablet: some View {
        NavigationStack {
            tabletPlayer
            .sheet(isPresented: $showQueue) { NavigationStack { QueueView() }.phoneSheet() }
            .sheet(isPresented: $showLyrics) { if let t = player.current { LyricsSheet(track: t).phoneSheet() } }
            .sheet(isPresented: $showEq) { EqualizerSheet().phoneSheet() }
            .sheet(item: $music.addToPlaylist) { pick in AddToPlaylistSheet(songs: pick.songs) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "chevron.down") }
                        .accessibilityLabel(T("Закрити"))
                }
            }
        }
    }

    private var tabletPlayer: some View {
        VStack(spacing: 28) {
            Spacer(minLength: 0)
            CoverView(track: player.current, size: 280)
                .shadow(radius: 12, y: 6)
            VStack(spacing: 6) {
                Text(player.current?.displayTitle ?? T("Нічого не відтворюється"))
                    .font(.title2.bold()).multilineTextAlignment(.center).lineLimit(2)
                Text(player.current?.displayArtist ?? "")
                    .font(.body).foregroundStyle(.secondary).lineLimit(1)
            }
            VStack(spacing: 4) {
                Slider(value: Binding(get: { min(scrub ?? player.position, upperBound) }, set: { scrub = $0 }),
                       in: 0...upperBound) { editing in
                    if !editing, let target = scrub {
                        player.seek(to: target)
                        scrub = nil
                    }
                }
                .disabled(player.current == nil)
                .accessibilityLabel(T("Позиція"))
                HStack {
                    Text(formatTime(scrub ?? player.position))
                    Spacer()
                    Text(formatTime(player.duration))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            HStack(spacing: 44) {
                Button { player.previous() } label: { Image(systemName: "backward.fill").font(.system(size: 30)) }
                    .accessibilityLabel(T("Попередня"))
                PlayPauseButton(size: 40)
                Button { player.next() } label: { Image(systemName: "forward.fill").font(.system(size: 30)) }
                    .disabled(!player.canAdvance)
                    .accessibilityLabel(T("Наступна"))
            }
            HStack(spacing: 40) {
                // Like (YouTube Music songs), repeat (off → the whole queue → this track), the queue.
                if let song = player.current.flatMap(MusicLibrary.song(from:)) {
                    Button { music.toggleLike(song) } label: {
                        Image(systemName: music.isLiked(song.id) ? "hand.thumbsup.fill" : "hand.thumbsup").font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(music.isLiked(song.id) ? Color.accentColor : Color.secondary)
                    }
                    .accessibilityLabel(T("Подобається"))
                }
                Button { player.cycleRepeat() } label: {
                    Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat").font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(player.repeatMode == .off ? Color.secondary : Color.accentColor)
                }
                .accessibilityLabel(player.repeatMode == .one ? T("Повторювати цей трек") : player.repeatMode == .all ? T("Повторювати чергу / плейлист") : T("Повтор вимкнено"))
                Button { showQueue = true } label: {
                    Image(systemName: "list.bullet").font(.system(size: 22, weight: .semibold)).foregroundStyle(Color.secondary)
                }
                .accessibilityLabel(T("Черга"))
            }
            HStack(spacing: 40) {
                if player.current?.isRemote == true {
                    Button { showLyrics = true } label: {
                        Image(systemName: "quote.bubble").font(.system(size: 22, weight: .semibold)).foregroundStyle(Color.secondary)
                    }
                    .accessibilityLabel(T("Текст"))
                    if let song = player.current.flatMap(MusicLibrary.song(from:)) {
                        Button { music.addToPlaylist = MusicLibrary.Pick(songs: [song]) } label: {
                            Image(systemName: "text.badge.plus").font(.system(size: 22, weight: .semibold)).foregroundStyle(Color.secondary)
                        }
                        .accessibilityLabel(T("Додати до плейлиста"))
                    }
                }
                Button { showEq = true } label: {
                    Image(systemName: "slider.vertical.3").font(.system(size: 22, weight: .semibold)).foregroundStyle(Color.secondary)
                }
                .accessibilityLabel(T("Еквалайзер"))
            }
            .buttonStyle(.plain)
            .disabled(player.current == nil)
            Spacer(minLength: 0)
        }
        .padding(24)
    }

    private var upperBound: Double { max(player.duration, 1) }
}

/// A whole menu row that opens the system's output list: our own drawing under an invisible picker.
struct PhoneAudioRouteRow: View {
    @State private var output = Self.current

    private static var current: String {
        guard let port = AVAudioSession.sharedInstance().currentRoute.outputs.first else { return "" }
        // The phone's own speaker is named by the system in English: «Speaker» (IMG_1039).
        if port.portType == .builtInSpeaker, UIDevice.current.userInterfaceIdiom == .phone { return T("Динамік iPhone") }
        return port.portName
    }

    var body: some View {
        ZStack {
            PhoneStateRow(title: T("Пристрій виводу звуку"), symbol: "airplay.audio", state: output)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            PhoneAudioRoutePicker(tint: .clear, activeTint: .clear)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel(T("Пристрій виводу звуку"))
                .accessibilityValue(output)
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: DispatchQueue.main)) { _ in output = Self.current }
    }
}

struct PhoneAudioRoutePicker: UIViewRepresentable {
    var tint: UIColor = .label
    var activeTint: UIColor = .systemBlue

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false
        picker.tintColor = tint
        picker.activeTintColor = activeTint
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

struct QueueView: View {
    @EnvironmentObject private var player: PlayerController
    @State private var editMode: EditMode = .inactive

    var body: some View {
        Group {
            if player.queue.isEmpty {
                PhoneEmptyState(T("Черга порожня"), symbol: "list.bullet",
                                message: T("Торкніться пісні в медіатеці, щоб почати відтворення."))
            } else {
                List {
                    ForEach(Array(player.queue.enumerated()), id: \.offset) { i, track in
                        TrackRow(track: track, isCurrent: i == player.index, showsDuration: false)
                            .contentShape(Rectangle())
                            .onTapGesture { player.jump(to: i) }
                            .deleteDisabled(i == player.index)
                    }
                    .onDelete { player.remove(at: $0) }
                    .onMove { player.move(from: $0, to: $1) }
                    .phoneRows()
                }
                .safeAreaPadding(.bottom, 72)
                .environment(\.editMode, $editMode)
                .toolbar {
                    if editMode == .active {
                        ToolbarItem(placement: .confirmationAction) { Button(T("Готово")) { editMode = .inactive } }
                    } else {
                        ToolbarItem(placement: .primaryAction) { Button(T("Редагувати")) { editMode = .active } }
                    }
                }
            }
        }
        .navigationTitle(T("Черга")).phonePageTitle()
    }
}

private struct MiniClock: View {
    @ObservedObject var clock: PlaybackClock
    let duration: Double
    var body: some View { MiniProgress(position: clock.position, duration: duration) }
}

private struct MiniProgress: View {
    let position: Double
    let duration: Double
    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(.primary)
                .frame(width: proxy.size.width * CGFloat(min(1, max(0, position / max(1, duration)))))
        }.frame(height: 2).accessibilityHidden(true)
    }
}
