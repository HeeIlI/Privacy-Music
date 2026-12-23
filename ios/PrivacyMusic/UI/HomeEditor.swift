import SwiftUI

/// "Change Home" (F31): tiles and sections are reordered by their handles, hidden, resized and pinned in one place.
struct HomeEditor: View {
    /// The automatic tiles, shown while nothing was arranged yet.
    let automatic: [HomeTile]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @AppStorage(HomeTiles.key) private var raw = ""
    @AppStorage(HomeTiles.styleKey) private var styles = ""
    @AppStorage(Customize.sectionsKey) private var order = ""
    @AppStorage(Customize.hiddenKey) private var hidden = ""
    @State private var adding = false
    var palette = PhonePalette()

    init(automatic: [HomeTile]) {
        self.automatic = automatic
    }

    private var tiles: [HomeTile] { HomeTiles.decode(raw) ?? automatic }

    private func save(_ tiles: [HomeTile]) {
        withAnimation(PM.standard) { raw = HomeTiles.encode(tiles) }
    }

    private var sections: [HomeSection] { HomeSection.visible(order: order, hidden: hidden) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text(T("Перетягніть, щоб змінити порядок")).font(.footnote).foregroundStyle(palette.secondaryText)
                        .frame(maxWidth: .infinity)
                    tileGrid
                    sectionList
                    hiddenList
                }
                .padding(16)
            }
            .background { PhoneBackdrop() }
            .navigationTitle(T("Головна")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(T("Як було")) {
                        withAnimation(PM.standard) { raw = ""; styles = ""; order = ""; hidden = "" }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(T("Готово")) { dismiss() }.fontWeight(.semibold)
                }
            }
            .sheet(isPresented: $adding) {
                HomePinSheet(tiles: tiles) { save($0) }.phoneSheet()
            }
        }
    }

    private var tileGrid: some View {
        VStack(alignment: .leading, spacing: PD.tight) {
            heading(T("Плитки"))
            ReorderGrid(items: tiles, columns: type.isAccessibilitySize ? 1 : 2, move: { save($0) }) { tile, handle in
                HStack(spacing: 0) {
                    remove(tile.title) { save(tiles.filter { $0.id != tile.id }) }
                    Text(HomeTileText.title(tile)).font(.footnote.weight(.semibold)).lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        save(tiles.map { var t = $0; if t.id == tile.id { t.large.toggle() }; return t })
                    } label: {
                        Image(systemName: tile.large ? "rectangle.fill" : "rectangle.split.2x1")
                            .frame(width: 32, height: PD.hit)
                    }
                    .accessibilityLabel(tile.large ? T("Велика") : T("Мала"))
                    handle
                }
                .frame(minHeight: 56)
                .background(PhoneCardFill(radius: PD.heroRadius))
            }
            if tiles.count < HomeTiles.limit {
                Button { adding = true } label: {
                    Label(T("Додати"), systemImage: "plus").font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: PD.hit)
                        .background(PhoneCardFill(radius: PD.heroRadius))
                }
                .accessibilityIdentifier("home.add")
            }
        }
        .buttonStyle(.plain)
    }

    private var sectionList: some View {
        VStack(alignment: .leading, spacing: PD.tight) {
            heading(T("Розділи"))
            ReorderGrid(items: sections.map { SectionItem(section: $0) }, columns: 1, move: { moved in
                let rest = HomeSection.order(order).filter { !sections.contains($0) }
                order = (moved.map(\.section) + rest).map(\.rawValue).joined(separator: ",")
            }) { item, handle in
                HStack(spacing: 0) {
                    remove(item.section.title) { show(item.section.rawValue, false) }
                    Text(item.section.title).font(.body).frame(maxWidth: .infinity, alignment: .leading)
                    if item.section.canBeList {
                        let list = HomeTiles.listSections(styles).contains(item.section.rawValue)
                        Button { styles = HomeTiles.toggling(item.section.rawValue, in: styles) } label: {
                            Image(systemName: list ? "list.bullet" : "rectangle.grid.1x2")
                                .frame(width: PD.hit, height: PD.hit)
                        }
                        .accessibilityLabel(list ? T("Список") : T("Стрічка"))
                    }
                    handle
                }
                .frame(minHeight: 56)
                .background(PhoneCardFill(radius: PD.heroRadius))
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var hiddenList: some View {
        let off = HomeSection.hidden(hidden)
        let gone = HomeSection.order(order).filter { off.contains($0.rawValue) }
        VStack(alignment: .leading, spacing: PD.tight) {
            if !gone.isEmpty {
                heading(T("Сховані"))
                ForEach(gone, id: \.self) { section in
                    Button { show(section.rawValue, true) } label: {
                        HStack(spacing: PD.gap) {
                            Image(systemName: "plus.circle.fill").foregroundStyle(palette.tint)
                            Text(section.title)
                            Spacer()
                        }
                        .padding(.horizontal, PD.gap).frame(minHeight: 56)
                        .background(PhoneCardFill(radius: PD.heroRadius))
                    }
                    .buttonStyle(.plain)
                }
            }
            Toggle(T("Добірки YouTube Music"), isOn: Binding(get: { !off.contains(HomeSection.youtube) },
                                                             set: { show(HomeSection.youtube, $0) }))
                .tint(palette.tint)
                .padding(.horizontal, PD.gap).frame(minHeight: 56)
                .background(PhoneCardFill(radius: PD.heroRadius))
        }
    }

    private func show(_ id: String, _ shown: Bool) {
        withAnimation(PM.standard) { hidden = HomeSection.setting(id, shown: shown, in: hidden) }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.title3.bold()).accessibilityAddTraits(.isHeader)
    }

    private func remove(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "minus.circle").font(.title3).foregroundStyle(palette.secondaryText)
                .frame(width: PD.hit, height: PD.hit)
        }
        .accessibilityLabel(T("Прибрати") + ", " + name)
    }

    private struct SectionItem: Identifiable {
        let section: HomeSection
        var id: String { section.rawValue }
    }
}

enum HomeTileText {
    static func title(_ tile: HomeTile) -> String {
        switch tile.kind {
        case .liked: return T("Вподобані")
        case .downloads: return T("Завантажено")
        case .history: return T("Історія")
        default: return tile.title
        }
    }
}

/// A grid whose cells are dragged by a handle; the others make room as it passes over them.
struct ReorderGrid<Item: Identifiable, Cell: View>: View where Item.ID == String {
    private let items: [Item]
    private let columns: Int
    private let move: ([Item]) -> Void
    private let cell: (Item, AnyView) -> Cell
    @State private var frames: [String: CGRect] = [:]
    @State private var dragged: String?
    @State private var finger = CGPoint.zero
    /// Where the cell was taken, from its own corner.
    @State private var grab = CGSize.zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(items: [Item], columns: Int, move: @escaping ([Item]) -> Void,
         @ViewBuilder cell: @escaping (Item, AnyView) -> Cell) {
        self.items = items
        self.columns = columns
        self.move = move
        self.cell = cell
    }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: PD.tight), count: columns), spacing: PD.tight) {
            ForEach(items) { item in
                let lifted = dragged == item.id
                let origin = frames[item.id]?.origin ?? .zero
                cell(item, AnyView(handle(item)))
                    .scaleEffect(lifted && !reduceMotion ? 1.05 : 1)
                    .shadow(color: .black.opacity(lifted ? 0.3 : 0), radius: 10, y: 4)
                    .offset(x: lifted ? finger.x - grab.width - origin.x : 0,
                            y: lifted ? finger.y - grab.height - origin.y : 0)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("home.reorder")) } action: { frames[item.id] = $0 }
                    .zIndex(lifted ? 1 : 0)
                    .accessibilityAction(named: Text(T("Перемістити вище"))) { step(item.id, -1) }
                    .accessibilityAction(named: Text(T("Перемістити нижче"))) { step(item.id, 1) }
            }
        }
        .coordinateSpace(.named("home.reorder"))
        .sensoryFeedback(.selection, trigger: items.map(\.id))
        .sensoryFeedback(.impact(weight: .medium), trigger: dragged) { _, new in new != nil }
    }

    private func handle(_ item: Item) -> some View {
        Image(systemName: "line.3.horizontal")
            .foregroundStyle(.secondary)
            .frame(width: PD.hit, height: PD.hit)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .named("home.reorder"))
                    .onChanged { value in
                        if dragged != item.id {
                            let origin = frames[item.id]?.origin ?? .zero
                            grab = CGSize(width: value.startLocation.x - origin.x, height: value.startLocation.y - origin.y)
                            dragged = item.id
                        }
                        finger = value.location
                        if let over = items.first(where: { $0.id != item.id && frames[$0.id]?.contains(value.location) == true }),
                           let from = items.firstIndex(where: { $0.id == item.id }),
                           let to = items.firstIndex(where: { $0.id == over.id }) {
                            place(from, at: to)
                        }
                    }
                    .onEnded { _ in withAnimation(PM.quick) { dragged = nil } }
            )
            .accessibilityHidden(true)
    }

    private func place(_ from: Int, at to: Int) {
        var list = items
        let item = list.remove(at: from)
        list.insert(item, at: to)
        withAnimation(PM.quick) { move(list) }
    }

    private func step(_ id: String, _ by: Int) {
        guard let from = items.firstIndex(where: { $0.id == id }), items.indices.contains(from + by) else { return }
        place(from, at: from + by)
    }
}

/// "Pin to Home": playlists, albums and artists from the person's own library.
struct HomePinSheet: View {
    private enum Kind: Hashable { case playlists, albums, artists }
    let save: ([HomeTile]) -> Void
    @EnvironmentObject private var music: MusicLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var tiles: [HomeTile]
    @State private var kind = Kind.playlists
    @State private var query = ""
    var palette = PhonePalette()

    init(tiles: [HomeTile], save: @escaping ([HomeTile]) -> Void) {
        _tiles = State(initialValue: tiles)
        self.save = save
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker(T("Закріпити на головній"), selection: $kind) {
                        Text(T("Плейлисти")).tag(Kind.playlists)
                        Text(T("Альбоми")).tag(Kind.albums)
                        Text(T("Виконавці")).tag(Kind.artists)
                    }
                    .pickerStyle(.segmented)
                }.phoneRows()
                Section {
                    ForEach(candidates) { tile in row(tile) }
                }.phoneRows()
            }
            .searchable(text: $query)
            .scrollContentBackground(.hidden)
            .navigationTitle(T("Закріпити на головній")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button(T("Готово")) { dismiss() }.fontWeight(.semibold) }
            }
        }
    }

    private func row(_ tile: HomeTile) -> some View {
        let pinned = tiles.contains { $0.id == tile.id }
        return Button {
            if pinned { tiles.removeAll { $0.id == tile.id } }
            else if tiles.count < HomeTiles.limit { tiles.append(tile) }
            save(tiles)
        } label: {
            HStack {
                Text(HomeTileText.title(tile)).foregroundStyle(.primary).lineLimit(2)
                Spacer()
                Image(systemName: pinned ? "checkmark.circle.fill" : "plus.circle").foregroundStyle(palette.tint)
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        .disabled(!pinned && tiles.count >= HomeTiles.limit)
        .accessibilityAddTraits(pinned ? .isSelected : [])
    }

    private var candidates: [HomeTile] {
        let all: [HomeTile]
        switch kind {
        case .playlists:
            all = [HomeTile(kind: .liked), HomeTile(kind: .downloads), HomeTile(kind: .history)]
                + music.playlists.map { HomeTile(kind: .playlist, ref: $0.id, title: $0.name) }
        case .albums:
            var seen = Set<String>()
            all = (music.liked + music.playlists.flatMap(\.songs) + music.history).compactMap { song -> HomeTile? in
                guard let album = song.album, let id = album.id, seen.insert(id).inserted else { return nil }
                return HomeTile(kind: .album, ref: id, title: album.name, thumbnail: song.thumbnail)
            }
        case .artists:
            var seen = Set<String>()
            let chosen = PhoneTaste.shared.artists.compactMap { artist -> HomeTile? in
                guard let id = artist.browseID, seen.insert(id).inserted else { return nil }
                return HomeTile(kind: .artist, ref: id, title: artist.name, thumbnail: artist.thumbnail)
            }
            all = chosen + (music.liked + music.history).flatMap(\.artists).compactMap { artist -> HomeTile? in
                guard let id = artist.id, seen.insert(id).inserted else { return nil }
                return HomeTile(kind: .artist, ref: id, title: artist.name)
            }
        }
        let needle = query.trimmingCharacters(in: .whitespaces)
        return needle.isEmpty ? all : all.filter { HomeTileText.title($0).localizedStandardContains(needle) }
    }
}
