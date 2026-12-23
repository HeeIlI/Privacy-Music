import SwiftUI
import UIKit

/// A cover in a folded section.
struct HomeThumb {
    var url: String? = nil
    var round = false
    var track: Track? = nil
}

private let homeEditSpace = "homeEdit"

/// "Як було · Головна · Готово", in place of the greeting.
struct HomeEditBar: View {
    var palette = PhonePalette()
    @ObservedObject var session = HomeEditSession.shared

    var body: some View {
        ZStack {
            Text(T("Головна")).font(.headline).lineLimit(1).accessibilityAddTraits(.isHeader)
            HStack(spacing: PD.tight) {
                Button {
                    withAnimation(PM.standard) { session.reset() }
                } label: {
                    Text(T("Як було")).font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14).frame(minHeight: 36)
                        .phoneGlass(radius: 18, interactive: true)
                        .frame(minHeight: PD.hit)
                }
                .accessibilityIdentifier("home.edit.reset")
                Spacer(minLength: 0)
                Button {
                    withAnimation(PM.standard) { session.finish() }
                } label: {
                    Text(T("Готово")).font(.subheadline.weight(.bold)).foregroundStyle(palette.onTint)
                        .padding(.horizontal, 16).frame(minHeight: 36)
                        .background(palette.tint, in: Capsule())
                        .frame(minHeight: PD.hit)
                }
                .accessibilityIdentifier("home.edit.done")
            }
            .buttonStyle(.plain)
            .lineLimit(1).minimumScaleFactor(0.85)
        }
        .frame(minHeight: PD.hit)
        .padding(.horizontal, PD.margin)
        .padding(.bottom, PD.tight)
    }
}

/// "Home is back to the standard · Undo", for five seconds.
struct HomeEditUndoNote: View {
    var palette = PhonePalette()
    @ObservedObject var session = HomeEditSession.shared

    var body: some View {
        ZStack {
            if let undo = session.undo {
                HStack(spacing: PD.gap) {
                    Text(T("Головну повернуто до стандартної")).lineLimit(2)
                    Button {
                        withAnimation(PM.standard) { session.restore() }
                    } label: {
                        Text(T("Повернути")).foregroundStyle(palette.tint).frame(minHeight: PD.hit)
                    }
                    .buttonStyle(.plain)
                }
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 16)
                .background { PhoneBacking().clipShape(Capsule()) }
                .shadow(color: .black.opacity(0.14), radius: 10, y: 3)
                .padding(.horizontal, PD.margin).padding(.bottom, PD.tight)
                .transition(.opacity)
                .task(id: undo.tiles) {
                    try? await Task.sleep(for: .seconds(5))
                    if !Task.isCancelled { withAnimation(PM.standard) { session.undo = nil } }
                }
            }
        }
        .animation(PM.standard, value: session.undo == nil)
    }
}

/// Home in edit mode: the same tiles, the sections folded to a row of covers, the hidden ones as chips.
struct HomeEditContent<Face: View>: View {
    let face: (HomeTile) -> Face
    let thumbs: (HomeSection) -> [HomeThumb]
    @ObservedObject var session = HomeEditSession.shared
    var palette = PhonePalette()
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.phoneHot) private var hot
    @State private var frames: [String: CGRect] = [:]
    /// The content's corner on the screen; it moves while the page scrolls.
    @State private var origin = CGPoint.zero
    @State private var drag: Drag?
    @State private var lastOver: String?
    /// Falls back by itself when the system cancels a drag, which never calls `onEnded`.
    @GestureState private var touching = false
    @State private var selected: Selected?
    @State private var adding = false
    @State private var scroller = HomeAutoScroller()

    private struct Drag {
        let id: String
        let isTile: Bool
        /// From the cell's corner to the finger.
        let grab: CGSize
        let size: CGSize
        var finger: CGPoint
        var dropping = false
    }

    private enum Selected: Identifiable {
        case tile(String), section(HomeSection)
        var id: String {
            switch self {
            case .tile(let id): id
            case .section(let section): section.rawValue
            }
        }
    }

    private var draft: HomeEditDraft { session.draft }
    private var columns: Int { type.isAccessibilitySize ? 1 : 2 }
    private var still: Bool {
        #if DEBUG
        // XCUITest waits for the app to go idle, which a wobble never lets it do.
        if ProcessInfo.processInfo.arguments.contains("-PMNoWobble") { return true }
        #endif
        return reduceMotion || hot
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(draft.visible, id: \.self) { section in
                if section == .quick { grid } else { card(section) }
            }
            if draft.youtubeShown { youtubeCard }
            hiddenChips
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { HomeScrollProbe(scroller: scroller).frame(width: 0, height: 0) }
        .coordinateSpace(.named(homeEditSpace))
        .overlay(alignment: .topLeading) { lifted }
        .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: {
            origin = $0
            retarget()
        }
        .onChange(of: touching) { _, now in
            if !now { DispatchQueue.main.async { drop() } }
        }
        .onDisappear { scroller.run(0) }
        .sheet(item: $selected) { item in actions(item).phoneSheet() }
        .sheet(isPresented: $adding) { HomePinSheet().phoneSheet() }
    }

    // MARK: Tiles

    private var grid: some View {
        HomeTileLayout(columns: columns) {
            ForEach(Array(draft.tiles.enumerated()), id: \.element.id) { index, tile in
                cell(tile, index: index)
                    .layoutValue(key: HomeTileLayout.Large.self, value: tile.large)
            }
            if draft.tiles.count < HomeTiles.limit {
                addCell.layoutValue(key: HomeTileLayout.Plus.self, value: true)
            }
        }
        .padding(.horizontal, PD.margin)
    }

    private func spoken(_ tile: HomeTile, index: Int) -> some View {
        face(tile)
            .accessibilityElement(children: .combine)
            .accessibilityValue(T("Плитка {0} з {1}", index + 1, draft.tiles.count))
            .accessibilityIdentifier("home.tile." + HomeTileText.title(tile))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { selected = .tile(tile.id) }
            .accessibilityAction(named: Text(T("Ліворуч"))) { step(tile.id, .left) }
            .accessibilityAction(named: Text(T("Праворуч"))) { step(tile.id, .right) }
            .accessibilityAction(named: Text(T("Вище"))) { step(tile.id, .up) }
            .accessibilityAction(named: Text(T("Нижче"))) { step(tile.id, .down) }
    }

    private func cell(_ tile: HomeTile, index: Int) -> some View {
        let dragged = drag?.id == tile.id
        let name = HomeTileText.title(tile)
        return spoken(tile, index: index)
            .overlay(alignment: .topLeading) {
                minus(T("Сховати {0}", name)) { session.draft.remove(tile: tile.id) }
            }
            .overlay(alignment: .bottomTrailing) { resize(tile.id, name: name) }
            .overlay {
                if still && !dragged {
                    RoundedRectangle(cornerRadius: PD.heroRadius, style: .continuous)
                        .strokeBorder(palette.hairline, lineWidth: 1).allowsHitTesting(false)
                }
            }
            .modifier(HomeWobble(on: !still && !dragged, mirrored: index.isMultiple(of: 2)))
            .opacity(dragged ? 0.001 : 1)
            .background { if dragged { slot(radius: PD.heroRadius) } }
            .contentShape(Rectangle())
            .onTapGesture { selected = .tile(tile.id) }
            .highPriorityGesture(dragGesture(tile.id, isTile: true))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(homeEditSpace)) } action: { frames[tile.id] = $0 }
    }

    private var addCell: some View {
        Button { adding = true } label: {
            HStack(spacing: PD.gap) {
                Image(systemName: "plus").font(.footnote.bold()).foregroundStyle(palette.base)
                    .frame(width: 24, height: 24).background(Color.primary, in: Circle())
                    .accessibilityHidden(true)
                Text(T("Плитка")).font(.footnote.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: PD.trackRow, maxHeight: .infinity)
            .background(PhoneCardFill(radius: PD.heroRadius))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("home.add")
    }

    /// The round "−" on the top left corner of a tile or a section.
    private func minus(_ label: String, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(PM.standard, action)
        } label: {
            Image(systemName: "minus").font(.system(size: 11, weight: .bold)).foregroundStyle(.primary)
                .frame(width: 24, height: 24)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(palette.hairline, lineWidth: 0.5))
                .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                .frame(width: PD.hit, height: PD.hit)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(x: -17, y: -17) // optical: the circle's centre just inside the corner, as on the board
        .accessibilityLabel(label)
    }

    /// The arc on the bottom right corner: small or large.
    private func resize(_ id: String, name: String) -> some View {
        Button {
            withAnimation(PM.standard) { session.draft.toggleLarge(id) }
        } label: {
            Path { path in
                path.addArc(center: CGPoint(x: 26, y: 26), radius: 13, startAngle: .degrees(0),
                            endAngle: .degrees(90), clockwise: false)
            }
            .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
            .shadow(color: .black.opacity(0.4), radius: 1)
            .frame(width: PD.hit, height: PD.hit)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(x: 2, y: 2) // optical: the arc hugs the corner
        .accessibilityLabel(T("Змінити розмір {0}", name))
    }

    private func slot(radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Color.primary.opacity(0.06))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5))
    }

    // MARK: Sections

    private func card(_ section: HomeSection) -> some View {
        let dragged = drag?.id == section.rawValue
        let index = draft.visible.firstIndex(of: section) ?? 0
        return sectionFace(section)
            .accessibilityElement(children: .contain)
            .accessibilityValue(T("Плитка {0} з {1}", index + 1, draft.visible.count))
            .accessibilityAction(named: Text(T("Вище"))) { step(section, -1) }
            .accessibilityAction(named: Text(T("Нижче"))) { step(section, 1) }
            .overlay(alignment: .topLeading) {
                minus(T("Сховати {0}", section.title)) { session.draft.setShown(section.rawValue, false) }
            }
            .opacity(dragged ? 0.001 : 1)
            .background { if dragged { slot(radius: 20) } }
            .contentShape(Rectangle())
            .onTapGesture { selected = .section(section) }
            .highPriorityGesture(dragGesture(section.rawValue, isTile: false))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(homeEditSpace)) } action: {
                frames[section.rawValue] = $0
            }
            .padding(.horizontal, PD.margin)
            .id(section.rawValue)
    }

    private func sectionFace(_ section: HomeSection) -> some View {
        let covers = thumbs(section)
        return VStack(alignment: .leading, spacing: PD.tight) {
            HStack(spacing: PD.tight) {
                Text(section.title).font(.title3.bold()).lineLimit(type >= .xLarge ? 2 : 1)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("home.section." + section.rawValue)
                Spacer(minLength: 0)
                if section.canBeList {
                    PhoneChoice(title: section.title,
                                selection: Binding(get: { session.draft.lists.contains(section.rawValue) },
                                                   set: { session.draft.setList(section, $0) }),
                                options: [PhoneOption(false, T("Стрічка")), PhoneOption(true, T("Список"))])
                }
                Image(systemName: "line.3.horizontal").font(.system(size: 20)).foregroundStyle(.secondary)
                    .frame(width: 24, height: PD.hit).accessibilityHidden(true)
            }
            HStack(spacing: PD.tight) {
                ForEach(0..<4, id: \.self) { index in
                    thumb(index < covers.count ? covers[index] : nil)
                }
                Spacer(minLength: 0)
            }
            .accessibilityHidden(true)
        }
        .padding(14)
        .phoneGlass(radius: 20)
    }

    @ViewBuilder private func thumb(_ cover: HomeThumb?) -> some View {
        let shape = RoundedRectangle(cornerRadius: (cover?.round ?? false) ? 32 : 8, style: .continuous)
        Group {
            if let track = cover?.track {
                CoverView(track: track, size: 64, corner: 8)
            } else if let url = cover?.url {
                RemoteImage(url: YTParser.resize(url, 192), round: cover?.round ?? false)
            } else {
                Color.primary.opacity(0.08)
            }
        }
        // One fixed square each: sharing the row's width, the four came out in different heights.
        .frame(width: 64, height: 64)
        .clipShape(shape)
    }

    /// The YouTube Music shelves stay last: they can only be hidden.
    private var youtubeCard: some View {
        HStack {
            Text(T("Добірки YouTube Music")).font(.title3.bold()).lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(14)
        .phoneGlass(radius: 20)
        .overlay(alignment: .topLeading) {
            minus(T("Сховати {0}", T("Добірки YouTube Music"))) { session.draft.setShown(HomeSection.youtube, false) }
        }
        .padding(.horizontal, PD.margin)
    }

    @ViewBuilder private var hiddenChips: some View {
        if !draft.hiddenSections.isEmpty || !draft.youtubeShown {
            VStack(alignment: .leading, spacing: PD.tight) {
                Text(T("Сховані")).font(.footnote.weight(.semibold)).foregroundStyle(palette.secondaryText)
                    .accessibilityAddTraits(.isHeader)
                ChipFlow(spacing: PD.tight) {
                    ForEach(draft.hiddenSections, id: \.self) { section in
                        chip(section.title, id: section.rawValue)
                    }
                    if !draft.youtubeShown { chip(T("Добірки YouTube Music"), id: HomeSection.youtube) }
                }
            }
            .padding(.horizontal, PD.margin)
        }
    }

    private func chip(_ title: String, id: String) -> some View {
        Button {
            withAnimation(PM.standard) { session.draft.setShown(id, true) }
        } label: {
            Label(title, systemImage: "plus").font(.subheadline.weight(.semibold)).lineLimit(1)
                .padding(.horizontal, 14).frame(minHeight: 36)
                .phoneGlass(radius: 18, interactive: true)
                .frame(minHeight: PD.hit)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("home.hidden." + id)
    }

    // MARK: Drag

    private func dragGesture(_ id: String, isTile: Bool) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { value in
                if drag?.id != id || drag?.dropping == true {
                    guard let frame = frames[id] else { return }
                    let grab = CGSize(width: value.startLocation.x - origin.x - frame.minX,
                                      height: value.startLocation.y - origin.y - frame.minY)
                    withAnimation(PM.quick) {
                        drag = Drag(id: id, isTile: isTile, grab: grab, size: frame.size, finger: value.location)
                    }
                    lastOver = id
                }
                drag?.finger = value.location
                scroller.follow(value.location.y)
                retarget()
            }
            .onEnded { _ in drop() }
    }

    /// Moves the dragged item to where the finger is, once per neighbour it enters.
    private func retarget() {
        guard let drag, !drag.dropping else { return }
        let ids = drag.isTile ? draft.tiles.map(\.id) : draft.visible.map(\.rawValue)
        let point = CGPoint(x: drag.finger.x - origin.x, y: drag.finger.y - origin.y)
        guard let index = HomeEditDraft.target(for: point, ids: ids, frames: frames) else {
            lastOver = nil
            return
        }
        let over = ids[index]
        guard over != lastOver else { return }
        lastOver = over
        guard over != drag.id else { return }
        withAnimation(PM.standard) {
            if drag.isTile { session.draft.move(tile: drag.id, to: index) }
            else if let section = HomeSection(rawValue: drag.id) { session.draft.move(section: section, to: index) }
        }
    }

    /// The lifted item comes down into its slot.
    private func drop() {
        scroller.run(0)
        guard let current = drag, !current.dropping else { return }
        lastOver = nil
        withAnimation(PM.standard) {
            drag?.dropping = true
        } completion: {
            if drag?.dropping == true { drag = nil }
        }
    }

    /// The item under the finger, drawn above everything so that the others can move under it.
    @ViewBuilder private var lifted: some View {
        if let drag {
            let up = !drag.dropping
            let home = frames[drag.id] ?? .zero
            let x = up ? drag.finger.x - origin.x - drag.grab.width : home.minX
            let y = up ? drag.finger.y - origin.y - drag.grab.height : home.minY
            Group {
                if drag.isTile, let tile = draft.tiles.first(where: { $0.id == drag.id }) {
                    face(tile)
                } else if let section = HomeSection(rawValue: drag.id) {
                    sectionFace(section)
                }
            }
            .frame(width: drag.size.width, height: drag.size.height)
            .scaleEffect(up && !reduceMotion ? 1.08 : 1)
            .rotationEffect(.degrees(up && !reduceMotion ? -1.5 : 0))
            .shadow(color: .black.opacity(up ? 0.35 : 0), radius: 24, y: 14)
            .offset(x: x, y: y)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    // MARK: Actions

    private func step(_ id: String, _ direction: HomeEditDraft.Direction) {
        withAnimation(PM.standard) { session.draft.step(tile: id, direction, columns: columns) }
    }

    private func step(_ section: HomeSection, _ by: Int) {
        withAnimation(PM.standard) { session.draft.step(section: section, by: by) }
    }

    private func tileStep(_ id: String, _ title: String, _ symbol: String,
                          _ direction: HomeEditDraft.Direction) -> HomeEditActionsSheet.Step {
        HomeEditActionsSheet.Step(title: title, symbol: symbol,
                                  enabled: draft.destination(tile: id, direction, columns: columns) != nil,
                                  action: { step(id, direction) })
    }

    @ViewBuilder private func actions(_ item: Selected) -> some View {
        switch item {
        case .tile(let id):
            if let index = draft.tiles.firstIndex(where: { $0.id == id }) {
                let tile = draft.tiles[index]
                HomeEditActionsSheet(
                    title: HomeTileText.title(tile),
                    subtitle: T("Плитка {0} з {1}", index + 1, draft.tiles.count),
                    icon: AnyView(HomeTileCover(tile: tile)),
                    steps: [tileStep(id, T("Ліворуч"), "arrow.left", .left),
                            tileStep(id, T("Праворуч"), "arrow.right", .right),
                            tileStep(id, T("Вище"), "arrow.up", .up),
                            tileStep(id, T("Нижче"), "arrow.down", .down)],
                    toggleTitle: tile.large ? T("Мала плитка") : T("Велика плитка"),
                    toggleSymbol: tile.large ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                    toggle: { withAnimation(PM.standard) { session.draft.toggleLarge(id) } },
                    remove: { withAnimation(PM.standard) { session.draft.remove(tile: id) } })
            }
        case .section(let section):
            if let index = draft.visible.firstIndex(of: section) {
                let list = draft.lists.contains(section.rawValue)
                HomeEditActionsSheet(
                    title: section.title,
                    subtitle: T("Плитка {0} з {1}", index + 1, draft.visible.count),
                    icon: nil,
                    steps: [HomeEditActionsSheet.Step(title: T("Вище"), symbol: "arrow.up", enabled: index > 0,
                                                      action: { step(section, -1) }),
                            HomeEditActionsSheet.Step(title: T("Нижче"), symbol: "arrow.down",
                                                      enabled: index < draft.visible.count - 1,
                                                      action: { step(section, 1) })],
                    toggleTitle: section.canBeList ? (list ? T("Стрічка") : T("Список")) : nil,
                    toggleSymbol: list ? "rectangle.grid.1x2" : "list.bullet",
                    toggle: { withAnimation(PM.standard) { session.draft.setList(section, !list) } },
                    remove: { withAnimation(PM.standard) { session.draft.setShown(section.rawValue, false) } })
            }
        }
    }
}

/// HM-5: the same moves without dragging.
struct HomeEditActionsSheet: View {
    struct Step {
        let title: String
        let symbol: String
        let enabled: Bool
        let action: () -> Void
    }
    let title: String
    let subtitle: String
    let icon: AnyView?
    let steps: [Step]
    let toggleTitle: String?
    let toggleSymbol: String
    let toggle: () -> Void
    let remove: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PhoneCompactSheet(title: title, subtitle: subtitle, leading: icon) {
            HStack(spacing: PD.tight) {
                ForEach(steps.indices, id: \.self) { index in
                    let step = steps[index]
                    Button(action: step.action) {
                        VStack(spacing: 4) {
                            Image(systemName: step.symbol).font(.system(size: 20))
                            Text(step.title).font(.caption).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(Color.primary.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: PD.heroRadius, style: .continuous))
                    }
                    .disabled(!step.enabled)
                    .opacity(step.enabled ? 1 : 0.4)
                }
            }
            .buttonStyle(.plain)
            VStack(spacing: 0) {
                if let toggleTitle {
                    row(toggleTitle, symbol: toggleSymbol, action: toggle)
                    PhoneDivider()
                }
                row(T("Прибрати з Головної"), symbol: "eye.slash") {
                    remove()
                    dismiss()
                }
            }
            .background(Color.primary.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: PD.heroRadius, style: .continuous))
        }
    }

    private func row(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: PD.gap) {
                Text(title).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: symbol).accessibilityHidden(true)
            }
            .padding(.horizontal, 16).frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The tiles of Home laid out as `HomeTiles.rows` would, but from one flat list: a tile keeps its view (and the
/// finger on it) when it moves to another row.
struct HomeTileLayout: Layout {
    struct Large: LayoutValueKey { static let defaultValue = false }
    /// The "+ tile" cell: alone in its row it takes half of it, not all.
    struct Plus: LayoutValueKey { static let defaultValue = false }
    let columns: Int

    private func frames(_ width: CGFloat, _ subviews: Subviews) -> [CGRect] {
        let cells = subviews.indices.map { HomeTile(kind: .liked, ref: String($0), large: subviews[$0][Large.self]) }
        var result = Array(repeating: CGRect.zero, count: subviews.count)
        var y: CGFloat = 0
        for row in HomeTiles.rows(cells, columns: columns) {
            let indices = row.compactMap { Int($0.ref) }
            let alone = indices.count == 1 && (row[0].large || !subviews[indices[0]][Plus.self])
            let cell = columns < 2 || alone ? width : (width - PD.tight) / 2
            let height = indices.map { subviews[$0].sizeThatFits(ProposedViewSize(width: cell, height: nil)).height }
                .max() ?? 0
            for (column, index) in indices.enumerated() {
                result[index] = CGRect(x: CGFloat(column) * (cell + PD.tight), y: y, width: cell, height: height)
            }
            y += height + PD.tight
        }
        return result
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 353
        let height = frames(width, subviews).map(\.maxY).max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, frame) in frames(bounds.width, subviews).enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                                  proposal: ProposedViewSize(frame.size))
        }
    }
}

/// The small rocking of tiles that can be moved.
private struct HomeWobble: ViewModifier {
    let on: Bool
    /// Neighbours rock the opposite way.
    let mirrored: Bool

    func body(content: Content) -> some View {
        if on {
            content.phaseAnimator(mirrored ? [0.6, -0.6] : [-0.6, 0.6]) { view, angle in
                view.rotationEffect(.degrees(angle))
            } animation: { _ in .easeInOut(duration: 0.13) }
        } else {
            content
        }
    }
}

/// Scrolls the page while a dragged item is held near its top or bottom.
@MainActor final class HomeAutoScroller {
    weak var view: UIScrollView?
    private var task: Task<Void, Never>?
    private var direction: CGFloat = 0

    func follow(_ y: CGFloat) {
        guard let view else { return }
        let frame = view.convert(view.bounds, to: nil)
        let top = frame.minY + view.adjustedContentInset.top
        let bottom = frame.maxY - view.adjustedContentInset.bottom
        run(y < top + 80 ? -1 : y > bottom - 80 ? 1 : 0)
    }

    func run(_ new: CGFloat) {
        guard new != direction else { return }
        direction = new
        task?.cancel()
        guard new != 0 else { return }
        task = Task { [weak self] in
            while !Task.isCancelled, let view = self?.view {
                let low = -view.adjustedContentInset.top
                let high = max(low, view.contentSize.height - view.bounds.height + view.adjustedContentInset.bottom)
                view.contentOffset.y = min(high, max(low, view.contentOffset.y + 6 * new))
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }
}

/// Finds the page's scroll view above this spot.
private struct HomeScrollProbe: UIViewRepresentable {
    let scroller: HomeAutoScroller

    final class Probe: UIView {
        var scroller: HomeAutoScroller?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            var above = superview
            while let view = above, !(view is UIScrollView) { above = view.superview }
            guard let scroll = above as? UIScrollView, window != nil else { return }
            scroller?.view = scroll
            if HomeEditSession.shared.toTop {
                HomeEditSession.shared.toTop = false
                // After the folded sections have taken their places.
                DispatchQueue.main.async {
                    scroll.setContentOffset(CGPoint(x: 0, y: -scroll.adjustedContentInset.top), animated: true)
                }
            }
        }
    }

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        probe.scroller = scroller
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) {}
}
