import Combine
import SwiftUI

/// The tempo and key a list shows beside a song: two numbers from its saved map, read once, off the main thread.
@MainActor final class MixFacts: ObservableObject {
    struct Facts: Equatable, Sendable {
        let bpm: Int
        /// «8A»; nil when the key was not found.
        let camelot: String?
    }

    /// nil facts are kept too, so that a song without a map is not looked for at every redraw.
    private final class Entry {
        let facts: Facts?
        init(_ facts: Facts?) { self.facts = facts }
    }

    static let shared = MixFacts()
    /// The song whose facts were read or forgotten: only its own row looks again.
    let changed = PassthroughSubject<String, Never>()
    private let cache = NSCache<NSString, Entry>()
    private var reading: Set<String> = []
    private let store: TrackMapStore

    init(store: TrackMapStore = TrackMapStore()) {
        self.store = store
        cache.countLimit = 500
    }

    /// What is known now. An unknown song is read behind, and `version` grows when it has been.
    func facts(for key: String) -> Facts? {
        if let entry = cache.object(forKey: key as NSString) { return entry.facts }
        if !reading.contains(key) { Task { await load(key) } }
        return nil
    }

    /// What was read already, without starting a read; the outer nil = not read yet.
    func known(_ key: String) -> Facts?? { cache.object(forKey: key as NSString).map(\.facts) }

    /// Held back while a list is being scrolled: the default run loop mode comes back when it stops.
    private func announce(_ key: String) {
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated { self?.changed.send(key) }
        }
    }

    func load(_ key: String) async {
        guard reading.insert(key).inserted else { return }
        let store = store
        let facts = await Task.detached(priority: .utility) { MixFacts.read(store.map(for: key)) }.value
        // Forgotten while being read: the map has changed since.
        guard reading.remove(key) != nil else { return }
        cache.setObject(Entry(facts), forKey: key as NSString)
        announce(key)
    }

    /// A new map was saved for this song.
    func forget(_ key: String) {
        cache.removeObject(forKey: key as NSString)
        reading.remove(key)
        announce(key)
    }

    nonisolated static func read(_ map: TrackMap?) -> Facts? {
        guard let map, map.bpm > 0 else { return nil }
        return Facts(bpm: Int(map.bpm.rounded()), camelot: map.key.map(camelot))
    }

    nonisolated static func camelot(_ key: Int) -> String { "\(Camelot.number(key))\(key < 12 ? "B" : "A")" }
}

/// «8A» on sand.
private struct MixKeyPill: View {
    let text: String

    var body: some View {
        Text(text).font(.caption.weight(.bold))
            .foregroundStyle(Color(.sRGB, red: 42 / 255, green: 29 / 255, blue: 20 / 255, opacity: 1))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Color(.sRGB, red: 233 / 255, green: 214 / 255, blue: 191 / 255, opacity: 1),
                        in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

/// At the right of a row: the tempo over the key and the length. Both lines and their width are held from the
/// start, so that a song's analysis arriving moves nothing in the list: it only fades in.
struct MixFactsColumn: View {
    let key: String
    let duration: Double?
    @State private var facts: MixFacts.Facts?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var type

    init(key: String, duration: Double?) {
        self.key = key
        self.duration = duration
        // Already known: it is there with the row, without a fade.
        _facts = State(initialValue: MixFacts.shared.known(key) ?? nil)
    }

    var body: some View {
        // The widest it can be, unseen: the column's size does not depend on the song.
        column(bpm: T("{0} BPM", 888), camelot: "12A", length: (duration ?? 0) >= 3600 ? "8:88:88" : "88:88")
            .hidden()
            .overlay(alignment: .trailing) {
                column(bpm: facts.map { T("{0} BPM", $0.bpm) }, camelot: facts?.camelot,
                       length: duration.map { formatTime($0) })
            }
            .monospacedDigit().lineLimit(1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.25).speed(PM.rate), value: facts)
            .onAppear { read() }
            .onReceive(MixFacts.shared.changed) { changed in
                if changed == key { read() }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
    }

    private func read() {
        if let known = MixFacts.shared.known(key) {
            facts = known
        } else {
            _ = MixFacts.shared.facts(for: key)
        }
    }

    private func column(bpm: String?, camelot: String?, length: String?) -> some View {
        VStack(alignment: .trailing, spacing: 4) {
            // With the largest text only the key and the length: the names need the width.
            if !type.isAccessibilitySize {
                Text(bpm ?? " ").font(.subheadline).opacity(bpm == nil ? 0 : 1)
            }
            HStack(spacing: 6) {
                if let camelot { MixKeyPill(text: camelot).transition(.opacity) }
                if let length { Text(length).font(.subheadline).foregroundStyle(.secondary) }
            }
        }
    }

    private var label: String {
        [facts.map { T("{0} BPM", $0.bpm) }, facts?.camelot, duration.map { formatTime($0) }].compactMap { $0 }
            .joined(separator: ", ")
    }
}
