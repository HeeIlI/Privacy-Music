import SwiftUI

/// Where a dragged song lands and how the other rows make room. Indices are positions in the queue.
enum QueueReorder {
    /// The position the song would take with its centre at `centre`. `mids` are the resting centres of the
    /// rows that are built, by queue position.
    static func target(source: Int, centre: CGFloat, mids: [Int: CGFloat], movable: Range<Int>) -> Int {
        var first: Int?
        var above: Int?
        for (row, mid) in mids where movable.contains(row) && row != source {
            first = min(first ?? row, row)
            if mid < centre { above = max(above ?? row, row) }
        }
        func withoutSource(_ row: Int) -> Int { row < source ? row : row - 1 }
        var place = source
        if let above {
            place = withoutSource(above) + 1
        } else if let first {
            place = withoutSource(first)
        }
        return min(max(place, movable.lowerBound), max(movable.lowerBound, movable.upperBound - 1))
    }

    /// How far a row that is not held moves to make room.
    static func shift(of row: Int, source: Int, target: Int, step: CGFloat) -> CGFloat {
        if source < row && row <= target { return -step }
        if target <= row && row < source { return step }
        return 0
    }

    /// The first song of the group under a line (autoplay) after a move: it changes only when the moved
    /// song passes the line, and then by one.
    static func boundary(_ line: Int, source: Int, target: Int) -> Int {
        if source < line && target >= line { return line - 1 }
        if source >= line && target < line { return line + 1 }
        return line
    }
}

private struct QueueRowFrames: PreferenceKey {
    static let defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// «Змінити порядок»: the system's reorder lifted the whole list cell as a black strip together with the
/// heading in it, so the song is lifted here as a card of its own and the headings stay where they are.
struct PhoneQueueReorderList: View {
    @EnvironmentObject private var player: PlayerController
    let ids: [String]
    let ordered: [(String, Int)]
    let autoplayTitle: String
    /// The row to open at, so that entering this mode does not jump.
    let top: Int?
    /// Told which rows are built, so that leaving this mode does not jump either.
    let seen: QueueSeenRows

    private struct Drag: Equatable {
        let id: String
        let generation: UInt64
        let source: Int
        let startMid: CGFloat
        let height: CGFloat
        var centre: CGFloat
        var lifted = false
        /// Set once the finger is up: the card travels to this place.
        var landing: Int?
    }
    @State private var drag: Drag?
    @State private var frames: [Int: CGRect] = [:]
    @GestureState private var touching = false
    /// -1 or 1 while the held card is at the top or bottom edge and the list scrolls under it.
    @State private var edge = 0

    private let space = "queue.reorder"
    private let spacing: CGFloat = 12

    private var movable: Range<Int> { min(player.index + 1, ids.count)..<ids.count }

    private var target: Int? {
        guard let drag else { return nil }
        if let landing = drag.landing { return landing }
        return QueueReorder.target(source: drag.source, centre: drag.centre,
                                   mids: frames.mapValues(\.midY), movable: movable)
    }

    var body: some View {
        let destination = target
        return GeometryReader { viewport in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: spacing) {
                        ForEach(ordered, id: \.0) { id, index in
                            element(id: id, index: index, target: destination)
                        }
                    }
                    .padding(.horizontal, PD.playerMargin)
                }
                .contentMargins(.vertical, PD.gap, for: .scrollContent)
                .mask { PhoneFadedEdges() }
                .onPreferenceChange(QueueRowFrames.self) { frames = $0 }
                // The handles' column takes the drag. It is not part of a row: a row that scrolls away would
                // take its gesture with it.
                .overlay(alignment: .trailing) {
                    Color.clear.frame(width: 40 + PD.playerMargin)
                        .contentShape(Rectangle())
                        .highPriorityGesture(dragGesture(height: viewport.size.height))
                }
                .overlay { card(in: viewport.size) }
                .coordinateSpace(name: space)
                .onAppear {
                    if let top, ids.indices.contains(top) { proxy.scrollTo(ids[top], anchor: .top) }
                }
                .task(id: edge) {
                    while edge != 0, !Task.isCancelled {
                        scroll(proxy, height: viewport.size.height)
                        try? await Task.sleep(for: .milliseconds(160))
                    }
                }
            }
        }
        // The gesture can be taken away without an end (a call, the app switcher).
        .onChange(of: touching) { _, now in
            if !now { finish() }
        }
        // The queue moved on under the finger: nothing is moved.
        .onChange(of: player.index) { _, _ in cancel() }
        .onChange(of: ids) { _, _ in cancel() }
        .onDisappear { cancel() }
    }

    @ViewBuilder private func element(id: String, index: Int, target: Int?) -> some View {
        let step = (drag?.height ?? 0) + spacing
        if index == player.index + 1 {
            heading(T("Далі · {0}", player.queue.count - index))
        }
        if index == player.autoplayFrom {
            let moved = drag.map { QueueReorder.boundary(index, source: $0.source, target: target ?? $0.source) - index } ?? 0
            heading(autoplayTitle)
                .offset(y: CGFloat(moved) * step)
                .animation(drag == nil ? nil : PM.standard, value: target)
        }
        let shift = drag.map { QueueReorder.shift(of: index, source: $0.source, target: target ?? $0.source, step: step) } ?? 0
        row(index: index)
            .opacity(drag?.id == id ? 0 : (index < player.index ? 0.5 : 1))
            .offset(y: shift)
            .animation(drag == nil ? nil : PM.standard, value: target)
            // After the offset, so that the place measured is the resting one.
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(key: QueueRowFrames.self, value: [index: geometry.frame(in: .named(space))])
                }
            }
            .onAppear { seen.rows.insert(index) }
            .onDisappear { seen.rows.remove(index) }
            .id(id)
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func row(index: Int) -> some View {
        if player.queue.indices.contains(index) {
            let content = HStack(spacing: PD.tight) {
                TrackRow(track: player.queue[index], isCurrent: index == player.index, showsDuration: false,
                         playingMark: true)
                if movable.contains(index) {
                    Image(systemName: "line.3.horizontal").font(.title3).foregroundStyle(.secondary)
                        .frame(width: 32, height: PD.hit)
                        .accessibilityIdentifier("queue.handle.\(index - player.index)")
                } else {
                    Color.clear.frame(width: 32, height: 1)
                }
            }
            .queuePlayingPlate(index == player.index)
            if movable.contains(index) {
                content
                    .accessibilityAction(named: Text(T("Вище"))) { move(index, to: index - 1) }
                    .accessibilityAction(named: Text(T("Нижче"))) { move(index, to: index + 1) }
            } else {
                content
            }
        }
    }

    /// The held song: a rounded card of its own with a soft shadow.
    @ViewBuilder private func card(in size: CGSize) -> some View {
        if let drag, player.queue.indices.contains(drag.source) {
            let shape = RoundedRectangle(cornerRadius: PD.heroRadius, style: .continuous)
            let inset: CGFloat = 10
            HStack(spacing: PD.tight) {
                TrackRow(track: player.queue[drag.source], isCurrent: false, showsDuration: false)
                Image(systemName: "line.3.horizontal").font(.title3).foregroundStyle(.primary)
                    .frame(width: 32, height: PD.hit)
            }
            .padding(.horizontal, inset)
            .frame(width: max(0, size.width - 2 * (PD.playerMargin - inset)), height: drag.height + 12)
            .background(.regularMaterial, in: shape)
            .overlay { shape.strokeBorder(Color.primary.opacity(0.14), lineWidth: 1) }
            .shadow(color: .black.opacity(drag.lifted ? 0.28 : 0), radius: 14, y: 8)
            .scaleEffect(drag.lifted ? 1.03 : 1)
            .position(x: size.width / 2, y: drag.centre)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func dragGesture(height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named(space))
            .updating($touching) { _, state, _ in state = true }
            .onChanged { value in
                if drag == nil {
                    let y = value.startLocation.y
                    guard let hit = frames.first(where: { movable.contains($0.key) && y >= $0.value.minY - 6 && y <= $0.value.maxY + 6 }),
                          ids.indices.contains(hit.key) else { return }
                    drag = Drag(id: ids[hit.key], generation: player.queueGeneration, source: hit.key, startMid: hit.value.midY, height: hit.value.height,
                                centre: hit.value.midY)
                    withAnimation(PM.quick) { drag?.lifted = true }
                }
                guard let held = drag, held.landing == nil else { return }
                drag?.centre = min(max(held.startMid + value.translation.height, 0), height)
                edge = value.location.y < 44 ? -1 : value.location.y > height - 44 ? 1 : 0
            }
            .onEnded { _ in finish() }
    }

    private func finish() {
        edge = 0
        guard let held = drag, held.landing == nil, let place = target else { return }
        var mid = frames[held.source]?.midY ?? held.startMid
        if place != held.source, let there = frames[place] {
            mid = place > held.source ? there.maxY - held.height / 2 : there.minY + held.height / 2
        }
        withAnimation(PM.standard) {
            drag?.landing = place
            drag?.centre = mid
            drag?.lifted = false
        } completion: {
            guard drag?.landing != nil else { return }
            guard drag?.id == held.id, drag?.generation == held.generation else { return }
            guard player.queueGeneration == held.generation, held.source > player.index else { cancel(); return }
            // The rows are already standing where the new order puts them.
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                move(held.source, to: place)
                drag = nil
            }
        }
    }

    private func cancel() {
        edge = 0
        drag = nil
    }

    private func move(_ source: Int, to place: Int) {
        guard place != source, movable.contains(source), movable.contains(place) else { return }
        player.move(from: IndexSet(integer: source), to: place > source ? place + 1 : place)
    }

    private func scroll(_ proxy: ScrollViewProxy, height: CGFloat) {
        let next: Int?
        if edge < 0 {
            next = frames.filter { $0.value.minY < 0 }.keys.max() ?? frames.keys.min().map { $0 - 1 }
        } else {
            next = frames.filter { $0.value.maxY > height }.keys.min() ?? frames.keys.max().map { $0 + 1 }
        }
        guard let next, ids.indices.contains(next) else { return }
        withAnimation(PM.edgeScroll) { proxy.scrollTo(ids[next], anchor: edge < 0 ? .top : .bottom) }
    }
}

/// Which rows a queue list has built: read when the list is swapped, never drawn from.
final class QueueSeenRows {
    var rows = Set<Int>()
}

extension View {
    /// The playing song stands on a soft plate, in the list and while the order is changed.
    func queuePlayingPlate(_ on: Bool) -> some View {
        background {
            if on {
                RoundedRectangle(cornerRadius: PD.heroRadius, style: .continuous)
                    .fill(Color.primary.opacity(0.10))
                    .padding(.horizontal, -8).padding(.vertical, -6)
            }
        }
    }
}
