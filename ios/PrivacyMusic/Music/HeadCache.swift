import Foundation

/// The first bytes of the songs most likely to be tapped next (top of the visible list), so a tap plays at once.
/// Memory only, at most four songs of ~35 KB, each until its address would expire.
actor HeadCache {
    static let shared = HeadCache()
    struct Item: Sendable { let url: URL; let data: Data; let total: Int; let until: Date }
    private var items: [String: Item] = [:]
    private var asked: [String: Date] = [:]
    static let capacity = 4

    func take(_ id: String, url: URL) -> Item? {
        guard let item = items[id] else { return nil }
        guard item.url == url, item.until > Date() else { items[id] = nil; return nil }
        return item
    }

    func clear() { items.removeAll(); asked.removeAll() }

    /// For a song whose address is already known; never twice in 30 minutes for the same song.
    func prefetch(_ id: String, source: StreamResolver.Resolved) async {
        // Not while another song is still arriving: its parts come first.
        guard !MediaFirst.busy, items[id] == nil, (asked[id] ?? .distantPast) < Date().addingTimeInterval(-30 * 60) else { return }
        asked[id] = Date()
        let wanted = InstantFetch.headBytes(indexEnd: source.indexEnd, bitrate: source.bitrate)
        guard let got = try? await ColdFetch.part(source.url, 0...(wanted - 1), previous: nil),
              got.1 <= InstantFetch.maxBytes else { return }
        if items.count >= Self.capacity, let oldest = items.min(by: { $0.value.until < $1.value.until })?.key { items[oldest] = nil }
        items[id] = Item(url: source.url, data: got.0, total: got.1, until: source.expires.addingTimeInterval(-120))
        Diag.count("bytes.headAhead", got.0.count)
    }
}
