import Foundation

/// A saved copy of a YouTube Music song, wherever it is: downloads, then the trip cache, then songs saved ahead.
enum OfflineAudio {
    nonisolated static func file(_ id: String) -> URL? {
        Downloads.localFile(id) ?? TripCache.local(id)
    }
}
