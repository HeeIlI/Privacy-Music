import AVFoundation

/// Path C of FIX-ios-073-gapless: when the player may hand a record to `AlbumRenderer`, and what a run holds.
enum AlbumMode {
    /// Two failures in a row switch it off until the next build.
    static let offKey = "phone.album.off"
    static let failuresKey = "phone.album.failures"
    static let mostFailures = 2

    private static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "" }

    static func off(_ defaults: UserDefaults = .standard) -> Bool { defaults.string(forKey: offKey) == build }

    static func noteFailure(_ defaults: UserDefaults = .standard) {
        let count = defaults.integer(forKey: failuresKey) + 1
        defaults.set(count, forKey: failuresKey)
        guard count >= mostFailures else { return }
        defaults.set(build, forKey: offKey)
        defaults.set(0, forKey: failuresKey)
        Diag.log("album", ["off": "failures"])
    }

    static func noteSuccess(_ defaults: UserDefaults = .standard) {
        if defaults.integer(forKey: failuresKey) != 0 { defaults.set(0, forKey: failuresKey) }
    }

    /// The speaker, wires and Bluetooth: the outputs whose delay the renderer's clock was chosen for.
    static func routeOK(_ ports: [AVAudioSession.Port]) -> Bool {
        !ports.contains { [.airPlay, .carAudio, .HDMI, .usbAudio].contains($0) }
    }
}

/// One run: the songs on the renderer's timeline, in order, by their ids in the queue.
@MainActor
final class AlbumRun {
    var songs: [String]
    var renderer: AlbumRenderer?
    var loading: Task<Void, Never>?
    var appending = false
    /// The renderer gave up.
    var failed: String?
    /// A following song this run cannot take: not asked for again.
    var refused: String?

    init(song: String) { songs = [song] }

    /// The sounding song's id in the queue.
    var sounding: String? {
        let i = renderer?.index ?? 0
        return i < songs.count ? songs[i] : nil
    }
}
