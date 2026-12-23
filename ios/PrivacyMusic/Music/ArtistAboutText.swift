import Foundation
import NaturalLanguage

/// An artist's description taken apart for reading: a first sentence, short paragraphs and the addresses.
struct ArtistAbout: Equatable {
    struct Link: Equatable {
        let label: String
        let url: URL
        var host: String { url.host() ?? "" }
    }
    let lead: String
    let paragraphs: [String]
    /// In the order they appear, without repeats, five at most.
    let links: [Link]
    var isEmpty: Bool { lead.isEmpty && paragraphs.isEmpty }
}

/// Words and punctuation are never changed: only addresses are cut out and line breaks chosen.
enum ArtistAboutText {
    static let linkLimit = 5
    static let paragraphLimit = 320

    static func parse(_ raw: String, language: String) -> ArtistAbout {
        var links: [ArtistAbout.Link] = []
        var seen = Set<String>()
        var lines: [String] = []
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        for line in raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let text = line as NSString
            let found = (detector?.matches(in: line, range: NSRange(location: 0, length: text.length)) ?? [])
                .filter { ["http", "https"].contains($0.url?.scheme?.lowercased() ?? "") }
            var kept = ""
            var from = 0
            for match in found {
                guard let url = match.url else { continue }
                var before = text.substring(with: NSRange(location: from, length: match.range.location - from))
                let named = name(in: before)
                if let named { before = String(before.dropLast(named.cut)) }
                kept += before
                from = match.range.location + match.range.length
                let host = url.host()?.lowercased() ?? ""
                let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
                if seen.insert(bare + url.path() + (url.query() ?? "")).inserted, links.count < linkLimit {
                    links.append(.init(label: named?.label ?? bare, url: url))
                }
            }
            kept += text.substring(from: from)
            if found.isEmpty {
                lines.append(line.trimmingCharacters(in: .whitespaces))
            } else {
                // A line that held only addresses goes away entirely; it was not a break between paragraphs.
                let rest = kept.trimmingCharacters(in: .whitespaces)
                if rest.rangeOfCharacter(from: .alphanumerics) != nil { lines.append(rest) }
            }
        }

        let blocks = lines.split(whereSeparator: \.isEmpty).map { $0.joined(separator: " ") }
        guard let first = blocks.first else { return ArtistAbout(lead: "", paragraphs: [], links: links) }
        var opening = sentences(first, language: language)
        let lead = opening.isEmpty ? first : opening.removeFirst()
        // The author's own paragraphs are left as they are; one solid block is cut into short ones.
        let paragraphs = blocks.count > 1
            ? (opening.isEmpty ? [] : [opening.joined(separator: " ")]) + blocks.dropFirst()
            : grouped(opening)
        return ArtistAbout(lead: lead, paragraphs: paragraphs, links: links)
    }

    /// The one to four words right before an address («Концерти тут …» → «Концерти»), and how much text they take.
    private static func name(in before: String) -> (label: String, cut: Int)? {
        let end = before.lastIndex { ".!?…".contains($0) }.map { before.index(after: $0) } ?? before.startIndex
        let tail = String(before[end...])
        let marks = CharacterSet(charactersIn: ":—–-→👉 ").union(.whitespaces)
        var words = tail.trimmingCharacters(in: marks).split(separator: " ").map(String.init)
        while let last = words.last, ["тут", "here", "—", "–", "-", ":"].contains(last.lowercased()) { words.removeLast() }
        guard (1...4).contains(words.count) else { return nil }
        let label = words.joined(separator: " ").trimmingCharacters(in: marks)
        return label.isEmpty ? nil : (label, tail.count)
    }

    private static func sentences(_ text: String, language: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        tokenizer.setLanguage(NLLanguage(rawValue: language))
        return tokenizer.tokens(for: text.startIndex..<text.endIndex)
            .map { text[$0].trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// Two sentences to a paragraph, one when two would be too long.
    private static func grouped(_ sentences: [String]) -> [String] {
        var result: [String] = []
        var index = 0
        while index < sentences.count {
            var paragraph = sentences[index]
            index += 1
            if index < sentences.count, paragraph.count + sentences[index].count < paragraphLimit {
                paragraph += " " + sentences[index]
                index += 1
            }
            result.append(paragraph)
        }
        return result
    }
}
