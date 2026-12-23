import Foundation
import CoreGraphics

/// Home as it is being arranged (HM): a copy of the saved keys that is written once, on "Done".
struct HomeEditDraft: Equatable {
    var tiles: [HomeTile] = []
    /// True while the tiles are the automatic ones: nothing is saved for them.
    var automatic = true
    var order = HomeSection.allCases
    var hidden: Set<String> = []
    var lists: Set<String> = []

    init() {}

    init(tiles raw: String, order: String, hidden: String, styles: String, automaticTiles: [HomeTile]) {
        let saved = HomeTiles.decode(raw)
        tiles = saved ?? automaticTiles
        automatic = saved == nil
        self.order = HomeSection.order(order)
        self.hidden = HomeSection.hidden(hidden)
        lists = HomeTiles.listSections(styles)
    }

    static func defaults(_ automaticTiles: [HomeTile]) -> HomeEditDraft {
        var draft = HomeEditDraft()
        draft.tiles = automaticTiles
        return draft
    }

    var visible: [HomeSection] { order.filter { !hidden.contains($0.rawValue) } }
    var hiddenSections: [HomeSection] { order.filter { hidden.contains($0.rawValue) } }
    var youtubeShown: Bool { !hidden.contains(HomeSection.youtube) }

    // MARK: Tiles

    mutating func move(tile id: String, to index: Int) {
        guard let from = tiles.firstIndex(where: { $0.id == id }), tiles.indices.contains(index), from != index else { return }
        let tile = tiles.remove(at: from)
        tiles.insert(tile, at: index)
        automatic = false
    }

    mutating func remove(tile id: String) {
        guard tiles.contains(where: { $0.id == id }) else { return }
        tiles.removeAll { $0.id == id }
        automatic = false
    }

    mutating func pin(_ tile: HomeTile) {
        guard tiles.count < HomeTiles.limit, !tiles.contains(where: { $0.id == tile.id }) else { return }
        tiles.append(tile)
        automatic = false
    }

    mutating func toggleLarge(_ id: String) {
        guard let index = tiles.firstIndex(where: { $0.id == id }) else { return }
        tiles[index].large.toggle()
        automatic = false
    }

    enum Direction { case left, right, up, down }

    /// Where a tile goes with one step, or nil at an edge.
    func destination(tile id: String, _ direction: Direction, columns: Int) -> Int? {
        guard let from = tiles.firstIndex(where: { $0.id == id }) else { return nil }
        switch direction {
        case .left: return from > 0 ? from - 1 : nil
        case .right: return from < tiles.count - 1 ? from + 1 : nil
        case .up, .down:
            let rows = HomeTiles.rows(tiles, columns: columns)
            guard let row = rows.firstIndex(where: { $0.contains { $0.id == id } }),
                  let column = rows[row].firstIndex(where: { $0.id == id }) else { return nil }
            let next = direction == .up ? row - 1 : row + 1
            guard rows.indices.contains(next) else { return nil }
            let other = rows[next][min(column, rows[next].count - 1)]
            return tiles.firstIndex { $0.id == other.id }
        }
    }

    mutating func step(tile id: String, _ direction: Direction, columns: Int) {
        if let to = destination(tile: id, direction, columns: columns) { move(tile: id, to: to) }
    }

    // MARK: Sections

    /// `index` counts the shown sections; hidden ones keep their places.
    mutating func move(section: HomeSection, to index: Int) {
        var shown = visible
        guard let from = shown.firstIndex(of: section), shown.indices.contains(index), from != index else { return }
        shown.remove(at: from)
        shown.insert(section, at: index)
        var next = shown.makeIterator()
        order = order.map { hidden.contains($0.rawValue) ? $0 : next.next() ?? $0 }
    }

    mutating func step(section: HomeSection, by: Int) {
        guard let from = visible.firstIndex(of: section) else { return }
        move(section: section, to: from + by)
    }

    mutating func setShown(_ id: String, _ shown: Bool) {
        if shown { hidden.remove(id) } else { hidden.insert(id) }
    }

    mutating func setList(_ section: HomeSection, _ list: Bool) {
        if list { lists.insert(section.rawValue) } else { lists.remove(section.rawValue) }
    }

    // MARK: Drag and saving

    /// The item whose frame holds the finger.
    static func target(for point: CGPoint, ids: [String], frames: [String: CGRect]) -> Int? {
        ids.firstIndex { frames[$0]?.contains(point) == true }
    }

    /// The keys to write, in their old formats; untouched ones are left alone (absent stays absent).
    func changes(from initial: HomeEditDraft) -> [String: String] {
        var result: [String: String] = [:]
        if automatic {
            if !initial.automatic { result[HomeTiles.key] = "" }
        } else if initial.automatic || tiles != initial.tiles {
            result[HomeTiles.key] = HomeTiles.encode(tiles)
        }
        if order != initial.order {
            result[Customize.sectionsKey] = order == HomeSection.allCases ? "" : order.map(\.rawValue).joined(separator: ",")
        }
        if hidden != initial.hidden { result[Customize.hiddenKey] = hidden.sorted().joined(separator: ",") }
        if lists != initial.lists { result[HomeTiles.styleKey] = lists.sorted().joined(separator: ",") }
        return result
    }
}
