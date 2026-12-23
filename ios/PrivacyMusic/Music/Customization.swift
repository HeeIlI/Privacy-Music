import Foundation

/// The person's own arrangement (package K). Every key is absent until something is chosen, and the absent value is
/// what 0.7.1 did.
enum Customize {
    static let sectionsKey = "phone.home.sections"
    static let hiddenKey = "phone.home.hidden"
    static let startTabKey = "phone.startTab"
    static let backgroundKey = "phone.player.background"
    static let coverShapeKey = "phone.player.coverShape"
    static let lyricsSizeKey = "phone.lyrics.size"
}

/// The blocks of Home, in their built-in order. The YouTube Music shelves stay last: they can only be hidden.
enum HomeSection: String, CaseIterable {
    case quick, pins, mixes, picks, discoveries, related, recent, liked, added

    static let youtube = "youtube"

    var title: String {
        switch self {
        case .quick: T("Швидкий доступ")
        case .pins: T("Закріплене")
        case .mixes: T("Мікси для вас")
        case .picks: T("Швидкий вибір")
        case .discoveries: T("Схожі")
        case .related: T("Подібні виконавці")
        case .recent: T("Нещодавно слухали")
        case .liked: T("Вподобані")
        case .added: T("Нещодавно додані")
        }
    }

    private static func list(_ raw: String) -> [String] { raw.split(separator: ",").map(String.init) }

    /// The saved order; a section that is new since it was saved goes to its built-in place.
    static func order(_ saved: String) -> [HomeSection] {
        var result: [HomeSection] = []
        for section in list(saved).compactMap(HomeSection.init(rawValue:)) where !result.contains(section) { result.append(section) }
        for (i, section) in allCases.enumerated() where !result.contains(section) {
            let before = allCases.prefix(i).reversed().lazy.compactMap { result.firstIndex(of: $0) }.first
            result.insert(section, at: before.map { $0 + 1 } ?? 0)
        }
        return result
    }

    static func hidden(_ raw: String) -> Set<String> { Set(list(raw)) }

    static func visible(order saved: String, hidden raw: String) -> [HomeSection] {
        let hidden = hidden(raw)
        return order(saved).filter { !hidden.contains($0.rawValue) }
    }

    /// The hidden list after one switch was moved.
    static func setting(_ id: String, shown: Bool, in raw: String) -> String {
        var ids = list(raw).filter { $0 != id }
        if !shown { ids.append(id) }
        return ids.joined(separator: ",")
    }
}
