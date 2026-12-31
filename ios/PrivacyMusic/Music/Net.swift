import Foundation
import ImageIO

/// Policy for our URLSession only. AVFoundation and the local Link transport are separate.
enum Net {
    struct Blocked: LocalizedError {
        let host: String
        var errorDescription: String? { T("Мережевий запит заблоковано: {0}", host) }
    }
    struct HTTPError: LocalizedError {
        let code: Int
        /// The connection a media request was refused on (for the report).
        var family: String? = nil
        var proto: String? = nil
        var errorDescription: String? { T("Помилка сервера: {0}", code) }
    }

    /// What a media request's connection was: the address family ("4" or "6") and the protocol. No address.
    struct MediaLink: Sendable { let family: String?; let proto: String?; let reused: Bool }

    private final class LinkProbe: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var seen: MediaLink?
        var link: MediaLink? { lock.lock(); defer { lock.unlock() }; return seen }
        func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
            guard let last = metrics.transactionMetrics.last else { return }
            let made = MediaLink(family: last.remoteAddress.map { $0.contains(":") ? "6" : "4" },
                                 proto: last.networkProtocolName, reused: last.isReusedConnection)
            lock.lock(); seen = made; lock.unlock()
        }
    }

    private final class LinkBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value: MediaLink?
        var link: MediaLink? {
            get { lock.lock(); defer { lock.unlock() }; return value }
            set { lock.lock(); value = newValue; lock.unlock() }
        }
    }
    private static let lastGood = LinkBox()
    /// The connection of the last media request that was served.
    static var lastMedia: MediaLink? { lastGood.link }

    enum Purpose { case catalogue, player, artwork, media, lyrics, wordLyrics, wordModel }

    static func allowed(_ url: URL, for purpose: Purpose) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443, let host = url.host?.lowercased(),
              !url.absoluteString.contains("\\"), !url.pathComponents.contains("..") else { return false }
        let path = url.path.lowercased()
        if ["/api/stats", "/ptracking", "/pagead", "/generate_204", "/youtubei/v1/log_event", "/youtubei/v1/att"].contains(where: { path.hasPrefix($0) }) { return false }
        switch purpose {
        case .lyrics: return host == "lrclib.net"
        case .wordLyrics:
            return (host == "api.betterlyrics.org" && path == "/getlyrics")
                || (host == "music.163.com" && (path == "/api/cloudsearch/pc" || path == "/api/song/lyric/v1"))
        // What arrives is checked against the SHA-256 in the app (WordModel).
        case .wordModel: return host == "huggingface.co" || host.hasSuffix(".hf.co")
        case .catalogue: return host == "music.youtube.com"
        case .player: return host == "www.youtube.com"
        case .media: return host.range(of: #"^[a-z0-9-]+(\.[a-z0-9-]+)*\.googlevideo\.com$"#, options: .regularExpression) != nil
        case .artwork:
            return host == "i.ytimg.com" || host.range(of: #"^(i[0-9]|lh[0-9]|yt[0-9])\.(ytimg|googleusercontent|ggpht)\.com$"#, options: .regularExpression) != nil
        }
    }

    static func redirect(from original: URLRequest, to proposed: URLRequest) -> URLRequest? {
        guard let from = original.url, let to = proposed.url,
              original.httpMethod == "GET", proposed.httpMethod == "GET",
              original.httpBody == nil, original.httpBodyStream == nil,
              [Purpose.catalogue, .player, .media, .artwork, .wordModel].contains(where: { allowed(from, for: $0) && allowed(to, for: $0) })
        else { return nil }
        var clean = URLRequest(url: to)
        clean.setValue(original.value(forHTTPHeaderField: "Range"), forHTTPHeaderField: "Range")
        return clean
    }

    private final class RedirectPolicy: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            guard !PhonePolicy.offline else { completionHandler(nil); return }
            completionHandler(task.originalRequest.flatMap { Net.redirect(from: $0, to: request) })
        }
    }

    // A server cooldown applies to new operations for that origin only. Never sleep and retry.
    actor Cooldowns {
        private var deadlines: [String: Date] = [:]

        func check(_ host: String, now: Date = Date()) throws {
            guard let deadline = deadlines[host] else { return }
            if deadline > now { throw HTTPError(code: 429) }
            deadlines[host] = nil
        }

        func record(_ host: String, header: String?, now: Date = Date()) {
            let value = header?.trimmingCharacters(in: .whitespaces) ?? ""
            let until: Date
            if let seconds = Int(value), seconds >= 0 {
                until = now.addingTimeInterval(Double(seconds))
            } else {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.timeZone = TimeZone(secondsFromGMT: 0)
                formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
                until = formatter.date(from: value) ?? now.addingTimeInterval(30)
            }
            deadlines = deadlines.filter { $0.value > now }
            deadlines[host] = max(until, deadlines[host] ?? now)
        }
    }

    private static let cooldowns = Cooldowns()

    /// A safety net for the report: says when the last minute held too many requests or too many bytes.
    final class Burst: @unchecked Sendable {
        private let lock = NSLock()
        private var window: [(time: Double, purpose: Purpose, bytes: Int)] = []
        private var reported: Double?

        /// The fields of a «netBurst» line, at most once a minute; nil while there is nothing to say.
        func note(_ purpose: Purpose, bytes: Int, at time: Double) -> [String: String]? {
            lock.lock(); defer { lock.unlock() }
            window.append((time, purpose, bytes))
            window.removeAll { time - $0.time >= 60 }
            let total = window.reduce(0) { $0 + $1.bytes }
            guard window.count > 60 || total > 30_000_000 else { return nil }
            if let last = reported, time - last < 60 { return nil }
            reported = time
            let top = Dictionary(grouping: window, by: { "\($0.purpose)" }).map { ($0.key, $0.value.count) }
                .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.prefix(3)
            return ["requests": "\(window.count)", "mb": "\(total / 1_000_000)",
                    "top": top.map { "\($0.0):\($0.1)" }.joined(separator: ",")]
        }
    }

    private static let burst = Burst()

    private static func note(_ purpose: Purpose, bytes: Int) {
        Diag.count("net.\(purpose)")
        if let fields = burst.note(purpose, bytes: bytes, at: ProcessInfo.processInfo.systemUptime) {
            Diag.log("netBurst", fields)
        }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 25
        return URLSession(configuration: config, delegate: RedirectPolicy(), delegateQueue: nil)
    }()

    static func cancelPending() {
        session.getAllTasks { tasks in tasks.forEach { $0.cancel() } }
    }

    static func response(_ request: URLRequest, for purpose: Purpose) async throws -> (Data, HTTPURLResponse) {
        guard !PhonePolicy.offline else { throw URLError(.notConnectedToInternet) }
        guard let url = request.url, allowed(url, for: purpose),
              request.httpMethod == "GET" || (request.httpMethod == "POST" && (purpose == .catalogue || purpose == .player))
        else { throw Blocked(host: "?") }
        // The song's next part first: see MediaFirst.
        if purpose == .artwork || purpose == .lyrics {
            let waited = await MediaFirst.wait()
            if waited > 50 { Diag.log("net", ["step": "held", "purpose": "\(purpose)", "ms": "\(waited)"]) }
        }
        try await cooldowns.check(url.host?.lowercased() ?? "")
        try Task.checkCancellation()
        let data: Data, response: URLResponse, link: MediaLink?
        do { (data, response, link) = try await answer(request, for: purpose) }
        catch {
            note(purpose, bytes: 0)
            throw error
        }
        note(purpose, bytes: data.count)
        try Task.checkCancellation()
        guard !PhonePolicy.offline else { throw CancellationError() }
        guard let http = response as? HTTPURLResponse, let final = http.url, allowed(final, for: purpose)
        else { throw Blocked(host: "?") }
        if http.statusCode == 429 {
            await cooldowns.record(final.host?.lowercased() ?? "", header: http.value(forHTTPHeaderField: "Retry-After"))
        }
        guard http.statusCode == 200 || ((purpose == .media || purpose == .wordModel) && http.statusCode == 206) else {
            throw HTTPError(code: http.statusCode, family: link?.family, proto: link?.proto)
        }
        if let link { lastGood.link = link }
        guard data.count <= (purpose == .media ? 2_000_000 : 16_777_216) else { throw URLError(.dataLengthExceedsMaximum) }
        return (data, http)
    }

    /// A weak mobile link drops single requests: the catalogue (search, pages) asks once more, quietly.
    static func worthRepeating(_ error: Error) -> Bool {
        guard let code = (error as? URLError)?.code else { return false }
        return [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost, .cannotFindHost,
                .dnsLookupFailed, .secureConnectionFailed].contains(code)
    }

    private static func answer(_ request: URLRequest, for purpose: Purpose) async throws -> (Data, URLResponse, MediaLink?) {
        if purpose == .media {
            let probe = LinkProbe()
            let (data, response) = try await session.data(for: request, delegate: probe)
            return (data, response, probe.link)
        }
        do {
            let (data, response) = try await session.data(for: request)
            return (data, response, nil)
        } catch {
            guard purpose == .catalogue, worthRepeating(error) else { throw error }
            try await Task.sleep(nanoseconds: 800_000_000)
            guard !PhonePolicy.offline else { throw error }
            let (data, response) = try await session.data(for: request)
            return (data, response, nil)
        }
    }

    static func data(_ request: URLRequest, for purpose: Purpose = .catalogue) async throws -> Data {
        try await response(request, for: purpose).0
    }

    static func json(_ request: URLRequest, for purpose: Purpose = .catalogue) async throws -> JSONObj {
        let data = try await data(request, for: purpose)
        guard let object = try JSONSerialization.jsonObject(with: data) as? JSONObj else { throw HTTPError(code: -1) }
        return object
    }
}

/// At most `limit` at once, first come first served; a cancelled waiter leaves the queue.
actor ArtworkLane {
    private let limit: Int
    private(set) var busy = 0
    private var waiting: [(id: UUID, go: CheckedContinuation<Bool, Never>)] = []
    var queued: Int { waiting.count }

    init(limit: Int) { self.limit = limit }

    /// False: cancelled before its turn. After true, `exit()` must follow.
    func enter() async -> Bool {
        if Task.isCancelled { return false }
        if busy < limit { busy += 1; return true }
        let id = UUID()
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { (go: CheckedContinuation<Bool, Never>) in
                if Task.isCancelled { go.resume(returning: false) } else { waiting.append((id, go)) }
            }
        }, onCancel: { Task { await self.leave(id) } })
    }

    func exit() {
        if waiting.isEmpty { busy -= 1 } else { waiting.removeFirst().go.resume(returning: true) }
    }

    private func leave(_ id: UUID) {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: index).go.resume(returning: false)
    }
}

/// Song covers from YouTube: kept in the cache folder so lists scroll smoothly and the lock screen shows them.
actor ImageCache {
    static let shared = ImageCache()
    private struct Request {
        let task: Task<URL?, Never>
        var consumers: Set<UUID>
    }
    private var inflight: [String: Request] = [:]
    /// Pictures are many and small: four requests at once leave the link to the song (28.12: 45 a minute).
    private let lane = ArtworkLane(limit: 4)
    /// Addresses with no picture behind them (mostly `maxresdefault`), not asked again for a day. Memory only.
    private var missing: [String: Date] = [:]
    private var writes = 0
    private var trimming = false

    nonisolated static func file(for url: String) -> URL {
        var hash: UInt64 = 1469598103934665603
        for byte in url.utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        return Storage.imageCache.appendingPathComponent(String(hash, radix: 16) + ".img")
    }

    nonisolated static func cached(_ url: String?) -> URL? {
        guard let url else { return nil }
        let file = file(for: url)
        if FileManager.default.fileExists(atPath: file.path) {
            touch(file)
            return file
        }
        let kept = pinned(file)
        return FileManager.default.fileExists(atPath: kept.path) ? kept : nil
    }

    /// What is shown is what stays: the trim goes by the last time a picture was asked for, once a day at most (F38).
    nonisolated static func touch(_ file: URL, now: Date = Date()) {
        let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        guard let date, now.timeIntervalSince(date) > 86_400 else { return }
        try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
    }

    private nonisolated static func pinned(_ file: URL) -> URL {
        Storage.pinnedCovers.appendingPathComponent(file.lastPathComponent)
    }

    /// Keeps a copy outside Caches, which neither the trim nor the system clears (artist photos, F38).
    func pin(_ url: String) async {
        guard let source = await load(url) else { return }
        let copy = Self.pinned(Self.file(for: url))
        guard !FileManager.default.fileExists(atPath: copy.path) else { return Self.touch(copy) }
        try? FileManager.default.createDirectory(at: Storage.pinnedCovers, withIntermediateDirectories: true)
        try? FileManager.default.copyItem(at: source, to: copy)
        Self.cut(Storage.pinnedCovers, above: 60 * 1024 * 1024, to: 50 * 1024 * 1024, count: 2000)
    }

    func clear() {
        for request in inflight.values { request.task.cancel() }
        inflight.removeAll()
        missing.removeAll()
        CoverMemory.clear()
    }

    private func release(_ url: String, _ token: UUID) {
        guard var request = inflight[url], request.consumers.remove(token) != nil else { return }
        if request.consumers.isEmpty {
            request.task.cancel()
            inflight[url] = nil
        } else { inflight[url] = request }
    }

    func load(_ url: String) async -> URL? {
        guard !Task.isCancelled else { return nil }
        if let hit = Self.cached(url) { return hit }
        if let larger = Self.largerVariant(url), let saved = Self.cached(larger) { return saved }
        // While saving data a smaller copy is fetched and kept under its own name: the address the app holds
        // stays the same, and on Wi‑Fi the full picture is asked for again (N3).
        let small = Self.reduced(url)
        if StreamQuality.saving || PhonePolicy.offline, small != url, let saved = Self.cached(small) { return saved }
        guard !PhonePolicy.offline else { return nil }
        let wanted = StreamQuality.saving ? small : url
        guard !isMissing(wanted) else { return nil }
        let token = UUID()
        let task: Task<URL?, Never>
        if var request = inflight[wanted] {
            request.consumers.insert(token)
            inflight[wanted] = request
            task = request.task
        } else {
            task = Task(priority: .utility) { await self.fetch(wanted) }
            inflight[wanted] = Request(task: task, consumers: [token])
        }
        defer { release(wanted, token) }
        return await withTaskCancellationHandler(operation: {
            let result = await task.value
            return Task.isCancelled ? nil : result
        }, onCancel: { Task { await self.release(wanted, token) } })
    }

    /// The same picture at most 300 px on its longer side, for data saving; other addresses as they are.
    nonisolated static func reduced(_ url: String) -> String {
        guard url.contains("googleusercontent.com") || url.contains("ggpht.com"),
              let range = url.range(of: #"=w\d+-h\d+"#, options: .regularExpression) else { return url }
        let sides = url[range].dropFirst(2).split(separator: "-")
        guard sides.count == 2, let width = Int(sides[0]), let height = Int(sides[1].dropFirst()),
              max(width, height) > 0 else { return url }
        let long = max(width, height), limit = StreamQuality.coverSide(long, saving: true)
        guard limit < long else { return url }
        return url.replacingCharacters(in: range, with: "=w\(width * limit / long)-h\(height * limit / long)")
    }

    nonisolated static func largerVariant(_ url: String) -> String? {
        guard let scaled = YTParser.resize(url, 544), scaled != url,
              let width = url.firstMatch(#"=w(\d+)-h\d+"#).flatMap(Int.init), width < 544 else { return nil }
        return scaled
    }

    func isMissing(_ url: String, now: Date = Date()) -> Bool {
        missing[url].map { now < $0 } ?? false
    }

    func markMissing(_ url: String, now: Date = Date()) {
        if missing.count >= 500 {
            missing = missing.filter { $0.value > now }
            if missing.count >= 500, let oldest = missing.min(by: { $0.value < $1.value })?.key { missing[oldest] = nil }
        }
        missing[url] = now.addingTimeInterval(24 * 3600)
    }

    private func fetch(_ url: String) async -> URL? {
        guard !Task.isCancelled, let remote = URL(string: url), await lane.enter() else { return nil }
        var answer: Data?
        var gone = false
        do { answer = try await Net.data(URLRequest(url: remote), for: .artwork) }
        catch { gone = (error as? Net.HTTPError)?.code == 404 }
        await lane.exit()
        if gone { markMissing(url) }
        guard let data = answer, !Task.isCancelled, !PhonePolicy.offline else { return nil }
        guard !data.isEmpty, data.count <= 12_000_000,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w <= 25_000_000 / h else { markMissing(url); return nil }
        let file = Self.file(for: url)
        do { try data.write(to: file, options: .atomic) } catch { return nil }
        writes += 1
        if !trimming && writes % 16 == 1 {
            trimming = true
            Task(priority: .background) {
                await Self.trim()
                self.trimming = false
            }
        }
        return file
    }

    // Reclaim only the image cache. Never touch imported audio, downloads or profile data.
    private nonisolated static func trim() async {
        cut(Storage.imageCache, above: 128 * 1024 * 1024, to: 100 * 1024 * 1024, count: 2500)
    }

    /// Removes the pictures asked for longest ago once a folder has outgrown its limit.
    private nonisolated static func cut(_ directory: URL, above: Int, to target: Int, count limit: Int) {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: Array(keys)) else { return }
        var files: [(URL, Date, Int)] = []
        var bytes = 0
        for file in urls where file.pathExtension == "img" {
            guard let values = try? file.resourceValues(forKeys: keys), let size = values.fileSize else { continue }
            files.append((file, values.contentModificationDate ?? .distantPast, size))
            bytes += size
        }
        guard bytes > above || files.count > limit else { return }
        var count = files.count
        for (file, _, size) in files.sorted(by: { $0.1 < $1.1 }) {
            if bytes <= target && count <= limit * 4 / 5 { break }
            do { try FileManager.default.removeItem(at: file); bytes -= size; count -= 1 }
            catch { continue }
        }
    }
}
