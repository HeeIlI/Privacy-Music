import Foundation

/// FIX-lengths: songs whose length YouTube never told us (heard before the fix, liked from the player, imported) get it
/// from music/get_queue, 50 ids per request, each id at most once a week. Then every store is rewritten from the book.
@MainActor
final class LengthHealer {
    static let shared = LengthHealer()
    var fetch: ([String]) async throws -> [Song] = { try await YTMusic.shared.songs(ids: $0) }
    var now: () -> Date = { Date() }
    private let defaults: UserDefaults
    private let key = "lengths.asked.v1"
    private var running: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func heal(_ ids: [String], limit: Int = 500) {
        guard running == nil, !PhonePolicy.offline else { return }
        let asked = (defaults.dictionary(forKey: key) as? [String: Double]) ?? [:]
        let week = now().timeIntervalSince1970 - 7 * 86_400
        var seen = Set<String>()
        let wanted = Array(ids.filter {
            PlaylistShare.isID($0) && seen.insert($0).inserted && LengthBook.shared.trusted($0) == nil && (asked[$0] ?? 0) < week
        }.prefix(limit))
        guard !wanted.isEmpty else { return }
        running = Task { [weak self] in
            var record = asked
            var start = 0
            while start < wanted.count, !Task.isCancelled {
                guard let self else { return }
                let chunk = Array(wanted[start..<min(start + 50, wanted.count)])
                start += 50
                // A request that failed (no network) does not count: those ids are asked again next time.
                guard let songs = try? await self.fetch(chunk) else { continue }
                for id in chunk { record[id] = self.now().timeIntervalSince1970 }
                self.defaults.set(record, forKey: self.key)
                LengthBook.shared.learn(songs)
            }
            MusicLibrary.shared.applyLengths()
            Downloads.shared.applyLengths()
            self?.running = nil
        }
    }

    /// Tests: wait for the current run.
    func wait() async { await running?.value }
}
