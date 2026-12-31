import Foundation

/// «Схожі» for the last few songs, while the app runs: switching lists, closing the player or coming back to
/// a song does not ask the network again. One first-page request per song; leaving the list does not cancel it.
@MainActor
final class PhoneRelatedStore: ObservableObject {
    static let shared = PhoneRelatedStore()

    struct Page {
        var songs: [Song]
        var continuation: String?
        var consumed: Set<String> = []
        var at: Double
    }

    @Published private(set) var pages: [String: Page] = [:]
    /// Keys being asked for now, so the refresh button can show that its press was taken.
    @Published private(set) var busy: Set<String> = []
    private var order: [String] = []
    private var running: [String: Task<Page?, Never>] = [:]
    static let keep = 4
    static let fresh: Double = 30 * 60
    /// How long the first page waits for the seed's songs after its own came.
    static let seedGrace: Double = 0.5

    static func key(videoID: String, seed: String?) -> String {
        videoID + "|" + (seed == videoID ? "" : (seed ?? ""))
    }

    /// The id a song's radio is asked by: a clip's paired audio when it is known.
    static func radioID(_ videoID: String, known: ((String) -> String?)? = nil) -> String {
        (known.map { $0(videoID) } ?? AudioVersions.shared.known(videoID)) ?? videoID
    }

    /// A page young enough to be shown again without asking. A list already on screen reads `pages` instead,
    /// so it does not empty itself when its page grows old.
    func page(_ key: String) -> Page? {
        guard let page = pages[key], ProcessInfo.processInfo.systemUptime - page.at < Self.fresh else { return nil }
        return page
    }

    /// The first page: from memory, from a request already running, or a new one. nil: it failed.
    func first(videoID: String, seed: String?, hidden: Set<String>, force: Bool = false) async -> Page? {
        let key = Self.key(videoID: videoID, seed: seed)
        if !force, let page = page(key) {
            Diag.log("related", ["from": "memory", "songs": "\(page.songs.count)"])
            return page
        }
        if let task = running[key] { return await task.value }
        let started = ProcessInfo.processInfo.systemUptime
        busy.insert(key)
        // The task stores the page itself, so everyone who waits for it finds it in `pages`.
        let task = Task<Page?, Never> {
            defer {
                running[key] = nil
                busy.remove(key)
            }
            // A clip's radio is a list of clips, and those are left out: the first page came empty and the
            // placeholders stood for ten seconds. The clip's album audio has a list of songs.
            let audio = Self.radioID(videoID)
            let seedID = seed.flatMap { $0 != videoID ? Self.radioID($0) : nil }
            let hidden = hidden.union([audio])
            let seedTask: Task<[Song], Never>? = seedID.map { id in Task { (try? await YTMusic.shared.radio(id)) ?? [] } }
            do {
                let own = try await YTMusic.shared.queue(videoId: audio, playlistId: "RDAMVM" + audio)
                var seeded: [Song] = []
                var late: Task<[Song], Never>?
                if let seedTask {
                    if let value = await Self.value(of: seedTask, within: Self.seedGrace) { seeded = value } else { late = seedTask }
                }
                let songs = TasteMix.weave([seeded, own.songs], excluding: hidden, limit: 100)
                let page = Page(songs: songs, continuation: own.continuation, at: ProcessInfo.processInfo.systemUptime)
                store(key, page)
                Diag.log("related", ["from": "net", "ms": "\(Int((ProcessInfo.processInfo.systemUptime - started) * 1000))",
                                     "songs": "\(songs.count)", "seedLate": late == nil ? "0" : "1"])
                if let late { Task { appendLate(key, await late.value, hidden: hidden) } }
                return page
            } catch {
                seedTask?.cancel()
                Diag.log("related", ["from": "fail", "ms": "\(Int((ProcessInfo.processInfo.systemUptime - started) * 1000))"])
                return nil
            }
        }
        running[key] = task
        return await task.value
    }

    /// The next page after the shown ones (the list's end, and «Оновити»). false: it failed.
    func more(_ key: String, token: String) async -> Bool {
        guard let page = pages[key], page.continuation == token else { return true }
        busy.insert(key)
        defer { busy.remove(key) }
        do {
            let next = try await YTMusic.shared.queueContinuation(token)
            var current = pages[key] ?? page
            current.consumed.insert(token)
            let known = Set(current.songs.map(\.id))
            current.songs += next.songs.filter { !known.contains($0.id) }
            current.continuation = next.songs.isEmpty ? nil : next.continuation.flatMap { current.consumed.contains($0) ? nil : $0 }
            current.at = ProcessInfo.processInfo.systemUptime
            store(key, current)
            return true
        } catch {
            return false
        }
    }

    private func appendLate(_ key: String, _ songs: [Song], hidden: Set<String>) {
        guard var page = pages[key], !songs.isEmpty else { return }
        let known = Set(page.songs.map(\.id))
        let extra = songs.filter { !known.contains($0.id) && !hidden.contains($0.id) }
        page.songs += extra.prefix(max(0, 100 - page.songs.count))
        store(key, page)
    }

    private func store(_ key: String, _ page: Page) {
        pages[key] = page
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > Self.keep { pages[order.removeFirst()] = nil }
    }

    /// The task's value, or nil when it has not come within `seconds`. The task itself goes on. (Not a task
    /// group: a group waits for all its children, so it would return only when the task does.)
    nonisolated static func value<T: Sendable>(of task: Task<T, Never>, within seconds: Double) async -> T? {
        await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            let answer = FirstAnswer<T>(continuation)
            Task { answer.give(await task.value) }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
                answer.give(nil)
            }
        }
    }
}

/// Resumes the continuation with whatever comes first, once.
private final class FirstAnswer<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T?, Never>?

    init(_ continuation: CheckedContinuation<T?, Never>) { self.continuation = continuation }

    func give(_ value: T?) {
        lock.lock()
        let waiting = continuation
        continuation = nil
        lock.unlock()
        waiting?.resume(returning: value)
    }
}
