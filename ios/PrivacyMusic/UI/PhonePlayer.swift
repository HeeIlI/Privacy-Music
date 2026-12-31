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
    @Environment(\.playerClose) private var playerClose
    @Environment(PlayerTransition.self) private var transition: PlayerTransition?
    /// Whether the drag now going on pulls the player down; nil until it has moved enough to tell.
    @State private var pulling: Bool?
    @GestureState private var touching = false
    /// Where this column stands on the screen, for the cover that flies in from the mini player.
    @State private var origin = CGPoint.zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var solid
    @State private var panel: Panel?
    @State private var queueEditing = false
    /// The queue is built while the cover still stands, so opening it does not build a list mid-flight.
    @State private var listsReady = false
    @State private var listsBuild = 0
    @State private var relatedRefresh = 0
    @State private var sheet: Sheet?
    private enum AfterMenu { case credit(PlayerCredit), about, mix, command(() -> Void) }
    @State private var afterMenu: AfterMenu?
    @Environment(\.phoneLimited) private var limited
    @ObservedObject private var light = CoverLight.shared
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.displayScale) private var displayScale
    @State private var artworkImage: UIImage?

    private func currentPicture(_ track: Track) -> UIImage? {
        if artworkID == track.id, let artworkImage { return artworkImage }
        let side = CoverMemory.pixels(transition?.miniCover.width ?? 0, scale: displayScale)
        let address = ClipCovers.shared.known(track) ?? track.thumbnail
        return CoverMemory.hit(CoverView.key(address: address, id: track.id, side: side))
            ?? CoverMemory.hit(track.thumbnail)
    }
    private struct Preview: Identifiable {
        let id = UUID()
        let title: String
        let image: UIImage
    }
    @State private var preview: Preview?
    @State private var lyricOffset = 0
    private var lyricKey: String? { player.current.map { $0.videoId ?? $0.id } }
    /// The one cover that travels between the large place and the small one (F5+). The two places only report
    /// where they are and stay empty while it flies.
    @State private var largeSlot = CGRect.zero
    @State private var smallSlot = CGRect.zero
    @State private var flying = false
    @State private var flightProgress: CGFloat = 0
    @State private var flight = 0
    @State private var pendingPanel: Panel?
    @State private var panelQueued = false
    @AppStorage(Customize.coverShapeKey) private var coverShape = "rounded"
    /// The song the large picture (backdrop, zoom) belongs to.
    @State private var artworkID: String?
    var palette = PhonePalette()
    /// The mix panel: from the pill at the top, and from «•••» once that menu has closed.
    @State private var mixPanel = false
    @StateObject private var heartPicker = HeartPicker()
    @AppStorage("phone.offline") private var offline = false
    @AppStorage(Customize.backgroundKey) private var playerBackground = "cover"
    private var remote: Bool { player.current?.isRemote == true }
    private var canSuggest: Bool { remote && !offline }

    /// `startsWithQueue` is for the screenshot tests.
    init(startsWithQueue: Bool = false) {
        _panel = State(initialValue: startsWithQueue ? .queue : nil)
    }

    /// The host removes the entire subtree at rest. Defer optional work during either flight.
    private var moving: Bool { transition?.moving == true }
    @State private var checkedAutoLyrics = false

    var body: some View {
        let _ = Diag.mark("player")
        #if DEBUG
        let _ = BodyChanges.on ? Self._printChanges() : ()
        #endif
        return PlayerColumnLayout(panel: panel != nil) {
            header.contentShape(Rectangle()).simultaneousGesture(closeSwipe).modifier(PlayerChrome(shown: panel == nil))
                .modifier(PlayerReveal())
            media
            ZStack {
                if let track = player.current {
                    title(track).id(track.id).transition(.phoneFade)
                }
            }
            .animation(PM.quick, value: player.current?.id)
            .modifier(PlayerChrome(shown: panel == nil))
            PhonePlayerTimeline(clock: player.clock)
                .fixedSize(horizontal: false, vertical: true)
                .id(player.current?.id)
                .modifier(PlayerReveal())
            transport
            tabs.modifier(PlayerReveal())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topLeading) { flyingCover }
        .overlay(alignment: .topLeading) { openingCover }
        .overlay { HeartPickerPanel(picker: heartPicker) }
        .overlay(alignment: .top) { HeartToastView(picker: heartPicker) }
        .environment(\.heartPicker, heartPicker)
        .coordinateSpace(name: "player")
        .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { origin = $0 }
        .onChange(of: touching) { _, now in
            // The system cancelled the drag, which never calls `onEnded`.
            if !now { DispatchQueue.main.async { if pulling == true { pulling = nil; transition?.cancelDrag() } } }
        }
        .background { backdrop.modifier(PlayerBacking()) }
        .onChange(of: activeSlot.width > 0 && !flying, initial: true) { _, ready in
            transition?.coverReady = ready
        }
        .preferredColorScheme(palette.mode)
        // Also from here: the mini player under the open player may not be redrawn. By the cover, so that a swapped
        // version of the song counts too; a second call for the same cover does nothing.
        .task(id: "\(LibraryTone.key(player.current) ?? "")|\(palette.current.bg)|\(palette.dark)") {
            CoverLight.shared.follow(player.current, base: palette.current.bg, dark: palette.dark)
        }
        .task(id: player.current?.id) {
            guard let track = player.current else { return }
            if let small = currentPicture(track) { artworkImage = small; artworkID = track.id }
            let image = await PlayerCoverPage.load(track)
            guard !Task.isCancelled else { return }
            if image != nil || artworkID != track.id { artworkImage = image }
            artworkID = track.id
        }
        .task(id: moving) {
            // Once, as the player opens.
            guard !moving, !checkedAutoLyrics else { return }
            checkedAutoLyrics = true
            guard UserDefaults.standard.bool(forKey: "phone.lyrics.auto"), panel == nil, let track = player.current,
                  await PhonePlayerLyrics.exists(track, player: player),
                  !Task.isCancelled, panel == nil, player.current?.id == track.id else { return }
            show(.lyrics)
        }
        .onChange(of: lyricOffset) { _, value in
            if let key = lyricKey { LyricOffsets.save(value, for: key) }
        }
        .onChange(of: player.current?.id, initial: true) { _, _ in
            lyricOffset = lyricKey.map { LyricOffsets.load($0) } ?? 0
            // The actions sheet was opened for the previous song.
            if case .actions? = sheet { sheet = nil }
        }
        .onDisappear {
            flight += 1
            flying = false
            panelQueued = false
            pendingPanel = nil
        }
        .onChange(of: player.current == nil) { _, empty in if empty { close() } }
        // «Схожі» are asked for ahead while the queue is open, but music goes first: not while the song is not
        // sounding yet, nor while it plays from the start of its file with the rest still coming (MediaFirst.busy).
        // Another song or list cancels the wait.
        .task(id: panel == .queue && canSuggest ? player.current?.videoId : nil) {
            guard panel == .queue, canSuggest, let id = player.current?.videoId else { return }
            try? await Task.sleep(for: .seconds(0.7 / PM.rate)) // the panel's own movement
            while !Task.isCancelled, player.isBuffering || MediaFirst.busy {
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            guard !Task.isCancelled, !PhonePolicy.offline else { return }
            _ = await PhoneRelatedStore.shared.first(videoID: id, seed: player.seedID,
                                                     hidden: Set(PhoneTaste.shared.hidden.map(\.id)))
        }
        .onChange(of: canSuggest) { _, online in
            if !online && (panel == .related || pendingPanel == .related) { show(nil) }
        }
        .fullScreenCover(item: $preview) { art in
            PhonePlayerArt(title: art.title, image: art.image)
        }
        .sheet(item: $sheet, onDismiss: finishMenu) { destination in
            switch destination {
            case .actions(let track):
                // The player swaps the menu for the page: a page over the menu brought the menu back when closed.
                PhonePlayerActions(track: track, route: { openCredit($0); return true }, showInfo: {
                    leaveMenu(.about)
                }, openMix: { leaveMenu(.mix) }, afterDismiss: { leaveMenu(.command($0)) })
                .phoneSheet()
            case .credit(let target): PlayerCreditPage(credit: target).phoneSheet()
            }
        }
        .sheet(item: Binding(get: { sheet == nil && transition?.shown != false ? music.addToPlaylist : nil },
                             set: { music.addToPlaylist = $0 })) { pick in
            AddToPlaylistSheet(songs: pick.songs)
        }
        .sheet(isPresented: $mixPanel) { MixSheet().phoneSheet() }
    }

    private var backdrop: some View {
        GeometryReader { proxy in
            ZStack {
                palette.base
                if playerBackground == "gradient" && !solid {
                    LinearGradient(colors: [palette.bright.opacity(palette.dark ? 0.35 : 0.22), palette.base],
                                   startPoint: .top, endPoint: .bottom)
                }
                if playerBackground == "cover" && palette.ambient && !solid {
                    if let ground = light.ground {
                        // A still picture made once per song, so it stays on a warm phone too.
                        Image(uiImage: ground).resizable().interpolation(.medium).scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height).clipped()
                            .id(light.key).transition(.opacity)
                        LinearGradient(stops: [.init(color: .clear, location: 0.55),
                                               .init(color: palette.base.opacity(0.45), location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                    } else if !limited, let track = player.current, let image = currentPicture(track) {
                        let side = max(proxy.size.width, proxy.size.height)
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: 96, height: 96)
                            .blur(radius: 7 + palette.blur / 8)
                            .drawingGroup()
                            .scaleEffect(side / 80)
                            .opacity(palette.dark ? 0.65 : 0.37)
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .clipped()
                            .id(ObjectIdentifier(image)).transition(.phoneFade)
                        LinearGradient(colors: [palette.base.opacity(0.25), palette.base.opacity(0.1),
                                                palette.base.opacity(0.95)],
                                       startPoint: .top, endPoint: .bottom)
                    }
                }
                // Over the cover's ground, under the artwork and the controls (S1).
                SnowLayer(inPlayer: true)
            }
        }
        .animation(PM.standard, value: artworkImage.map { ObjectIdentifier($0) })
        .ignoresSafeArea().allowsHitTesting(false)
    }

    private func close() {
        if let playerClose { playerClose() } else { dismiss() }
    }

    private var activeSlot: CGRect {
        if panel != nil { return smallSlot }
        let margin = player.isPlaying ? CGFloat.zero : largeSlot.width * 0.07
        return largeSlot.insetBy(dx: margin, dy: margin)
    }

    private var arriving: Bool {
        guard let transition else { return false }
        return transition.moving && !transition.still && transition.miniCover.width > 0 && activeSlot.width > 0
    }

    @ViewBuilder private var openingCover: some View {
        if arriving, !flying, let transition, let track = player.current {
            OpeningCover(model: transition, large: activeSlot, origin: origin,
                         largeRadius: panel != nil ? PD.rowArtRadius : (coverShape == "square" ? 0 : PD.heroRadius),
                         track: track, image: currentPicture(track))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// Closes the player and shows the page in the open tab, when nothing has to be chosen first.
    private func leaveMenu(_ next: AfterMenu) {
        guard afterMenu == nil else { return }
        afterMenu = next
        sheet = nil
    }

    private func finishMenu() {
        let next = afterMenu
        afterMenu = nil
        guard transition?.shown != false, sheet == nil, let next else { return }
        switch next {
        case .credit(let credit): openCredit(credit)
        case .about: show(.about)
        case .mix: mixPanel = true
        case .command(let perform): perform()
        }
    }

    private func openCredit(_ credit: PlayerCredit) {
        if sheet != nil { leaveMenu(.credit(credit)); return }
        guard let transition, PlayerRouter.shared.takes(credit, offline: offline) else {
            sheet = .credit(credit)
            return
        }
        transition.pendingCredit = credit
        close()
    }

    /// The player follows the finger down; let go far or fast enough, it closes.
    private var closeSwipe: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { drag in
                let delta = drag.translation
                guard let transition, playerClose != nil else { return }
                if pulling == nil { pulling = delta.height > 0 && delta.height > abs(delta.width) * 1.5 }
                if pulling == true { transition.drag(by: delta.height) }
            }
            .onEnded { drag in
                defer { pulling = nil }
                let delta = drag.translation
                if let transition, playerClose != nil {
                    guard pulling == true else { return }
                    transition.endDrag(velocity: drag.velocity.height)
                } else if delta.height > 90, delta.height > abs(delta.width) * 1.5 {
                    close()
                }
            }
    }

    /// The pill says something only while there is a coming pair, or a mix is being heard.
    private var showsMixPill: Bool {
        player.mixing || (MixSettings.active && player.queue.indices.contains(player.index + 1))
    }

    private var header: some View {
        ZStack {
            if !showsMixPill {
                Capsule().fill(Color.secondary.opacity(0.5)).frame(width: 36, height: 5).accessibilityHidden(true)
            }
            HStack(spacing: PD.tight) {
                Button { close() } label: { icon("chevron.down").opticalWidth(glyph("chevron.down", 20)) }
                    .accessibilityLabel(T("Закрити"))
                Spacer(minLength: 0)
                if showsMixPill { mixPill }
                Spacer(minLength: 0)
                more
            }
        }.frame(height: PD.hit)
    }

    private var mixPill: some View {
        let status = player.mixStatus
        let warns = !player.mixing && status.warns
        let colour = warns ? Color.orange : palette.tint
        return Button { mixPanel = true } label: {
            HStack(spacing: 6) {
                Image(systemName: warns ? "exclamationmark.triangle.fill" : "waveform.path")
                mixPillText(status)
            }
            .font(PT.tile)
            .lineLimit(1).minimumScaleFactor(0.8)
            .foregroundStyle(warns ? Color.orange : Color.primary)
            .padding(.horizontal, 14)
            .frame(height: PD.chipHeight)
            .background(Capsule().fill(colour.opacity(0.22)))
            .overlay(Capsule().strokeBorder(colour.opacity(0.55)))
            .frame(height: PD.hit)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("mix.pill")
    }

    @ViewBuilder private func mixPillText(_ status: MixStatus) -> some View {
        if player.mixing {
            Text(T("Мікшую → {0}", player.mixingTitle))
        } else if case .ready(let style) = status {
            // A timer only while there is a time to count down.
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(player.mixCountdown.map { T("Мікс · {0} за {1}", style, $0) } ?? style)
                    .monospacedDigit()
            }
        } else if case .blocked(let reason) = status {
            Text(T("Не спрацює — {0}", reason.text))
        } else {
            Text(status.chip)
        }
    }

    /// The cover carousel, and over it the open panel with its small heading. The carousel stays built while a
    /// panel is open, so on the way back it does not scroll in from the first page.
    private var media: some View {
        ZStack {
            GeometryReader { proxy in
                artwork(side: max(0, min(proxy.size.height, proxy.size.width - 2 * PD.playerMargin)))
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("player")) } action: { frame in
                        guard panel == nil else { return }
                        let side = max(0, min(frame.height, frame.width - 2 * PD.playerMargin))
                        largeSlot = CGRect(x: frame.midX - side / 2, y: frame.midY - side / 2, width: side, height: side)
                    }
            }
            .opacity(panel == nil && !flying && !arriving ? 1 : 0)
            .animation(reduceMotion ? PM.reduced : nil, value: panel == nil)
            .animation(nil, value: flying)
            .animation(nil, value: arriving)
            .allowsHitTesting(panel == nil)
            .accessibilityHidden(panel != nil)
            if let track = player.current, panel != nil || listsReady {
                VStack(spacing: PD.tight) {
                    heading(track)
                    if panel == .queue || panel == .related { queueBar.modifier(PlayerReveal()) }
                    ZStack {
                        if panel == nil || panel == .queue || panel == .related {
                            // Both lists stay built while either is open: the switch has no empty frame (F33.5).
                            PhonePlayerQueue(editing: $queueEditing)
                                .id(listsBuild)
                                .modifier(PanelSide(shown: panel == .queue, offset: -24, still: reduceMotion))
                            // Suggestions ask the network, so they wait until the person opens a list.
                            if panel != nil && (canSuggest || panel == .related) {
                                PhonePlayerRelated(track: track, refresh: relatedRefresh, shown: panel == .related)
                                    .padding(.horizontal, PD.playerMargin)
                                    .modifier(PanelSide(shown: panel == .related, offset: 24, still: reduceMotion))
                            }
                        } else if let panel {
                            panelContents(panel, track: track)
                                .padding(.horizontal, PD.playerMargin)
                                .id(panel).transition(.opacity)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .animation(PM.quick, value: panel)
                    .modifier(PlayerReveal())
                }
                .opacity(panel == nil ? 0 : 1)
                .animation(panel == nil ? PM.headingOut : PM.headingIn, value: panel == nil)
                .allowsHitTesting(panel != nil)
                .accessibilityHidden(panel == nil)
                .transition(reduceMotion ? .phoneFade : .asymmetric(
                    insertion: .opacity.animation(PM.headingIn),
                    removal: .opacity.animation(PM.headingOut)))
            }
        }
        .task(id: [panel == nil, moving]) {
            guard panel == nil, !moving, !listsReady else { return }
            await Task.yield()
            guard !Task.isCancelled else { return }
            // A fresh list each time, standing at the song that plays.
            listsBuild += 1
            listsReady = true
        }
    }

    @ViewBuilder private var flyingCover: some View {
        if flying, let track = player.current, largeSlot.width > 0 {
            let scale: CGFloat = player.isPlaying ? 1 : 0.86
            let large = largeSlot.insetBy(dx: largeSlot.width * (1 - scale) / 2, dy: largeSlot.height * (1 - scale) / 2)
            let small = smallSlot.width > 0 ? smallSlot
                : CGRect(x: PD.playerMargin, y: PlayerColumn.top + (PD.sheetRow - PD.rowArt) / 2,
                         width: PD.rowArt, height: PD.rowArt)
            PlayerFlyingCover(progress: flightProgress, large: large, small: small,
                              largeRadius: coverShape == "square" ? 0 : PD.heroRadius, track: track,
                              image: currentPicture(track))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func heading(_ track: Track) -> some View {
        HStack(spacing: PD.gap) {
            PhonePlayerHeading(track: track, showCover: { show(nil) }, coverHidden: flying || arriving,
                               // Only where it stands with the panel open: hidden in the closed layout it is lower, and
                               // the cover flew there and stood under the title.
                               coverFrame: { if panel != nil { smallSlot = $0 } }, open: { openCredit($0) })
            if let song = MusicLibrary.song(from: track) {
                PhonePlayerRating(song: song, negative: false).opticalWidth(glyph("heart", 22))
                    .modifier(PlayerReveal())
            }
            more.modifier(PlayerReveal())
        }
        .padding(.horizontal, PD.playerMargin)
        .contentShape(Rectangle())
        // A swipe down on the heading brings the cover back.
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
            guard !heartPicker.busy else { return }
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
                        PlayerCoverPage(track: track, side: side, closed: false, managed: true, supplied: currentPicture(track)).id(track.id).transition(.phoneFade)
                    }
                }
                .animation(PM.quick, value: player.current?.id)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(T("Збільшити обкладинку"))
            .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
                let delta = drag.translation
                if abs(delta.width) > abs(delta.height), abs(delta.width) > 50 {
                    if delta.width < 0 { player.next() } else { player.previousTrack() }
                } else if delta.height > 90, delta.height > abs(delta.width) * 1.5 {
                    close()
                }
            })
        } else {
            PlayerCoverCarousel(side: side, closed: moving, supplied: player.current.flatMap { currentPicture($0) },
                                tap: { zoom() })
                .simultaneousGesture(closeSwipe)
        }
    }

    private func title(_ track: Track) -> some View {
        HStack(spacing: PD.gap) {
            VStack(alignment: .leading, spacing: 2) { // optical: title and artist read as one block
                Text(track.displayTitle).font(.title2.bold()).lineLimit(textSize.isAccessibilitySize ? 2 : 1)
                PhonePlayerByline(track: track, album: remote && track.album != track.displayTitle ? track.album : nil,
                                  tight: true) { openCredit($0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(PlayerMatch(part: .title))
            if let song = MusicLibrary.song(from: track) {
                PhonePlayerRating(song: song, negative: false).opticalWidth(glyph("heart", 22)).modifier(PlayerReveal())
            }
        }
    }

    /// «Черга / Схожі» and the queue's menu. It does not fade with the lists under it, so there is only ever one.
    private var queueBar: some View {
        HStack(spacing: PD.gap) {
            if queueEditing {
                Text(T("Змінити порядок")).font(.headline)
                Spacer(minLength: 0)
                Button(T("Готово")) { withAnimation(PM.standard) { queueEditing = false } }
                    .font(.subheadline)
                    .buttonStyle(PMCapsule(prominent: true, small: true))
            } else {
                if canSuggest {
                    Picker("", selection: Binding(get: { panel ?? .queue }, set: { show($0) })) {
                        Text(T("Черга")).tag(Panel.queue)
                        Text(T("Схожі")).tag(Panel.related)
                    }.pickerStyle(.segmented)
                } else {
                    Spacer(minLength: 0)
                }
                // One "•••" only, in the heading (F35.9): here stands the action of the open list.
                if panel == .related {
                    RelatedRefreshButton(key: player.current?.videoId.map { PhoneRelatedStore.key(videoID: $0, seed: player.seedID) }) {
                        relatedRefresh += 1
                    }
                } else {
                    Button { withAnimation(PM.standard) { queueEditing = true } } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                    .buttonStyle(.pmIcon).accessibilityLabel(T("Змінити порядок"))
                }
            }
        }
        .frame(minHeight: PD.hit)
        .padding(.horizontal, PD.playerMargin)
    }

    @ViewBuilder private func panelContents(_ panel: Panel, track: Track) -> some View {
        switch panel {
        case .queue, .related: EmptyView() // built above, side by side
        case .lyrics: PhonePlayerLyrics(clock: player.clock, tenths: $lyricOffset, track: track).id(track.id)
        case .about: PhonePlayerInfo(track: track, open: { openCredit($0) }).id(track.id)
        }
    }

    /// Shuffle, previous, play, next, repeat on five equal columns; the bottom row's three circles stand under
    /// the first, third and fifth of them (variant A, chosen by the owner).
    private func column<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content().frame(maxWidth: .infinity)
    }

    private var transport: some View {
        HStack(spacing: 0) {
            column { shuffle.modifier(PlayerReveal()) }
            column {
                Button { player.previous() } label: { skip("backward.fill") }
                    .accessibilityLabel(T("Попередня")).modifier(PlayerMatch(part: .previous))
            }
            column {
                PlayPauseButton(size: 34)
                    .foregroundStyle(palette.base).tint(palette.base)
                    .frame(width: 76, height: 76)
                    .background(Color.primary, in: Circle())
                    .overlay {
                        ZStack {
                            if player.mixing {
                                Circle().strokeBorder(palette.tint, lineWidth: 3)
                                    .shadow(color: reduceMotion ? .clear : palette.tint.opacity(0.5), radius: 12)
                                    .padding(-5)
                                    .transition(.opacity)
                            }
                        }
                        .animation(PM.standard, value: player.mixing)
                        .allowsHitTesting(false)
                    }
                    .modifier(PlayerMatch(part: .play))
            }
            column {
                Button { player.next() } label: { skip("forward.fill") }
                    .disabled(!player.canAdvance).accessibilityLabel(T("Наступна")).modifier(PlayerMatch(part: .next))
            }
            column { repeatButton.modifier(PlayerReveal()) }
        }
    }

    private func skip(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 34, weight: .medium))
            .frame(width: 64, height: 64).contentShape(Rectangle())
    }

    private static var hasExternalOutput: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs
            .contains { [.airPlay, .carAudio, .HDMI].contains($0.portType) }
    }

    /// Bottom row as in Apple Music: lyrics, sound output and queue (suggestions live inside the queue).
    private var tabs: some View {
        HStack(spacing: 0) {
            column { bottomButton(.lyrics, T("Текст"), "quote.bubble") }
            column { Color.clear.frame(height: 1) }
            column {
                // Our glyph under the system picker, which opens the output list. The computer link is in "•••".
                // Headphones do not tint it: only a speaker, a car or a screen does.
                bottomIcon("airplay.audio", tint: externalOutput ? palette.tint : Color.primary)
                    .accessibilityHidden(true)
                    .overlay {
                        PhoneAudioRoutePicker(tint: .clear, activeTint: .clear)
                            .frame(width: 48, height: 48)
                            .accessibilityLabel("AirPlay")
                    }
            }
            column { Color.clear.frame(height: 1) }
            column { bottomButton(.queue, T("Черга"), "list.bullet") }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: DispatchQueue.main)) { _ in externalOutput = Self.hasExternalOutput }
    }

    private func bottomButton(_ target: Panel, _ label: String, _ symbol: String) -> some View {
        let active = panel == target || (target == .queue && panel == .related)
        return Button {
            let requested = panelQueued ? pendingPanel : panel
            let selected = requested == target || (target == .queue && requested == .related)
            show(selected ? nil : target)
        } label: {
            bottomIcon(symbol, tint: active ? palette.base : Color.primary, active: active)
        }
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    /// Three equal solid circles; the open panel's one is filled with the text colour.
    private func bottomIcon(_ symbol: String, tint: Color, active: Bool = false) -> some View {
        Image(systemName: symbol).font(.system(size: 22, weight: .semibold)).foregroundStyle(tint)
            .frame(width: 48, height: 48)
            .background {
                if active {
                    Circle().fill(Color.primary)
                } else {
                    Color.clear.phoneGlass(radius: 24)
                }
            }
            .contentShape(Circle())
            .animation(PM.quick, value: active)
    }

    private var more: some View {
        Button { if let track = player.current { sheet = .actions(track) } } label: {
            icon("ellipsis").opticalWidth(glyph("ellipsis", 20))
        }.accessibilityLabel(T("Додатково"))
    }

    private var repeatButton: some View {
        let symbol = player.repeatMode == .one ? "repeat.1" : "repeat"
        return Button { player.cycleRepeat() } label: {
            icon(symbol, size: 24)
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(player.repeatMode == .off ? Color.primary : palette.tint)
                .background { mark(player.repeatMode != .off) }
                .animation(PM.quick, value: player.repeatMode)
        }
        .accessibilityLabel(player.repeatMode == .one ? T("Повторювати цей трек") : player.repeatMode == .all ? T("Повторювати чергу / плейлист") : T("Повтор вимкнено"))
    }

    private var shuffle: some View {
        Button { player.toggleShuffle() } label: {
            icon("shuffle", size: 24).foregroundStyle(player.shuffled ? palette.tint : Color.primary)
                .background { mark(player.shuffled) }
                .animation(PM.quick, value: player.shuffled)
        }.disabled(player.queue.count < 2)
        .accessibilityLabel(player.shuffled ? T("Перемішування увімкнено") : T("Перемішування вимкнено"))
    }

    /// The small round mark of a switched-on mode; it does not move the glyph.
    private func mark(_ on: Bool) -> some View {
        Circle().fill(Color.primary.opacity(on ? 0.15 : 0)).frame(width: 40, height: 40)
    }

    private func glyph(_ symbol: String, _ size: CGFloat) -> CGFloat {
        PlayerGlyphs.width(symbol, size: size, weight: .medium)
    }

    private func icon(_ symbol: String, size: CGFloat = 20) -> some View {
        Image(systemName: symbol).font(.system(size: size, weight: .medium))
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }

    private func show(_ next: Panel?) {
        if next != .queue { queueEditing = false }
        if panelQueued {
            flight += 1
            panelQueued = false
            pendingPanel = nil
            if panel == next {
                flying = false
                return
            }
        }
        if reduceMotion { flight += 1; flying = false; withAnimation(PM.reduced) { panel = next }; return }
        let toSmall = next != nil
        if panel != nil, next != nil, panel != next {
            DiagHitch.shared.watch("panelSwitch")
            Diag.log("panel", ["to": "\(next.map { "\($0)" } ?? "none")",
                               "snow": UserDefaults.standard.bool(forKey: SnowSettings.enabledKey) ? "1" : "0"])
        }
        // Between two panels nothing flies.
        guard (panel == nil) == toSmall else { withAnimation(PM.sheet) { panel = next }; return }
        // A second tap in mid-air turns the cover round from where it is.
        if !flying { flightProgress = toSmall ? 0 : 1; flying = true }
        flight += 1
        let token = flight
        panelQueued = true
        pendingPanel = next
        // One frame later, so both places are already empty when the cover starts to move.
        DispatchQueue.main.async {
            guard token == flight else { return }
            panelQueued = false
            pendingPanel = nil
            withAnimation(PM.sheet, completionCriteria: .logicallyComplete) {
                panel = next
                flightProgress = toSmall ? 1 : 0
            } completion: {
                if token == flight { flying = false }
            }
        }
    }
}

/// One of the two lists that lie side by side: it fades and slides a little as the other takes its place.
private struct PanelSide: ViewModifier {
    let shown: Bool
    let offset: CGFloat
    let still: Bool
    func body(content: Content) -> some View {
        content.opacity(shown ? 1 : 0).offset(x: shown || still ? 0 : offset)
            .allowsHitTesting(shown).accessibilityHidden(!shown)
            .animation(still ? PM.reduced : (shown ? PM.headingIn : PM.headingOut), value: shown)
    }
}

/// The large title and the top bar: they appear only after the panel's own heading has gone.
private struct PlayerChrome: ViewModifier {
    let shown: Bool
    func body(content: Content) -> some View {
        content.opacity(shown ? 1 : 0).allowsHitTesting(shown).accessibilityHidden(!shown)
            .animation(shown ? PM.headingIn : PM.headingOut, value: shown)
    }
}

/// The cover on its way between the mini player and the large place. Only this view follows the movement.
private struct OpeningCover: View {
    let model: PlayerTransition
    let large: CGRect
    let origin: CGPoint
    let largeRadius: CGFloat
    let track: Track
    let image: UIImage?

    var body: some View {
        PlayerFlyingCover(progress: 1 - model.progress, large: large,
                          small: model.miniCover.offsetBy(dx: -origin.x, dy: -origin.y),
                          largeRadius: largeRadius, track: track, image: image, opening: true)
    }
}

/// The cover between its two places: one picture whose frame, corners and shadow move together.
private struct PlayerFlyingCover: View, Animatable {
    var progress: CGFloat
    let large: CGRect
    let small: CGRect
    let largeRadius: CGFloat
    let track: Track
    let image: UIImage?
    var opening = false

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let t = min(1, max(0, progress))
        // Leave space below the artwork for the moving title, even on the return path.
        let sizeProgress = opening ? 1 - PM.artTravel(1 - t) : t
        let side = large.width + (small.width - large.width) * sizeProgress
        let scale = side / max(1, large.width)
        let x = large.minX + (small.minX - large.minX) * t
        let y = large.minY + (small.minY - large.minY) * t
        let radius = largeRadius + (small.width * 0.12 - largeRadius) * t
        let shape = RoundedRectangle(cornerRadius: max(0, radius) / max(0.001, scale), style: .continuous)
        PlayerPicture(track: track, image: image, side: large.width)
            .clipShape(shape)
            .background {
                shape.fill(.black)
                    .shadow(color: .black.opacity(0.26 * (1 - t)), radius: 18, y: 12)
            }
            .scaleEffect(scale, anchor: .topLeading)
            .offset(x: x, y: y)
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
    /// The large cover is flying to or from this place, which stays empty meanwhile (F5+).
    var coverHidden = false
    var coverFrame: ((CGRect) -> Void)? = nil
    let open: (PlayerCredit) -> Void

    var body: some View {
        HStack(spacing: PD.gap) {
            if let showCover {
                Button(action: showCover) {
                    CoverView(track: track, size: PD.rowArt)
                        .opacity(coverHidden ? 0 : 1)
                        .animation(nil, value: coverHidden)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("player")) } action: { coverFrame?($0) }
                }
                .accessibilityLabel(T("Зараз грає"))
            } else { CoverView(track: track, size: PD.rowArt) }
            VStack(alignment: .leading, spacing: 2) { // optical: two lines of one heading
                if let showCover {
                    Button(action: showCover) { Text(track.displayTitle).lineLimit(1) }
                        .accessibilityHint(T("Зараз грає"))
                } else { Text(track.displayTitle).lineLimit(1) }
                PhonePlayerByline(track: track, compact: true, open: open)
            }.font(.headline)
                .modifier(PlayerMatch(part: .title))
            Spacer(minLength: 0)
        }.frame(minHeight: PD.sheetRow)
    }
}

/// Its own view, so that only the button follows the store, not the whole player.
private struct RelatedRefreshButton: View {
    @ObservedObject private var store = PhoneRelatedStore.shared
    let key: String?
    let action: () -> Void

    var body: some View {
        let busy = key.map { store.busy.contains($0) } ?? false
        Button(action: action) { Image(systemName: "arrow.clockwise").opacity(busy ? 0.4 : 1) }
            .buttonStyle(.pmIcon).accessibilityLabel(T("Оновити"))
            .disabled(busy)
            .animation(PM.quick, value: busy)
    }
}
