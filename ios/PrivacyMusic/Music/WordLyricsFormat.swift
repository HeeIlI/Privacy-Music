import Foundation

/// Better Lyrics (TTML) and NetEase (yrc) word timing → enhanced LRC rows that PhoneLyrics.stamped() reads.
/// A 1:1 port of Android LyricsRepo.kt (wordRow, yrcToLrc, ttmlToLrc, rushed) of upstream 3.4.5.
enum WordLyricsFormat {
    /// One timed piece of a line (ms); a piece that is only a space is the space between two words.
    struct Piece: Equatable {
        let start: Int
        let end: Int
        let text: String
    }

    static func stamp(_ ms: Int) -> String {
        let m = max(0, ms)
        return String(format: "%02d:%02d.%03d", m / 60_000, m / 1000 % 60, m % 1000)
    }

    /// "[start]<t>word <t>word<end>". A word sung to its end before the next one starts gets an end tag too,
    /// so the fill waits in the space instead of creeping through the word.
    static func wordRow(_ pieces: [Piece]) -> String? {
        var out = ""
        var lastEnd: Int?
        var first: Int?
        var space = false
        for piece in pieces {
            let text = piece.text.replacingOccurrences(of: "\r\n", with: " ")
                .replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
            let word = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if word.isEmpty { space = space || !text.isEmpty; continue }
            space = space || text.first?.isWhitespace == true
            if let lastEnd, space {
                if lastEnd < piece.start { out += "<" + stamp(lastEnd) + ">" }
                out += " "
            }
            if first == nil { first = piece.start }
            out += "<" + stamp(piece.start) + ">" + word
            space = text.last?.isWhitespace == true
            lastEnd = max(piece.end, piece.start)
        }
        guard let first, let lastEnd else { return nil }
        return "[\(stamp(first))]\(out)<\(stamp(lastEnd))>"
    }

    private static let yrcHead = regex(#"^\s*\[(\d+),(\d+)\](.*)$"#)
    private static let yrcPiece = regex(#"\((\d+),(\d+),-?\d+\)"#)
    private static let yrcTimed = regex(#"\((\d+),(\d+),-?\d+\)([^(]*)"#)

    /// NetEase "yrc": "[line start,length](start,length,0)word(start,length,0)word …" (ms). Its credit lines are JSON.
    static func yrcToLRC(_ yrc: String) -> String {
        yrc.components(separatedBy: .newlines).compactMap { line -> String? in
            guard let head = matches(yrcHead, line).first, let body = group(head, 3, line) else { return nil }
            let tags = matches(yrcPiece, body)
            let ns = body as NSString
            let pieces = tags.enumerated().compactMap { index, tag -> Piece? in
                guard let start = group(tag, 1, body).flatMap(Int.init),
                      let length = group(tag, 2, body).flatMap(Int.init) else { return nil }
                let from = tag.range.location + tag.range.length
                let to = index + 1 < tags.count ? tags[index + 1].range.location : ns.length
                let (end, overflow) = start.addingReportingOverflow(length)
                guard !overflow, end <= 86_400_000 else { return nil }
                return Piece(start: start, end: end,
                             text: ns.substring(with: NSRange(location: from, length: to - from)))
            }
            return wordRow(pieces)
        }.joined(separator: "\n")
    }

    /// NetEase times some songs it has no real timing for by giving letters a few hundredths of a second each — worse
    /// than no word timing at all. Real timing has almost no pieces that short.
    static func rushed(_ yrc: String) -> Bool {
        let lengths = matches(yrcTimed, yrc).compactMap { match -> Int? in
            guard let text = group(match, 3, yrc), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return nil }
            return group(match, 2, yrc).flatMap(Int.init)
        }
        return lengths.filter { $0 < 60 }.count * 5 > lengths.count
    }

    private static let ttmlP = regex(#"<p\b([^>]*)>(.*?)</p>"#, .dotMatchesLineSeparators)
    private static let ttmlTag = regex(#"<(/?)([A-Za-z][\w:.\-]*)([^>]*?)(/?)>|([^<]+)"#)
    private static let ttmlAttr = regex(#"([\w:.\-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')"#)
    private static let entity = regex(#"&(#x[0-9a-fA-F]+|#\d+|amp|lt|gt|quot|apos);"#)

    private static func attr(_ tag: String, _ name: String) -> String? {
        guard let match = matches(ttmlAttr, tag).first(where: { group($0, 1, tag) == name }) else { return nil }
        return group(match, 2, tag) ?? group(match, 3, tag)
    }

    private static func ttmlTime(_ s: String) -> Int? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        var seconds = 0.0
        if t.hasSuffix("s") {
            guard let value = Double(t.dropLast()) else { return nil }
            seconds = value
        } else {
            for part in t.split(separator: ":", omittingEmptySubsequences: false) {
                guard let value = Double(part), value >= 0 else { return nil }
                seconds = seconds * 60 + value
            }
        }
        // A day is more than any song; this also keeps Int() from trapping on "inf".
        guard seconds.isFinite, abs(seconds) < 86_400 else { return nil }
        return Int((seconds * 1000).rounded())
    }

    private static func unescape(_ s: String) -> String {
        let ns = s as NSString
        var out = ""
        var last = 0
        for match in matches(entity, s) {
            out += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            last = match.range.location + match.range.length
            guard let name = group(match, 1, s) else { continue }
            switch name {
            case "amp": out += "&"
            case "lt": out += "<"
            case "gt": out += ">"
            case "quot": out += "\""
            case "apos": out += "'"
            default:
                let code = name.hasPrefix("#x") ? UInt32(name.dropFirst(2), radix: 16) : UInt32(name.dropFirst())
                if let scalar = code.flatMap(Unicode.Scalar.init) { out.unicodeScalars.append(scalar) }
            }
        }
        return out + ns.substring(from: last)
    }

    private struct Span {
        let skip: Bool
        let time: (start: Int, end: Int)?
        var text = ""
    }

    /// Better Lyrics answers with TTML, Apple Music's format: a <p begin end> is a line, a <span begin end> inside it a
    /// word or a syllable, and the text between two spans is the space between them. Spans with a role (backing voices,
    /// translations, romanizations) are left out. A line with no timed spans keeps its line timing.
    static func ttmlToLRC(_ ttml: String) -> String {
        matches(ttmlP, ttml).compactMap { paragraph -> String? in
            guard let head = group(paragraph, 1, ttml), let body = group(paragraph, 2, ttml) else { return nil }
            var stack: [Span] = []
            var pieces: [Piece] = []
            var plain = ""
            let gap = Piece(start: 0, end: 0, text: " ")
            for tag in matches(ttmlTag, body) {
                if let raw = group(tag, 5, body) {
                    if stack.contains(where: { $0.skip }) { continue }
                    let text = unescape(raw)
                    if let timed = stack.lastIndex(where: { $0.time != nil }) {
                        stack[timed].text += text
                    } else if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        pieces.append(gap)
                    } else {
                        plain += text
                    }
                    continue
                }
                let name = (group(tag, 2, body) ?? "").lowercased()
                if name == "br" { pieces.append(gap); continue }
                if name != "span" || group(tag, 4, body) == "/" { continue }
                if group(tag, 1, body) == "/" {
                    if let span = stack.popLast(), !span.skip, let time = span.time {
                        pieces.append(Piece(start: time.start, end: time.end, text: span.text))
                    }
                    continue
                }
                let attributes = group(tag, 3, body) ?? ""
                let skip = attr(attributes, "ttm:role") != nil || stack.last?.skip == true
                let time = attr(attributes, "begin").flatMap(ttmlTime).map { begin in
                    (start: begin, end: max(begin, attr(attributes, "end").flatMap(ttmlTime) ?? begin))
                }
                stack.append(Span(skip: skip, time: time))
            }
            if let row = wordRow(pieces) { return row }
            guard let begin = attr(head, "begin").flatMap(ttmlTime) else { return nil }
            let line = plain.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return line.isEmpty ? nil : "[\(stamp(begin))]\(line)"
        }.joined(separator: "\n")
    }

    private static func regex(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression {
        // The patterns are constants; a bad one fails the unit tests at once.
        try! NSRegularExpression(pattern: pattern, options: options)
    }

    private static func matches(_ regex: NSRegularExpression, _ s: String) -> [NSTextCheckingResult] {
        regex.matches(in: s, range: NSRange(s.startIndex..., in: s))
    }

    private static func group(_ match: NSTextCheckingResult, _ index: Int, _ s: String) -> String? {
        Range(match.range(at: index), in: s).map { String(s[$0]) }
    }
}
