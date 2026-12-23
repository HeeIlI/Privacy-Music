import Foundation

/// One tile at the top of Home, as the person arranged it (F31). Kept on this iPhone only.
struct HomeTile: Codable, Hashable, Identifiable {
    enum Kind: String, Codable { case liked, downloads, history, playlist, album, artist, mix }
    var kind: Kind
    /// The playlist's, album's, artist channel's or mix's id; empty for the three built-in lists.
    var ref = ""
    var title = ""
    var thumbnail: String? = nil
    /// A large tile takes a whole row (F31-B).
    var large = false
    var id: String { kind.rawValue + ":" + ref }
}

/// The saved tiles and how they fill the rows. An empty value means "as it was": the automatic tiles.
enum HomeTiles {
    static let key = "phone.home.tiles"
    static let styleKey = "phone.home.sectionStyles"
    static let limit = 8

    static func decode(_ raw: String) -> [HomeTile]? {
        guard !raw.isEmpty else { return nil }
        return try? JSONDecoder().decode([HomeTile].self, from: Data(raw.utf8))
    }

    static func encode(_ tiles: [HomeTile]) -> String {
        (try? JSONEncoder().encode(tiles)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// A large tile has a row of its own. A small one left without a partner takes the whole row, so there is
    /// never an empty cell and nothing pinned is dropped.
    static func rows(_ tiles: [HomeTile], columns: Int) -> [[HomeTile]] {
        var rows: [[HomeTile]] = []
        var row: [HomeTile] = []
        for tile in tiles {
            if tile.large {
                if !row.isEmpty { rows.append(row); row = [] }
                rows.append([tile])
            } else {
                row.append(tile)
                if row.count >= max(1, columns) { rows.append(row); row = [] }
            }
        }
        if !row.isEmpty { rows.append(row) }
        return rows
    }

    /// Sections shown as a list instead of a ribbon.
    static func listSections(_ raw: String) -> Set<String> { Set(raw.split(separator: ",").map(String.init)) }

    static func toggling(_ section: String, in raw: String) -> String {
        var ids = listSections(raw)
        if ids.remove(section) == nil { ids.insert(section) }
        return ids.sorted().joined(separator: ",")
    }
}

extension HomeSection {
    /// Sections made of songs can be a ribbon or a list.
    var canBeList: Bool { [.pins, .discoveries, .recent, .liked].contains(self) }
}
