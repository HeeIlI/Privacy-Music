import SwiftUI
import UIKit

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
    /// Grows when something was read or forgotten, so that the rows look again.
    @Published private(set) var version = 0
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

    func load(_ key: String) async {
        guard reading.insert(key).inserted else { return }
        let store = store
        let facts = await Task.detached(priority: .utility) { MixFacts.read(store.map(for: key)) }.value
        // Forgotten while being read: the map has changed since.
        guard reading.remove(key) != nil else { return }
        cache.setObject(Entry(facts), forKey: key as NSString)
        version += 1
    }

    /// A new map was saved for this song.
    func forget(_ key: String) {
        cache.removeObject(forKey: key as NSString)
        reading.remove(key)
        version += 1
    }

    nonisolated static func read(_ map: TrackMap?) -> Facts? {
        guard let map, map.bpm > 0 else { return nil }
        return Facts(bpm: Int(map.bpm.rounded()), camelot: map.key.map(camelot))
    }

    nonisolated static func camelot(_ key: Int) -> String { "\(Camelot.number(key))\(key < 12 ? "B" : "A")" }

    /// Fills in the maps of a playlist's songs that are already on the phone. Nothing is downloaded.
    static func fill(_ songs: [(id: String, local: URL?)]) async {
        guard MixSettings.working else { return }
        let saved = await Task.detached(priority: .utility) {
            songs.compactMap { song -> (key: String, file: URL)? in
                if let local = song.local { return (local.path, local) }
                return OfflineAudio.file(song.id).map { (song.id, $0) }
            }
        }.value
        guard !saved.isEmpty, !Task.isCancelled else { return }
        _ = await MixAnalysisQueue.shared.fill(saved, stop: { await MixFacts.stopNow() })
    }

    private static func stopNow() -> String? {
        let device = UIDevice.current
        if !device.isBatteryMonitoringEnabled { device.isBatteryMonitoringEnabled = true }
        return MixAnalysisQueue.fillStop(.now, charging: device.batteryState == .charging || device.batteryState == .full,
                                         battery: device.batteryLevel,
                                         busy: PlayerController.shared?.mixBusy ?? false)
    }
}

/// «8A» on sand.
private struct MixKeyPill: View {
    let text: String
    var large = false

    var body: some View {
        Text(text).font((large ? Font.subheadline : .caption).weight(.bold))
            .foregroundStyle(Color(.sRGB, red: 42 / 255, green: 29 / 255, blue: 20 / 255, opacity: 1))
            .padding(.horizontal, large ? 6 : 5).padding(.vertical, 1)
            .background(Color(.sRGB, red: 233 / 255, green: 214 / 255, blue: 191 / 255, opacity: 1),
                        in: RoundedRectangle(cornerRadius: large ? 6 : 5, style: .continuous))
    }
}

private func mixFactsLabel(_ facts: MixFacts.Facts, _ duration: Double?) -> String {
    [T("{0} BPM", facts.bpm), facts.camelot, duration.map { formatTime($0) }].compactMap { $0 }
        .joined(separator: ", ")
}

/// At the right of a row: the tempo over the key and the length.
struct MixFactsBlock: View {
    let facts: MixFacts.Facts
    let duration: Double?

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Text(T("{0} BPM", facts.bpm)).font(.subheadline)
            HStack(spacing: 6) {
                if let key = facts.camelot { MixKeyPill(text: key) }
                if let duration { Text(formatTime(duration)).font(.subheadline).foregroundStyle(.secondary) }
            }
        }
        .monospacedDigit().lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(mixFactsLabel(facts, duration))
    }
}

/// With large text: a third line under the artist instead of the block.
struct MixFactsLine: View {
    let facts: MixFacts.Facts
    let duration: Double?

    var body: some View {
        HStack(spacing: 6) {
            Text(T("{0} BPM", facts.bpm))
            if let key = facts.camelot {
                Text("·")
                MixKeyPill(text: key, large: true)
            }
            if let duration {
                Text("·")
                Text(formatTime(duration))
            }
        }
        .font(.body.monospacedDigit()).foregroundStyle(.secondary)
        .lineLimit(1).minimumScaleFactor(0.8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(mixFactsLabel(facts, duration))
    }
}
