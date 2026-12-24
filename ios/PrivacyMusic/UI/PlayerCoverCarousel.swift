import SwiftUI

/// Which covers stand next to the current one (CS1).
enum CoverWindow {
    /// Queue positions for the pages: one before, the current one, and two after (the last one only to decode).
    static func indices(current: Int, count: Int, wraps: Bool) -> [Int] {
        guard count > 0, (0..<count).contains(current) else { return [] }
        // With fewer than four songs a wrapped window would show one song twice.
        let around = wraps && count >= 4
        return (-1...2).compactMap { step in
            let index = current + step
            if (0..<count).contains(index) { return index }
            return around ? (index + count) % count : nil
        }
    }
}

/// The large cover of one song. The small picture already in memory stands in until the large one is read.
struct PlayerCoverPage: View {
    let track: Track
    let side: CGFloat
    @State private var picture: (String, UIImage)?
    @AppStorage(Customize.coverShapeKey) private var shape = "rounded"

    var body: some View {
        Group {
            if let image = picture?.0 == track.id ? picture?.1 : CoverMemory.hit(track.thumbnail) {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: side, height: side)
                    .clipShape(RoundedRectangle(cornerRadius: shape == "square" ? 0 : PD.heroRadius, style: .continuous))
            } else {
                CoverView(track: track, size: side, corner: shape == "square" ? 0 : PD.heroRadius)
            }
        }
        .accessibilityHidden(true)
        .task(id: track.id) {
            let id = track.id
            if let image = await Self.load(track), !Task.isCancelled {
                withAnimation(PM.quick) { picture = (id, image) }
            }
        }
    }

    static func load(_ track: Track) async -> UIImage? {
        var path = track.coverURL
        if path == nil, !PhonePolicy.offline, let thumbnail = track.thumbnail {
            // A clip's sharpest frame first: its plain address is small and soft on a large cover.
            for address in YTParser.videoThumbnails(thumbnail) where path == nil && !Task.isCancelled {
                path = await ImageCache.shared.load(address)
            }
        }
        guard !Task.isCancelled, let path else { return nil }
        return await CoverMemory.picture("art:" + path.path, local: path, side: 1080)
    }
}

/// Swiping between songs by the cover (CS): the neighbours are really there, the finger moves them one to one,
/// and the sound changes once, after the page settles.
struct PlayerCoverCarousel: View {
    @EnvironmentObject private var player: PlayerController
    let side: CGFloat
    /// False while a panel covers the carousel: it keeps its page and changes no song.
    var active = true
    let tap: () -> Void
    @State private var shown: String?
    @State private var interacting = false
    @AppStorage(Customize.coverShapeKey) private var shape = "rounded"
    /// The finger moved the pages (iOS 18 reports it). Only then may a settled page change the song: a page the
    /// scroll view lands on by itself after the window changed (new queue, repeat) must not (stale cover, IMG_1003).
    @State private var swiped = false

    private struct Page: Identifiable {
        let id: String
        let index: Int
        let track: Track
    }

    private var ids: [String] { PhoneQueueIDs.stable(player.queue.map(\.id)) }

    private var pages: [Page] {
        let ids = self.ids
        return CoverWindow.indices(current: player.index, count: player.queue.count, wraps: player.wraps)
            .map { Page(id: ids[$0], index: $0, track: player.queue[$0]) }
    }

    private var currentID: String? {
        let ids = self.ids
        return ids.indices.contains(player.index) ? ids[player.index] : nil
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(pages) { page in
                    Button(action: tap) { cover(page) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(T("Збільшити обкладинку"))
                        .accessibilityHidden(page.index != player.index)
                        .containerRelativeFrame(.horizontal)
                        .id(page.id)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $shown)
        .scrollClipDisabled()
        .modifier(CarouselTouch(interacting: $interacting))
        .onChange(of: interacting) { _, now in if now { swiped = true } }
        .onChange(of: pages.map(\.id)) { _, _ in
            // Pages added or removed in front shift the content: put the current song back in view at once.
            guard !interacting, shown != currentID else { return }
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) { shown = currentID }
        }
        .onAppear { shown = currentID }
        .onChange(of: active) { _, value in if value { shown = currentID } }
        .onChange(of: currentID) { _, id in
            swiped = false
            if shown != id { withAnimation(PM.standard) { shown = id } }
        }
        .task(id: "\(shown ?? "")|\(interacting)") {
            guard active, !interacting, let shown, shown != currentID else { return }
            // Several quick swipes load only the song they stop on. The pause also keeps a scroll view that
            // writes its own page back from answering us in a tight loop.
            do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
            if #available(iOS 18.0, *), !swiped {
                // Not the finger: the view drifted. Show the playing song again instead of switching songs.
                var quiet = Transaction()
                quiet.disablesAnimations = true
                withTransaction(quiet) { self.shown = currentID }
                return
            }
            swiped = false
            if let index = ids.firstIndex(of: shown) { player.show(index) }
        }
    }

    @ViewBuilder private func cover(_ page: Page) -> some View {
        let current = page.index == player.index
        // The shadow is cast by a plain shape behind: from the picture itself it is worked out again, from the
        // picture's alpha, on every frame the cover moves (P6).
        let picture = PlayerCoverPage(track: page.track, side: side)
            .background {
                RoundedRectangle(cornerRadius: shape == "square" ? 0 : PD.heroRadius, style: .continuous)
                    .fill(.black)
                    .shadow(color: .black.opacity(0.26), radius: 18, y: 12)
            }
            .contentShape(Rectangle())
        if current {
            picture
                .scaleEffect(player.isPlaying ? 1 : 0.86)
                .animation(.spring(response: 0.45, dampingFraction: 0.75), value: player.isPlaying)
        } else {
            picture.scaleEffect(0.86)
        }
    }
}

private struct CarouselTouch: ViewModifier {
    @Binding var interacting: Bool
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollPhaseChange { _, phase in interacting = phase == .interacting }
        } else { content }
    }
}
