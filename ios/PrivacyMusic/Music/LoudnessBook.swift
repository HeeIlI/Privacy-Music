import Foundation

/// How loud YouTube says each song is (0.7.3, N1): video id → dB above its −14 LUFS reference. Filled from every
/// player answer, so a song saved or cached after playing online is known without the network.
final class LoudnessBook: @unchecked Sendable {
    static let shared = LoudnessBook(file: Storage.root.appendingPathComponent("loudness.json"))

    private let file: URL
    private let limit: Int
    private let lock = NSLock()
    private var entries: [String: Float]
    private var order: [String]
    private var saving: DispatchWorkItem?

    init(file: URL, limit: Int = 20_000) {
        self.file = file
        self.limit = limit
        let loaded = ((try? Storage.read([String: Float].self, from: file)) ?? nil) ?? [:]
        entries = loaded
        order = Array(loaded.keys)
    }

    func db(_ id: String) -> Float? {
        lock.lock(); defer { lock.unlock() }
        return entries[id]
    }

    func note(_ id: String, _ db: Float) {
        guard !id.isEmpty, db.isFinite else { return }
        lock.lock(); defer { lock.unlock() }
        if entries[id] == db { return }
        if entries[id] == nil { order.append(id) }
        entries[id] = db
        while order.count > limit { entries[order.removeFirst()] = nil }
        saving?.cancel()
        let work = DispatchWorkItem { [self] in
            lock.lock()
            let snapshot = entries
            lock.unlock()
            if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: file, options: .atomic) }
        }
        saving = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2, execute: work)
    }
}

/// «Вирівнювання гучності»: loud songs are turned down; quiet ones are never turned up.
enum LoudnessMode: String, CaseIterable {
    case off, quiet, normal, loud

    static let key = "phone.loudness"
    static var current: LoudnessMode {
        UserDefaults.standard.string(forKey: key).flatMap(LoudnessMode.init) ?? .normal
    }

    /// Target loudness in LUFS.
    private var target: Float? {
        switch self {
        case .off: return nil
        case .quiet: return -23
        case .normal: return -14
        case .loud: return -11
        }
    }

    /// The share of the volume for a song `db` above −14 LUFS; 1 when unknown. Never below a quarter.
    func scale(_ db: Float?) -> Float {
        guard let target, let db else { return 1 }
        let gain = min(0, target + 14 - db)
        return max(0.25, pow(10, gain / 20))
    }
}
