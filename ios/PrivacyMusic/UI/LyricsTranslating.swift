import SwiftUI
import Translation

/// Fills `lines` translations for the song on screen; does nothing when switched off or before iOS 18.
struct LyricsTranslating: ViewModifier {
    let trackID: String
    let lines: [String]
    @Binding var translated: [Int: String]
    @AppStorage(LyricsTranslation.key) private var enabled = false

    init(trackID: String, lines: [String], translated: Binding<[Int: String]>) {
        self.trackID = trackID
        self.lines = lines
        _translated = translated
    }

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.modifier(LyricsTranslationSession(trackID: trackID, lines: lines, enabled: enabled, translated: $translated))
        } else {
            content
        }
    }
}

@available(iOS 18.0, *)
private struct LyricsTranslationSession: ViewModifier {
    let trackID: String
    let lines: [String]
    let enabled: Bool
    @Binding var translated: [Int: String]
    @State private var configuration: TranslationSession.Configuration?
    /// Translations made since launch, in memory only.
    @MainActor private static var memory: [String: [Int: String]] = [:]

    init(trackID: String, lines: [String], enabled: Bool, translated: Binding<[Int: String]>) {
        self.trackID = trackID
        self.lines = lines
        self.enabled = enabled
        _translated = translated
    }

    private var key: String { "\(trackID)|\(LyricsTranslation.target())|\(lines.hashValue)|\(enabled)" }

    func body(content: Content) -> some View {
        content
            .translationTask(configuration) { session in
                let current = key, text = lines
                let result = await LyricsTranslation.run(text) { asked in
                    let requests = asked.enumerated().map {
                        TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset))
                    }
                    let responses = try await session.translations(from: requests)
                    let byID = Dictionary(responses.compactMap { response in
                        response.clientIdentifier.map { ($0, response.targetText) }
                    }, uniquingKeysWith: { first, _ in first })
                    return asked.indices.compactMap { byID[String($0)] }
                }
                // An error or a missing language leaves the text as it was, silently.
                guard !Task.isCancelled, current == key, !result.isEmpty else { return }
                if Self.memory.count >= 40 { Self.memory.removeAll() }
                Self.memory[current] = result
                translated = result
            }
            .task(id: key) { prepare() }
    }

    private func prepare() {
        translated = [:]
        guard enabled else { return }
        if let known = Self.memory[key] {
            translated = known
            return
        }
        let target = LyricsTranslation.target()
        guard let source = LyricsTranslation.source(of: lines, target: target) else { return }
        let next = TranslationSession.Configuration(source: Locale.Language(identifier: source),
                                                    target: Locale.Language(identifier: target))
        if configuration?.source == next.source && configuration?.target == next.target {
            configuration?.invalidate()
        } else {
            configuration = next
        }
    }
}
