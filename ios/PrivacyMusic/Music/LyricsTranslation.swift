import Foundation
import NaturalLanguage

/// Translation of lyrics lines (0.7.3, N5). The translating itself is done by the iPhone (Apple's Translation);
/// this part decides what to ask for and puts the answers back by line.
enum LyricsTranslation {
    static let key = "phone.lyrics.translate"

    /// The interface language as Apple names it.
    static func target(_ language: String = I18n.current) -> String { language == "zh" ? "zh-Hans" : language }

    /// The language of the text, or nil when there is nothing to translate: unknown, or already the target.
    static func source(of lines: [String], target: String) -> String? {
        let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let found = recognizer.dominantLanguage, found != .undetermined,
              found.rawValue.prefix(2) != target.prefix(2) else { return nil }
        return found.rawValue
    }

    /// The lines worth asking about, each with its place in the text.
    static func requests(_ lines: [String]) -> [(index: Int, text: String)] {
        lines.enumerated().compactMap { index, line in
            line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : (index, line)
        }
    }

    /// Line number → translation. `translate` answers in the order it was asked; a short answer is dropped whole.
    static func run(_ lines: [String], translate: ([String]) async throws -> [String]) async -> [Int: String] {
        let asked = requests(lines)
        guard !asked.isEmpty, let answers = try? await translate(asked.map(\.text)), answers.count == asked.count else {
            return [:]
        }
        var result: [Int: String] = [:]
        for (request, answer) in zip(asked, answers) where answer != request.text { result[request.index] = answer }
        return result
    }
}
