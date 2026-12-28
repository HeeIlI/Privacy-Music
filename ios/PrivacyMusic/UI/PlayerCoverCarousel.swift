import SwiftUI

/// Which covers stand next to the current one (CS1).
enum CoverWindow {
    /// Queue positions for the pages: one before, the current one, and two after (the last one only to decode).
    static func indices(current: Int, count: Int, wraps: Bool, closed: Bool = false) -> [Int] {
        guard count > 0, (0..<count).contains(current) else { return [] }
        if closed { return [current] }
        // With fewer than four songs a wrapped window would show one song twice.
        let around = wraps && count >= 4
        return (-1...2).compactMap { step in
            let index = current + step
            if (0..<count).contains(index) { return index }
            return around ? (index + count) % count : nil
        }
    }
}

/// One fixed-size image surface. A sharper version fades in without changing its bounds.
struct PlayerPicture: View {
    let track: Track
    let image: UIImage?
    let side: CGFloat

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: side, height: side)
                    .id(ObjectIdentifier(image)).transition(.opacity)
            } else {
                CoverView(track: track, size: side, corner: 0)
            }
        }
        .frame(width: side, height: side)
        .animation(PM.quick, value: image.map { ObjectIdentifier($0) })
    }
}

/// The large cover of one song. The small picture already in memory stands in until the large one is read.
struct PlayerCoverPage: View {
    let track: Track
    let side: CGFloat
    let closed: Bool
    /// Whether a clip's release cover may be asked for now; the page only decoded ahead does not ask.
    var asks = true
    var managed = false
    var supplied: UIImage?
    @State private var picture: (String, UIImage)?
    @AppStorage(Customize.coverShapeKey) private var shape = "rounded"

    var body: some View {
        Group {
            if managed {
                PlayerPicture(track: track, image: supplied, side: side)
                    .clipShape(RoundedRectangle(cornerRadius: shape == "square" ? 0 : PD.heroRadius, style: .continuous))
            } else if let image = picture?.0 == track.id ? picture?.1 : CoverMemory.hit(track.thumbnail) {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: side, height: side)
                    .clipShape(RoundedRectangle(cornerRadius: shape == "square" ? 0 : PD.heroRadius, style: .continuous))
            } else if closed {
                Color.clear.frame(width: side, height: side)
            } else {
                CoverView(track: track, size: side, corner: shape == "square" ? 0 : PD.heroRadius)
            }
        }
        .accessibilityHidden(true)
        .task(id: closed || managed ? nil : track.id) {
            guard !closed, !managed, !Task.isCancelled else { return }
            let id = track.id
            if let image = await Self.load(track, asks: asks), !Task.isCancelled {
                withAnimation(PM.quick) { picture = (id, image) }
            }
        }
    }

    /// Addresses to try for the large cover, best first. A clip's release cover, then its sharpest frames; the plain
    /// address (often already on disk from the mini-player) comes last, or a small frame is stretched (IMG_1095).
    static func candidates(_ track: Track, release: String?) -> [String] {
        guard let thumbnail = track.thumbnail else { return [] }
        return (release.map { [$0] } ?? []) + YTParser.videoThumbnails(thumbnail)
    }

    static func load(_ track: Track, asks: Bool = true) async -> UIImage? {
        var path: URL?
        if !track.isRemote {
            path = track.coverURL
        } else {
            let release = await ClipCovers.shared.cover(for: track, asks: asks)
            // ImageCache.load answers from disk first and returns nil offline for what is not there.
            for address in candidates(track, release: release) where path == nil && !Task.isCancelled {
                path = await ImageCache.shared.load(address)
            }
        }
        guard !Task.isCancelled, let path else { return nil }
        return await CoverMemory.picture("art:" + path.path, local: path, side: 1080)
    }
}

/// Swiping between songs by the cover (CS): the neighbours are really there, the finger moves them one to one.
/// Every cover is placed by its distance from the playing song, never by a scroll position: a scroll view kept
/// its offset when the window of pages shifted and showed the next song's cover under this song's name.
struct PlayerCoverCarousel: View {
    @EnvironmentObject private var player: PlayerController
    let side: CGFloat
    let closed: Bool
    let supplied: UIImage?
    let tap: () -> Void
    @GestureState(resetTransaction: Transaction(animation: PM.standard)) private var drag = Drag()
    @State private var width: CGFloat = 0
    @AppStorage(Customize.coverShapeKey) private var shape = "rounded"

    private struct Drag {
        /// Nil until the finger has moved enough to say which way.
        var sideways: Bool?
        var x: CGFloat = 0
    }

    private struct Page: Identifiable {
        let id: String
        let index: Int
        /// Pages away from the playing song.
        let step: Int
        let track: Track
    }

    private final class IdCache {
        var generation: UInt64?
        var ids: [String] = []
    }
    @State private var cache = IdCache()

    private var pages: [Page] {
        if closed, let track = player.current {
            return [Page(id: track.id, index: player.index, step: 0, track: track)]
        }
        if cache.generation != player.queueGeneration {
            cache.ids = PhoneQueueIDs.stable(player.queue.map(\.id))
            cache.generation = player.queueGeneration
        }
        let ids = cache.ids
        let window = CoverWindow.indices(current: player.index, count: player.queue.count, wraps: player.wraps, closed: closed)
        guard let current = window.firstIndex(of: player.index) else { return [] }
        return window.enumerated().map {
            Page(id: ids[$0.element], index: $0.element, step: $0.offset - current, track: player.queue[$0.element])
        }
    }

    var body: some View {
        let pages = self.pages
        ZStack {
            ForEach(pages) { page in
                cover(page)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
                    .onTapGesture { if page.step == 0 { tap() } }
                    // Until the width is known only the playing song's cover is drawn.
                    .opacity(page.step == 0 || width > 0 ? 1 : 0)
                    .offset(x: CGFloat(page.step) * width + drag.x)
            }
        }
        .frame(maxWidth: .infinity)
        // One element for the cover in the middle. An element per page stayed visible to VoiceOver for the
        // neighbours too, and the first of them was the previous song's.
        .overlay {
            Color.clear.frame(width: side, height: side)
                .allowsHitTesting(false)
                .accessibilityElement()
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(T("Збільшити обкладинку"))
                .accessibilityValue(pages.first { $0.step == 0 }?.track.displayTitle ?? "")
                .accessibilityAction { tap() }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .animation(PM.standard, value: player.index)
        .gesture(swipe(pages))
    }

    private func swipe(_ pages: [Page]) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .updating($drag) { value, state, _ in
                let move = value.translation
                if state.sideways == nil { state.sideways = abs(move.width) > abs(move.height) }
                guard state.sideways == true else { return }
                // Nothing that way: the cover gives a little and comes back.
                let open = pages.contains { $0.step == (move.width < 0 ? 1 : -1) }
                state.x = open ? move.width : move.width / 3
            }
            .onEnded { value in
                let move = value.translation
                guard abs(move.width) > abs(move.height), width > 0 else { return }
                let ahead = value.predictedEndTranslation.width
                guard abs(ahead) > width / 2,
                      let next = pages.first(where: { $0.step == (ahead < 0 ? 1 : -1) }) else { return }
                guard let origin = pages.first(where: { $0.step == 0 }),
                      player.index == origin.index, player.current?.id == origin.track.id,
                      player.queue.indices.contains(next.index), player.queue[next.index].id == next.track.id else { return }
                // Loading waits one turn: in the animation's own frame it made the swipe stick.
                var wasPlaying: Bool?
                withAnimation(PM.standard) { wasPlaying = player.select(next.index) }
                guard let wasPlaying else { return }
                let controller = player
                let generation = controller.loadGeneration
                let choice = controller.selectionID
                DispatchQueue.main.async {
                    guard controller.selectionID == choice, controller.loadGeneration == generation else { return }
                    // The queue may have changed meanwhile: what stands on the screen is loaded, never silence.
                    controller.load(selected: controller.index, wasPlaying: wasPlaying)
                }
            }
    }

    @ViewBuilder private func cover(_ page: Page) -> some View {
        let current = page.step == 0
        // The shadow is cast by a plain shape behind: from the picture itself it is worked out again, from the
        // picture's alpha, on every frame the cover moves (P6).
        let picture = PlayerCoverPage(track: page.track, side: side, closed: closed, asks: page.step == 1,
                                      managed: current, supplied: current ? supplied : nil)
            .background {
                RoundedRectangle(cornerRadius: shape == "square" ? 0 : PD.heroRadius, style: .continuous)
                    .fill(.black)
                    .shadow(color: .black.opacity(0.26), radius: 18, y: 12)
            }
            .contentShape(Rectangle())
        // One view for both roles: a branch here rebuilt the cover as it arrived in the middle.
        picture
            .scaleEffect(current && player.isPlaying ? 1 : 0.86)
            .animation(PM.sheet, value: player.isPlaying)
    }
}
