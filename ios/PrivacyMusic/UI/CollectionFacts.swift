import Foundation

/// F39: the lines under an album's title. YouTube sends «The Weeknd • Альбом • 2025» as one string: the artist
/// gets a line of its own and everything else one line of facts with one separator.
enum CollectionFacts {
    private static let kinds: Set<String> = ["альбом", "сингл", "ep", "міні-альбом", "плейлист", "album", "single", "playlist"]

    static func split(_ subtitle: String, _ second: String) -> (author: String?, facts: String) {
        func parts(_ text: String) -> [String] {
            text.components(separatedBy: CharacterSet(charactersIn: "•·"))
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        var head = parts(subtitle)
        let author = head.firstIndex { !kinds.contains($0.lowercased()) && Int($0) == nil }.map { head.remove(at: $0) }
        return (author, (head + parts(second)).map(short).joined(separator: " · "))
    }

    /// «1 година 25 хвилин» → «1 год 25 хв», each fact unbreakable.
    static func short(_ fact: String) -> String {
        var text = fact
        for (long, brief) in [("годин[аи]?", "год"), ("хвилин[аи]?", "хв"), ("hours?", "h"), ("minutes?", "min")] {
            text = text.replacingOccurrences(of: "(\\d+)\\s+" + long + "(?!\\p{L})", with: "$1\u{00a0}" + brief,
                                             options: [.regularExpression, .caseInsensitive])
        }
        return text
    }
}
