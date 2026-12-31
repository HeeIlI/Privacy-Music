import Foundation
import JavaScriptCore

/// Who was asked for one address and how it went (for the report).
private final class Tried: @unchecked Sendable {
    private let lock = NSLock()
    private var notes: [String] = []
    var text: String { lock.lock(); defer { lock.unlock() }; return notes.joined(separator: ",") }
    func add(_ note: String) { lock.lock(); notes.append(note); lock.unlock() }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set() { lock.lock(); value = true; lock.unlock() }
}

/// Finds a playable audio address (AAC in MP4, which AVPlayer plays) for a YouTube Music song.
///
/// The same open method yt-dlp uses (the Android app uses NewPipe, the computer yt-dlp): YouTube's TV player answer,
/// whose addresses carry two small puzzles from YouTube's player script. The puzzles are solved on the phone by
/// yt-dlp's public-domain solver (Resources/ejs) running in Apple's JavaScriptCore. The server may enforce
/// an availability window. Requests that require verification are never treated as playable.
/// Only guest requests: no account, no cookies.
actor StreamResolver {
    static let shared = StreamResolver()

    struct Failure: LocalizedError {
        let message: String
        var kind: ErrorKind = .unknown
        var needsLogin: Bool { [.authenticationRequired, .verificationRequired, .ageRestricted].contains(kind) }
        var errorDescription: String? { message }
    }

    /// Why a song could not be prepared, as far as the answer actually shows. Unknown stays unknown.
    enum ErrorKind: Equatable, Sendable {
        case cancelled
        case offline
        case authenticationRequired
        case verificationRequired
        case ageRestricted
        case rateLimited
        case unavailable
        case invalidResponse
        case transport
        case policyBlocked
        case unknown

        /// Nothing in the app retries automatically today. If a retry is ever added, only these may be retried,
        /// once, for the current user intent, and the budget belongs to the whole load (not Net, not each layer).
        var mayRetry: Bool { self == .offline || self == .transport }
    }

    struct Resolved {
        let identity = UUID()
        let url: URL
        let expires: Date
        let duration: Double?
        var artist: String?
        var stages: ResolverStages?
        var joined = false
        /// Format details for the instant start: last byte of the sidx index, bits per second, file size.
        var indexEnd: Int? = nil
        var bitrate: Int? = nil
        var contentLength: Int? = nil
    }

    /// YouTube player clients, in the order yt-dlp (2026.12) tries them without an account: the TV app, then visionOS.
    /// Update both from yt-dlp's INNERTUBE_CLIENTS ('tv_samsung', 'visionos') when YouTube changes them.
    struct Client: Sendable, Equatable {
        let key: String
        let name: String
        let version: String
        let number: String
        let userAgent: String
        let device: [String: String]
        /// Sends the player script's signature timestamp (the TV app does; visionOS needs no script for the request).
        let usesScript: Bool

        static let tv = Client(key: "tv", name: "TVHTML5", version: "5.20260707", number: "7",
            userAgent: "Mozilla/5.0 (SMART-TV; Linux; Tizen 2.4.0) AppleWebKit/538.1 (KHTML, like Gecko) Version/2.4.0 TV Safari/538.1",
            device: ["deviceMake": "Samsung", "deviceModel": "UKS9800", "osName": "Tizen", "osVersion": "2.4.0"], usesScript: true)
        static let vision = Client(key: "visionos", name: "VISIONOS", version: "1.02", number: "101",
            userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
            device: ["deviceMake": "Apple", "deviceModel": "RealityDevice17,1", "osName": "visionOS", "osVersion": "26.5.23O471"], usesScript: false)
        static let all = [tv, vision]
    }

    private static let userAgent = Client.tv.userAgent

    /// A client that recently asked for a sign-in is skipped for 30 minutes, the others are still tried.
    private var blocked: [String: Date] = [:]
    /// Clients whose last answer came with an availability ("ad") window: a tap asks the others first (24.12: the TV
    /// answer always held 5 s, so every cold tap waited the whole 0.35 s hedge for visionOS).
    private var windowed: [String: Date] = [:]
    private func isWindowed(_ client: Client) -> Bool { (windowed[client.key] ?? .distantPast) > Date() }
    /// The order without a refused address: clients without a recent window first, the rest keep their relative order.
    nonisolated static func urgentOrder(_ clients: [Client], windowed: Set<String>) -> [Client] {
        clients.filter { !windowed.contains($0.key) } + clients.filter { windowed.contains($0.key) }
    }
    /// An age limit belongs to the song. Counted against the client, one such song in the queue set both clients aside
    /// and nothing was prepared ahead for half an hour (diagnostics 1418).
    nonisolated static func blocksClient(_ kind: ErrorKind) -> Bool {
        kind == .verificationRequired || kind == .authenticationRequired
    }
    private func isBlocked(_ client: Client) -> Bool { (blocked[client.key] ?? .distantPast) > Date() }
    private func block(_ client: Client) { blocked[client.key] = Date().addingTimeInterval(30 * 60) }
    /// The order to ask in: clients that recently asked for a sign-in go last.
    private func order(avoiding: String? = nil) -> [Client] {
        Self.order(Client.all, blocked: Set(Client.all.filter { isBlocked($0) }.map(\.name)), avoiding: avoiding)
    }
    /// `avoiding`: the name of the client whose address the media server refused; it goes last.
    nonisolated static func order(_ clients: [Client], blocked: Set<String>, avoiding: String?) -> [Client] {
        let base = clients.filter { !blocked.contains($0.name) } + clients.filter { blocked.contains($0.name) }
        guard let avoiding else { return base }
        return base.filter { $0.name != avoiding } + base.filter { $0.name == avoiding }
    }
    /// Media refused several songs in a row: background lanes (ahead, bulk) wait, a tap still goes.
    func throttleAfterRefusals() { pacer.throttled(Date()) }

    /// Media servers that refused a client's addresses on this network: per song for 30 min, and for every song after
    /// two different songs were refused within 10 min (28.12: on one Wi‑Fi every visionOS address was refused).
    struct MediaNo: Sendable {
        struct Entry: Sendable { let client: String; let at: Date }
        var songs: [String: Entry] = [:]
        var all: Entry?
    }
    static let mediaNoFor: TimeInterval = 30 * 60
    private var mediaNo = MediaNo()

    /// Notes the refusal; true: every song now takes the other client.
    nonisolated static func refusal(_ state: inout MediaNo, videoId: String, client: String, now: Date) -> Bool {
        let second = state.songs.contains { $0.key != videoId && $0.value.client == client
            && now.timeIntervalSince($0.value.at) <= 10 * 60 }
        state.songs[videoId] = MediaNo.Entry(client: client, at: now)
        if second { state.all = MediaNo.Entry(client: client, at: now) }
        guard let all = state.all else { return false }
        return all.client == client && now.timeIntervalSince(all.at) < mediaNoFor
    }

    /// The client not to ask first for this song.
    nonisolated static func avoid(_ state: MediaNo, videoId: String, now: Date) -> String? {
        if let one = state.songs[videoId], now.timeIntervalSince(one.at) < mediaNoFor { return one.client }
        if let all = state.all, now.timeIntervalSince(all.at) < mediaNoFor { return all.client }
        return nil
    }

    private func refusedClient(_ videoId: String) -> String? { Self.avoid(mediaNo, videoId: videoId, now: Date()) }

    /// The media server refused an address of `client`: the song's kept addresses go, and the other client is asked
    /// first from now on. True: that now holds for every song.
    @discardableResult
    func mediaRefused(_ videoId: String, client: String?) -> Bool {
        guard let client else { return false }
        let all = Self.refusal(&mediaNo, videoId: videoId, client: client, now: Date())
        for key in cache.keys.filter({ $0.hasSuffix(":" + videoId) }) { cache[key] = nil; issued[key] = nil }
        Diag.log("media", ["step": "refused", "client": client, "songs": "\(mediaNo.songs.count)", "all": "\(all)"])
        return all
    }

    /// An address already in hand comes from a client that is being refused. No request is made.
    func refuses(_ url: URL, id: String) -> Bool {
        guard let refused = refusedClient(id) else { return false }
        return Self.issuer(of: url) == refused
    }

    func preparationAllowed() -> Bool { Client.all.contains { !isBlocked($0) } && PhonePolicy.canResolveAhead }

    private var pacer = Pacer()
    /// Songs YouTube refused: not asked about again for half an hour.
    private var refused: [String: (failure: Failure, until: Date)] = [:]

    private var initialization = SingleFlight<(url: String, sts: Int, visitor: String?)>()
    private var cache: [String: Resolved] = [:]
    /// Counts network moves; an address issued before the last one is checked before it is used again.
    private var epoch = 0
    private var issued: [String: Int] = [:]
    private var flights = SingleFlight<Resolved>()
    // Quality, language, region and song are already part of key. Urgency is a waiter property.
    struct Lookup: Hashable, Sendable {
        let key: String
        let clients: [String]
        let avoiding: String?
        let epoch: Int
    }

    struct Request {
        let id = UUID()
        var count = 0
        var urgent = false

        mutating func join(urgent: Bool) {
            count += 1
            self.urgent = self.urgent || urgent
        }
    }

    /// A tap never waits for a background lookup of the same song: that one asks one client after another and may be
    /// sitting out an ad window.
    static func joins(_ running: Request?, urgent: Bool) -> Bool { running.map { !urgent || $0.urgent } ?? false }

    private var running: [Lookup: Request] = [:]
    private var pendingCode: (url: String, text: String)?
    /// The TV player script (address, signature timestamp) and the guest visitor token, refreshed every few hours.
    private var player: (url: String, sts: Int, visitor: String?, fetched: Date)?
    private var preprocessed: (url: String, code: String)?
    private var context: JSContext?

    func url(for videoId: String) async throws -> URL {
        try await stream(for: videoId).url
    }

    /// `remember: false` (bulk downloads) leaves the 120 kept addresses to playback: a long download run would
    /// otherwise push out the addresses prepared for the next songs of the queue.
    func stream(for videoId: String, urgent: Bool = false, remember: Bool = true, lane: Lane = .ahead,
                avoiding: String? = nil, quality requested: String? = nil) async throws -> Resolved {
        guard !PhonePolicy.offline else { throw URLError(.notConnectedToInternet) }
        let quality = requested ?? StreamQuality.playback(expensive: PhoneResources.shared.expensiveNetwork)
        let key = YTMusic.language + ":" + YTMusic.region + ":" + quality + ":" + videoId
        try Task.checkCancellation()
        // A client the media server refused here goes last, for taps, preparation and the next song alike.
        let avoid = avoiding ?? refusedClient(videoId)
        while let hit = cache[key], hit.expires > Date().addingTimeInterval(120) {
            if let avoid, Self.issuer(of: hit.url) == avoid { cache[key] = nil; issued[key] = nil; break }
            if issued[key, default: 0] == epoch { return hit }
            let now = epoch
            let valid = await stillGood(hit.url)
            try Task.checkCancellation()
            guard !PhonePolicy.offline else { throw URLError(.notConnectedToInternet) }
            guard epoch == now, cache[key]?.identity == hit.identity,
                  issued[key] != now else { continue }
            if valid {
                issued[key] = now
                Diag.count("addresses.revalidated")
                return hit
            }
            try Task.checkCancellation()
            cache[key] = nil
            Diag.count("addresses.refetched")
        }
        if let no = refused[videoId], no.until > Date() { throw no.failure }
        if urgent {
            pacer.tapped(Date())
        } else {
            guard let wait = pacer.reserve(lane, Date()) else {
                Diag.count("budget.denied")
                throw Failure(message: T("YouTube не віддав цю пісню."), kind: .rateLimited)
            }
            if wait > 0 { try await Task.sleep(nanoseconds: UInt64(wait * 1e9)) }
            try Task.checkCancellation()
            if let hit = cache[key], issued[key] == epoch, Self.issuer(of: hit.url) != avoid || avoid == nil,
               hit.expires > Date().addingTimeInterval(120) { return hit }
        }
        let ordered = order(avoiding: avoid)
        // A client with a recent window goes last for background lookups too: a TV request sitting out its 5 s was
        // still in flight when the same song was tapped, so it was asked twice (24.12, ec466d).
        let clients = avoid != nil ? ordered
            : Self.urgentOrder(ordered, windowed: Set(Client.all.filter { isWindowed($0) }.map(\.key)))
        let lookup = Lookup(key: key, clients: clients.map(\.key), avoiding: avoid, epoch: epoch)
        let joined = Self.joins(running[lookup], urgent: urgent)
        var request = joined ? running[lookup] ?? Request() : Request()
        request.join(urgent: urgent)
        running[lookup] = request
        let generation = request.id
        defer {
            if running[lookup]?.id == generation {
                running[lookup]?.count -= 1
                if running[lookup]?.count == 0 { running.removeValue(forKey: lookup) }
            }
        }
        var resolved: Resolved
        Diag.count(joined ? "resolve.joined" : urgent ? "resolve.tap" : "resolve.background")
        do {
            resolved = try await flights.run(key + generation.uuidString) {
                try await self.resolve(videoId, quality: quality, urgent: urgent, avoiding: avoid, clients: clients)
            }
        } catch {
            note(error, for: videoId)
            throw error
        }
        pacer.succeeded()
        if !joined, let s = resolved.stages {
            Diag.log("resolve", ["tag": Diag.tag(videoId), "client": s.client, "urgent": "\(running[lookup]?.urgent ?? urgent)",
                                 "setup": "\(Int(s.setup * 1000))", "catalog": "\(Int(s.catalog * 1000))",
                                 "wait": "\(Int(s.wait * 1000))", "window": "\(s.window)",
                                 "processing": "\(Int(s.processing * 1000))", "tried": s.tried])
        }
        try Task.checkCancellation()
        guard running[lookup]?.id == generation, !PhonePolicy.offline else { throw CancellationError() }
        guard remember, lookup.epoch == epoch else {
            resolved.joined = joined
            return resolved
        }
        if cache[key] == nil, cache.count >= 120 {
            cache = cache.filter { $0.value.expires > Date().addingTimeInterval(120) }
            if cache.count >= 120, let oldest = cache.min(by: { $0.value.expires < $1.value.expires })?.key {
                cache.removeValue(forKey: oldest)
            }
        }
        cache[key] = resolved
        cache[key]?.stages = nil
        issued[key] = epoch
        resolved.joined = joined
        return resolved
    }

    private func note(_ error: Error, for videoId: String) {
        let kind = Self.kind(of: error)
        if kind == .rateLimited || kind == .verificationRequired { pacer.throttled(Date()) }
        guard let failure = error as? Failure,
              [.authenticationRequired, .ageRestricted, .unavailable].contains(failure.kind) else { return }
        if refused.count >= 500 { refused = refused.filter { $0.value.until > Date() } }
        refused[videoId] = (failure, Date().addingTimeInterval(30 * 60))
    }

    func forget(_ videoId: String) {
        refused[videoId] = nil
        cache = cache.filter { !$0.key.hasSuffix(":" + videoId) }
        running = running.filter { !$0.key.key.hasSuffix(":" + videoId) }
    }

    /// Media requests carry the user agent of the client that issued the address (as yt-dlp does).
    nonisolated static func mediaHeaders(for url: URL) -> [String: String] {
        guard !url.isFileURL, let c = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "c" })?.value,
              let client = Client.all.first(where: { $0.name == c }), client != .tv else { return [:] }
        return ["User-Agent": client.userAgent]
    }

    /// Song addresses belong to the network they were issued on. After a move they are kept, and each is checked
    /// with a two-byte request when it is next needed.
    @discardableResult func networkMoved() -> Int {
        mediaNo = MediaNo() // on another network a refused client may work again
        epoch += 1
        return epoch
    }

    func invalidateStandby(_ id: String, url: URL, network: Int) async -> Bool {
        guard network == epoch else { return false }
        let keys = cache.filter { $0.key.hasSuffix(":" + id) && $0.value.url == url }.mapValues(\.identity)
        let valid = await stillGood(url)
        guard !valid, !Task.isCancelled, network == epoch else { return false }
        for (key, identity) in keys {
            guard cache[key]?.identity == identity, issued[key] != epoch else { return false }
        }
        for key in keys.keys { cache[key] = nil; issued[key] = nil }
        return true
    }

    func stillGood(_ url: URL) async -> Bool {
        var request = URLRequest(url: url, timeoutInterval: 1)
        request.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        for (field, value) in Self.mediaHeaders(for: url) { request.setValue(value, forHTTPHeaderField: field) }
        do {
            _ = try await Net.response(request, for: .media)
            return true
        } catch {
            return false
        }
    }

    nonisolated static func accessReason(_ reason: String?) -> String {
        if let reason, ["Sign in to confirm you’re not a bot", "Sign in to confirm your age",
                        "Увійдіть, щоб підтвердити, що ви не бот"].contains(reason) { return reason }
        return T("YouTube вимагає входу. Спробуйте іншу версію пісні.")
    }

    nonisolated static func validatePlayback(_ answer: JSONObj) throws {
        let status = answer.o("playabilityStatus")?.s("status") ?? ""
        if status != "OK" { throw classify(answer.o("playabilityStatus") ?? [:]) }
    }

    static func classify(_ playability: JSONObj) -> Failure {
        let status = playability.s("status") ?? ""
        let reason = playability.s("reason") ?? ""
        let fallback = T("YouTube не віддав цю пісню.")
        let english = reason.lowercased()
        switch status {
        case "AGE_VERIFICATION_REQUIRED", "AGE_CHECK_REQUIRED":
            return Failure(message: T("YouTube дозволяє слухати цю пісню лише після входу (обмеження за віком)."), kind: .ageRestricted)
        case "LOGIN_REQUIRED":
            if playability["desktopLegacyAgeGateReason"] != nil || ageCheck(reason) {
                return Failure(message: T("YouTube дозволяє слухати цю пісню лише після входу (обмеження за віком)."), kind: .ageRestricted)
            }
            if english.contains("not a bot") || english.contains("не бот") {
                return Failure(message: accessReason(reason), kind: .verificationRequired)
            }
            return Failure(message: accessReason(reason), kind: .authenticationRequired)
        case "UNPLAYABLE", "ERROR", "LIVE_STREAM_OFFLINE":
            return Failure(message: T("YouTube не віддав цю пісню."), kind: .unavailable)
        default:
            return Failure(message: fallback, kind: .unknown)
        }
    }

    /// A media server refused the address (HTTP 403). Not assumed to mean "expired": the caller refreshes once.
    nonisolated static func isForbidden(_ error: Error) -> Bool { (error as? Net.HTTPError)?.code == 403 }

    private nonisolated static func queryValue(_ url: URL, _ name: String) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }

    /// The format an address is for.
    nonisolated static func itag(of url: URL) -> String? { queryValue(url, "itag") }

    /// The client (`c=` in the address) that issued it, e.g. "TVHTML5".
    nonisolated static func issuer(of url: URL) -> String? { queryValue(url, "c") }

    /// What a refused media address says about itself, without the song and without the IP (only its family).
    nonisolated static func mediaReport(_ url: URL, lane: String, refreshed: Bool, now: Date = Date()) -> [String: String] {
        let expire = queryValue(url, "expire").flatMap(Double.init)
        return ["client": issuer(of: url) ?? "?", "itag": queryValue(url, "itag") ?? "?",
                "ipv": queryValue(url, "ip")?.contains(":") == true ? "6" : "4",
                "ttl": expire.map { "\(Int($0 - now.timeIntervalSince1970))" } ?? "?",
                "net": PhoneResources.shared.unmetered ? "wifi" : "cell", "lane": lane, "refreshed": "\(refreshed)"]
    }

    /// The kind of any error a load can end with (resolver, network layer, task cancellation).
    static func kind(of error: Error) -> ErrorKind {
        if error is CancellationError { return .cancelled }
        if let failure = error as? Failure { return failure.kind }
        if error is Net.Blocked { return .policyBlocked }
        if let http = error as? Net.HTTPError {
            if http.code == 429 { return .rateLimited }
            if http.code == -1 { return .invalidResponse }
            // 403 and others: not assumed to mean "address expired" or anything else specific.
            return .unknown
        }
        if let url = error as? URLError {
            switch url.code {
            case .cancelled: return .cancelled
            case .notConnectedToInternet:
                return .offline
            default: return .transport
            }
        }
        return .unknown
    }

    func clear() async {
        blocked.removeAll()
        windowed.removeAll()
        refused.removeAll()
        mediaNo = MediaNo()
        pacer = Pacer()
        let active = flights, setup = initialization
        flights = SingleFlight()
        initialization = SingleFlight()
        running.removeAll()
        pendingCode = nil
        cache.removeAll()
        player = nil
        context = nil
        preprocessed = nil
        await active.cancelAll()
        await setup.cancelAll()
    }

    nonisolated static func ageCheck(_ message: String) -> Bool {
        let normalized = message.lowercased()
        return ["confirm your age", "verify your age", "age-restricted", "age verification",
                "свій вік", "ваш вік", "за віком", "підтвердження віку", "возраст"].contains { normalized.contains($0) }
    }

    // MARK: - steps

    private func request(_ url: String, body: JSONObj? = nil, headers: [String: String] = [:],
                         userAgent: String = StreamResolver.Client.tv.userAgent) -> URLRequest {
        var r = URLRequest(url: URL(string: url)!)
        r.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        if let body {
            r.httpMethod = "POST"
            r.httpBody = try? JSONSerialization.data(withJSONObject: body)
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return r
    }

    private func playerInfo() async throws -> (url: String, sts: Int, visitor: String?) {
        if let p = player, Date().timeIntervalSince(p.fetched) < 4 * 3600 { return (p.url, p.sts, p.visitor) }
        return try await initialization.run("player") { try await self.fetchPlayerInfo() }
    }

    private func fetchPlayerInfo() async throws -> (url: String, sts: Int, visitor: String?) {
        let page = String(decoding: try await Net.data(request("https://www.youtube.com/tv"), for: .player), as: UTF8.self)
        guard let js = page.firstMatch(#""jsUrl":"([^"]+)""#) else { throw Failure(message: T("Не вдалося отримати дані програвача YouTube.")) }
        let visitor = page.firstMatch(#""visitorData":"([^"]+)""#) ?? page.firstMatch(#""VISITOR_DATA":"([^"]+)""#)
        let url = js.hasPrefix("http") ? js : "https://www.youtube.com" + js
        let code = try await playerCode(url)
        try Task.checkCancellation()
        guard let sts = code.firstMatch(#"(?:signatureTimestamp|sts)\s*:\s*(\d{5})"#).flatMap(Int.init) else {
            throw Failure(message: T("Не вдалося отримати дані програвача YouTube."))
        }
        pendingCode = preprocessed?.url == url ? nil : (url, code)
        player = (url, sts, visitor, Date())
        return (url, sts, visitor)
    }

    /// The player script (a few MB): kept in the cache folder, it changes every few weeks.
    private func playerCode(_ url: String) async throws -> String {
        guard let address = URL(string: url), Net.allowed(address, for: .player) else { throw URLError(.badURL) }
        if let pendingCode, pendingCode.url == url { return pendingCode.text }
        let file = ImageCache.file(for: url).deletingPathExtension().lastPathComponent
        let path = Storage.playerJSCache.appendingPathComponent(file + ".js")
        if let saved = try? String(contentsOf: path, encoding: .utf8), !saved.isEmpty { return saved }
        let code = String(decoding: try await Net.data(request(url), for: .player), as: UTF8.self)
        try Task.checkCancellation()
        try? FileManager.default.removeItem(at: Storage.playerJSCache)
        try? FileManager.default.createDirectory(at: Storage.playerJSCache, withIntermediateDirectories: true)
        try? code.write(to: path, atomically: true, encoding: .utf8)
        return code
    }

    private func preprocessedFile(_ playerURL: String) -> URL {
        let name = ImageCache.file(for: playerURL).deletingPathExtension().lastPathComponent
        // Tied to the app build: the solver that produced the saved form ships inside the app.
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return Storage.playerJSCache.appendingPathComponent(name + "-" + build + ".pre.js")
    }

    /// The solved form of the player script survives relaunches (it changes every few weeks with the script).
    private func loadPreprocessed(_ playerURL: String) {
        guard preprocessed?.url != playerURL,
              let text = try? String(contentsOf: preprocessedFile(playerURL), encoding: .utf8), !text.isEmpty else { return }
        preprocessed = (playerURL, text)
    }

    /// Called once the first screen is visible. Prepares the player script, its solved form and JavaScriptCore,
    /// so the first tap does not pay for them. No song address is requested here.
    func warmUp() async {
        guard !PhonePolicy.offline, PhonePolicy.canResolveAhead else { return }
        guard let info = try? await playerInfo() else { return }
        loadPreprocessed(info.url)
        _ = try? makeContext()
        // A new app build or a new player script has no saved solved form yet. Make it now (≈4 s of work once),
        // not on the first tap. Any 16-character value works as the challenge; its answer is ignored.
        guard preprocessed?.url != info.url, let code = try? await playerCode(info.url), !Task.isCancelled else { return }
        _ = try? solve(playerURL: info.url, code: code, n: "PrivacyMusicWarm", sig: nil)
        if preprocessed?.url == info.url { pendingCode = nil }
    }

    private struct Answer: Sendable {
        let client: Client
        let json: JSONObj
        let setup: Double      // seconds before the answer was requested (player script, visitor token)
        let catalog: Double    // seconds the catalog took to answer
        let received: Double   // systemUptime when the answer arrived
        let wait: Double       // seconds the address stays closed (the "ad" window); 0 = playable now
        var tried = ""
    }

    private func ask(_ client: Client, _ videoId: String, quality: String) async throws -> Answer {
        try Task.checkCancellation()
        let started = ProcessInfo.processInfo.systemUptime
        // The TV request needs the script's timestamp; visionOS only borrows the guest visitor token if already known.
        var info: (url: String, sts: Int, visitor: String?)?
        if client.usesScript {
            info = try await playerInfo()
        } else if let player {
            info = (player.url, player.sts, player.visitor)
        }
        let sent = ProcessInfo.processInfo.systemUptime
        Diag.count("player." + client.key)
        var context: JSONObj = ["clientName": client.name, "clientVersion": client.version, "userAgent": client.userAgent,
                                "hl": YTMusic.language, "gl": YTMusic.region]
        for (key, value) in client.device { context[key] = value }
        if let visitor = info?.visitor { context["visitorData"] = visitor }
        var playback: JSONObj = ["html5Preference": "HTML5_PREF_WANTS"]
        if client.usesScript, let sts = info?.sts { playback["signatureTimestamp"] = sts }
        let body: JSONObj = ["context": ["client": context], "videoId": videoId, "contentCheckOk": true, "racyCheckOk": true,
                             "playbackContext": ["contentPlaybackContext": playback]]
        var headers = ["X-YouTube-Client-Name": client.number, "X-YouTube-Client-Version": client.version,
                       "Origin": "https://www.youtube.com"]
        if let visitor = info?.visitor { headers["X-Goog-Visitor-Id"] = visitor }
        let json = try await Net.json(request("https://www.youtube.com/youtubei/v1/player?prettyPrint=false",
                                              body: body, headers: headers, userAgent: client.userAgent), for: .player)
        try Task.checkCancellation()
        let received = ProcessInfo.processInfo.systemUptime
        do { try Self.validatePlayback(json) }
        catch let failure as Failure {
            if Self.blocksClient(failure.kind) { block(client) }
            throw failure
        }
        // It answers: a sign-in it asked for earlier was about another song.
        blocked[client.key] = nil
        guard Self.audioFormat(json, quality: quality) != nil else {
            throw Failure(message: T("Для цієї пісні немає звуку у форматі, який підтримує iPhone."))
        }
        let wait = Self.adWait(json)
        windowed[client.key] = wait > 0 ? Date().addingTimeInterval(30 * 60) : nil
        return Answer(client: client, json: json, setup: sent - started, catalog: received - sent,
                      received: received, wait: wait)
    }

    /// AAC in MP4 (AVPlayer has no Opus/WebM). "auto" is AAC-LC itag 140, "high" the largest AAC-LC, "low" the
    /// smallest of all (HE-AAC itag 139). AVPlayer measures every one of them at twice the song, so the length comes only from approxDurationMs
    /// (FIX-lengths).
    /// The length YouTube states for the chosen format: the only trusted length of a song (FIX-lengths).
    nonisolated static func statedLength(format: JSONObj, answer: JSONObj) -> Double? {
        let millis = format.s("approxDurationMs").flatMap(Double.init) ?? (format["approxDurationMs"] as? NSNumber)?.doubleValue
        let seconds = millis.map { $0 / 1000 } ?? answer.o("videoDetails")?.s("lengthSeconds").flatMap(Double.init)
        return seconds.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }

    /// How much louder than YouTube's reference a song is, in dB, where the answer says (0.7.3, N1).
    nonisolated static func statedLoudness(format: JSONObj, answer: JSONObj) -> Double? {
        let config = answer.o("playerConfig")?.o("audioConfig")
        let value = (format["loudnessDb"] as? NSNumber) ?? (config?["loudnessDb"] as? NSNumber)
        return value.map(\.doubleValue).flatMap { $0.isFinite ? $0 : nil }
    }

    #if DEBUG
    /// Live checks only: each client's raw answer for one song.
    func probeAnswers(_ videoId: String) async -> [(client: String, answer: JSONObj)] {
        var result: [(client: String, answer: JSONObj)] = []
        for client in order(avoiding: nil) {
            guard let answer = try? await ask(client, videoId, quality: "auto") else { continue }
            result.append((client.key, answer.json))
        }
        return result
    }
    #endif

    nonisolated static func audioFormat(_ answer: JSONObj, quality: String) -> JSONObj? {
        let formats = answer.o("streamingData")?.a("adaptiveFormats") ?? []
        let aac = formats.filter { ($0.s("mimeType") ?? "").hasPrefix("audio/mp4") }
        let ranked = aac.sorted { (($0["bitrate"] as? Int) ?? 0) < (($1["bitrate"] as? Int) ?? 0) }
        let lc = ranked.filter { ($0.s("mimeType") ?? "").contains("mp4a.40.2") }
        let pool = lc.isEmpty ? ranked : lc
        switch quality {
        case "low": return ranked.first // HE-AAC (itag 139) is fine: the length comes from approxDurationMs
        case "high": return pool.last
        default: return pool.first { ($0["itag"] as? Int) == 140 } ?? pool.last
        }
    }

    private func attempt(_ client: Client, _ videoId: String, quality: String, _ tried: Tried) async throws -> Answer {
        do {
            let answer = try await ask(client, videoId, quality: quality)
            tried.add(client.key + ":ok")
            return answer
        } catch {
            tried.add(client.key + ":\(Self.kind(of: error))")
            throw error
        }
    }

    private func best(_ videoId: String, quality: String, urgent: Bool, avoiding: String?, clients: [Client]) async throws -> Answer {
        let tried = Tried()
        var answer = try await race(videoId, quality: quality, urgent: urgent, avoiding: avoiding, clients: clients, tried: tried)
        answer.tried = tried.text
        return answer
    }

    /// Background preparation asks one client after another (waiting costs nothing there). A tap asks the first client
    /// and, after `hedge` seconds or at once if it fails, the second one too, and keeps the answer that plays soonest.
    private func race(_ videoId: String, quality: String, urgent: Bool, avoiding: String?, clients: [Client],
                      tried: Tried) async throws -> Answer {
        // After a refused address the other client is asked first and alone: no race with the refused one.
        if !urgent || avoiding != nil {
            var last: Error = Failure(message: T("YouTube не віддав цю пісню."))
            for client in clients {
                do { return try await attempt(client, videoId, quality: quality, tried) }
                catch { if Self.kind(of: error) == .cancelled { throw error }; last = error }
            }
            throw last
        }
        let hedge = Self.hedgeDelay(secondWindowed: isWindowed(clients[1]))
        return try await withThrowingTaskGroup(of: Answer?.self) { group in
            var failures: [Error] = []
            // The second client starts after the hedge, or at once when the first one has already failed.
            let firstFailed = Flag()
            group.addTask {
                do { return try await self.attempt(clients[0], videoId, quality: quality, tried) }
                catch { firstFailed.set(); throw error }
            }
            group.addTask {
                var waited: UInt64 = 0
                while waited < hedge && !firstFailed.isSet {
                    try await Task.sleep(nanoseconds: 50_000_000)
                    waited += 50_000_000
                }
                return try await self.attempt(clients[1], videoId, quality: quality, tried)
            }
            var held: Answer?
            while true {
                let next: Answer??
                do { next = try await group.next() }
                catch {
                    if Self.kind(of: error) == .cancelled { group.cancelAll(); throw error }
                    failures.append(error)
                    if failures.count == clients.count { throw failures[0] }
                    continue
                }
                guard let finished = next else { break }          // group empty
                guard let answer = finished else { continue }
                if answer.wait <= 0 { group.cancelAll(); return answer }
                if let previous = held { group.cancelAll(); return previous.wait <= answer.wait ? previous : answer }
                held = answer
                if failures.count + 1 == clients.count { group.cancelAll(); return answer }
            }
            if let held { return held }
            throw failures.first ?? Failure(message: T("YouTube не віддав цю пісню."))
        }
    }

    /// How long a tap waits for the first client before asking the second one too. A client that lately made us
    /// sit out its window answers with an address some 5 s away: it cannot start the song sooner, so it is asked
    /// only when the first one seems stuck.
    nonisolated static func hedgeDelay(secondWindowed: Bool) -> UInt64 {
        secondWindowed ? 2_000_000_000 : 350_000_000
    }

    private func resolve(_ videoId: String, quality: String, urgent: Bool,
                         avoiding: String?, clients: [Client]) async throws -> Resolved {
        try Task.checkCancellation()
        let answer = try await best(videoId, quality: quality, urgent: urgent, avoiding: avoiding, clients: clients)
        try Task.checkCancellation()
        let received = answer.received
        guard let format = Self.audioFormat(answer.json, quality: quality) else {
            throw Failure(message: T("Для цієї пісні немає звуку у форматі, який підтримує iPhone."))
        }

        var address: String
        var sig: (value: String, param: String)?
        if let plain = format.s("url") {
            address = plain
        } else if let cipher = format.s("signatureCipher") {
            let q = Self.query(cipher)
            guard let u = q["url"], let s = q["s"] else { throw Failure(message: T("YouTube не віддав цю пісню.")) }
            address = u; sig = (s, q["sp"] ?? "signature")
        } else {
            throw Failure(message: T("YouTube не віддав цю пісню."))
        }
        let n = URLComponents(string: address)?.queryItems?.first(where: { $0.name == "n" })?.value
        if n != nil || sig != nil {
            let info = try await playerInfo()
            loadPreprocessed(info.url)
            let code = preprocessed?.url == info.url ? "" : try await playerCode(info.url)
            try Task.checkCancellation()
            let solved: (n: String?, sig: String?)
            do {
                solved = try solve(playerURL: info.url, code: code, n: n, sig: sig?.value)
            } catch where preprocessed?.url == info.url && code.isEmpty {
                // A damaged saved form must not break playback: drop it and solve from the full script once.
                try? FileManager.default.removeItem(at: preprocessedFile(info.url))
                preprocessed = nil
                solved = try solve(playerURL: info.url, code: try await playerCode(info.url), n: n, sig: sig?.value)
            }
            if preprocessed?.url == info.url { pendingCode = nil }
            guard var parts = URLComponents(string: address) else { throw Failure(message: T("YouTube не віддав цю пісню.")) }
            var items = parts.queryItems ?? []
            if n != nil, let value = solved.n { items = items.map { $0.name == "n" ? URLQueryItem(name: "n", value: value) : $0 } }
            if let sig, let value = solved.sig { items.append(URLQueryItem(name: sig.param, value: value)) }
            parts.percentEncodedQuery = items.map { "\($0.name)=\(Self.encode($0.value ?? ""))" }.joined(separator: "&")
            address = parts.string ?? address
        }
        guard let url = URL(string: address), Net.allowed(url, for: .media) else { throw Failure(message: T("YouTube не віддав цю пісню.")) }

        try Task.checkCancellation()
        let solvedAt = ProcessInfo.processInfo.systemUptime
        let deadline = received + answer.wait
        // Respect the provider window without an extra probe or repeated requests.
        let remaining = deadline - ProcessInfo.processInfo.systemUptime
        if remaining > 0 {
            try await Task.sleep(nanoseconds: UInt64((remaining + 0.1) * 1e9))
        }
        try Task.checkCancellation()
        #if DEBUG
        print("Stream stages (s): client", answer.client.key, "setup", answer.setup, "catalog", answer.catalog,
              "address", solvedAt - received, "availability", ProcessInfo.processInfo.systemUptime - solvedAt)
        #endif

        let expire = address.firstMatch(#"[?&]expire=(\d+)"#).flatMap(Double.init).map { Date(timeIntervalSince1970: $0) } ?? Date().addingTimeInterval(5 * 3600)
        // Keep the selected audio representation's timebase alongside its URL, including
        // prefetched items. Some fragmented AAC containers report twice this length on iOS.
        let duration = Self.statedLength(format: format, answer: answer.json)
        let artist = answer.json.o("videoDetails")?.s("author")?.replacingOccurrences(of: " - Topic", with: "")
        let stages = ResolverStages(setup: answer.setup, catalog: answer.catalog, processing: solvedAt - received,
                                    wait: ProcessInfo.processInfo.systemUptime - solvedAt,
                                    client: answer.client.key, window: answer.wait, tried: answer.tried)
        return Resolved(url: url, expires: expire, duration: duration, artist: artist, stages: stages,
                        indexEnd: format.o("indexRange")?.s("end").flatMap(Int.init), bitrate: format["bitrate"] as? Int,
                        contentLength: format.s("contentLength").flatMap(Int.init))
    }

    /// Seconds of the pre-roll ad (its skip point if it can be skipped), as yt-dlp reads them.
    static func adWait(_ answer: JSONObj) -> Double {
        var longest = 0.0
        func walk(_ x: Any?) {
            if let o = x as? JSONObj {
                if let ad = o["instreamVideoAdRenderer"] as? JSONObj {
                    var seconds: Double?
                    if let skip = ad["skipOffsetMilliseconds"] as? Double { seconds = skip / 1000 }
                    else if let skip = ad["skipOffsetMilliseconds"] as? Int { seconds = Double(skip) / 1000 }
                    else if let vars = ad.s("playerVars"), let len = query(vars)["length_seconds"] { seconds = Double(len) }
                    longest = max(longest, seconds ?? 0)
                }
                for value in o.values { walk(value) }
            } else if let list = x as? [Any] {
                for value in list { walk(value) }
            }
        }
        walk(answer["adPlacements"])
        walk(answer["adSlots"])
        return min(longest, 60)
    }

    // MARK: - the puzzles (JavaScriptCore + yt-dlp's solver)

    private func makeContext() throws -> JSContext {
        if let context { return context }
        guard let ctx = JSContext(),
              let libURL = Bundle.main.url(forResource: "lib.min", withExtension: "js", subdirectory: "ejs"),
              let coreURL = Bundle.main.url(forResource: "core.min", withExtension: "js", subdirectory: "ejs"),
              let lib = try? String(contentsOf: libURL, encoding: .utf8),
              let core = try? String(contentsOf: coreURL, encoding: .utf8) else {
            throw Failure(message: T("Не вдалося запустити розшифровку адреси звуку."))
        }
        var thrown: String?
        ctx.exceptionHandler = { _, value in thrown = value?.toString() }
        ctx.evaluateScript(lib)
        ctx.evaluateScript("""
            var console = { log() {}, warn() {}, error() {} };
            function require(name) { const r = (lib?.lib ?? lib)[name]; if (!r) { throw 'Missing library: ' + name; } return r; }
            if (typeof structuredClone !== "function") { var structuredClone = function (x) { return JSON.parse(JSON.stringify(x)); }; }
            """)
        ctx.evaluateScript(core)
        ctx.evaluateScript("function pmSolve(s) { return JSON.stringify(jsc.default(JSON.parse(s))); }")
        if thrown != nil { throw Failure(message: T("Не вдалося запустити розшифровку адреси звуку.")) }
        context = ctx
        return ctx
    }

    private func solve(playerURL: String, code: String, n: String?, sig: String?) throws -> (n: String?, sig: String?) {
        let ctx = try makeContext()
        var requests: [JSONObj] = []
        if let n { requests.append(["type": "n", "challenges": [n]]) }
        if let sig { requests.append(["type": "sig", "challenges": [sig]]) }
        var input: JSONObj = ["requests": requests]
        if let p = preprocessed, p.url == playerURL {
            input["type"] = "preprocessed"; input["preprocessed_player"] = p.code
        } else {
            input["type"] = "player"; input["player"] = code; input["output_preprocessed"] = true
        }
        let text = String(decoding: try JSONSerialization.data(withJSONObject: input), as: UTF8.self)
        guard let out = ctx.objectForKeyedSubscript("pmSolve").call(withArguments: [text])?.toString(),
              let json = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? JSONObj else {
            throw Failure(message: T("Не вдалося розшифрувати адресу звуку."))
        }
        guard json.s("type") == "result" else { throw Failure(message: T("Не вдалося розшифрувати адресу звуку.")) }
        if let pre = json.s("preprocessed_player") {
            preprocessed = (playerURL, pre)
            try? pre.write(to: preprocessedFile(playerURL), atomically: true, encoding: .utf8)
        }
        var result: (n: String?, sig: String?) = (nil, nil)
        for (i, r) in json.a("responses").enumerated() where i < requests.count {
            guard r.s("type") == "result", let data = r["data"] as? [String: String] else { continue }
            if requests[i].s("type") == "n", let n { result.n = data[n] }
            if requests[i].s("type") == "sig", let sig { result.sig = data[sig] }
        }
        if (n != nil && result.n == nil) || (sig != nil && result.sig == nil) { throw Failure(message: T("Не вдалося розшифрувати адресу звуку.")) }
        return result
    }

    // MARK: - helpers

    static func query(_ s: String) -> [String: String] {
        var out: [String: String] = [:]
        for pair in s.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            let key = kv[0].removingPercentEncoding ?? kv[0]
            let value = kv.count > 1 ? (kv[1].replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? kv[1]) : ""
            out[key] = value
        }
        return out
    }

    static func encode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }
}

extension String {
    /// The first capture group of a regular expression, or nil.
    func firstMatch(_ pattern: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: self, range: NSRange(startIndex..., in: self)), m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: self) else { return nil }
        return String(self[r])
    }
}

actor SingleFlight<Value: Sendable> {
    private struct Entry {
        let id: UUID
        let task: Task<Void, Never>
        var waiters: [UUID: CheckedContinuation<Value, Error>]
    }
    private var running: [String: Entry] = [:]
    private(set) var joins = 0
    var count: Int { running.count }

    func run(_ key: String, _ work: @escaping @Sendable () async throws -> Value) async throws -> Value {
        let waiter = UUID()
        let result: Value = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(throwing: CancellationError()); return }
                if running[key] != nil {
                    joins += 1
                    running[key]?.waiters[waiter] = continuation
                    return
                }
                let id = UUID()
                let task = Task {
                    do {
                        try Task.checkCancellation()
                        let value = try await work()
                        finish(key, id, .success(value))
                    } catch { finish(key, id, .failure(error)) }
                }
                running[key] = Entry(id: id, task: task, waiters: [waiter: continuation])
            }
        } onCancel: {
            Task { await self.cancel(key, waiter) }
        }
        try Task.checkCancellation()
        return result
    }

    func cancelAll() {
        let entries = running
        running.removeAll()
        for entry in entries.values {
            entry.task.cancel()
            for waiter in entry.waiters.values { waiter.resume(throwing: CancellationError()) }
        }
    }

    private func cancel(_ key: String, _ waiter: UUID) {
        guard let continuation = running[key]?.waiters.removeValue(forKey: waiter) else { return }
        if running[key]?.waiters.isEmpty == true {
            running.removeValue(forKey: key)?.task.cancel()
        }
        continuation.resume(throwing: CancellationError())
    }

    private func finish(_ key: String, _ id: UUID, _ result: Result<Value, Error>) {
        guard running[key]?.id == id, let entry = running.removeValue(forKey: key) else { return }
        for continuation in entry.waiters.values { continuation.resume(with: result) }
    }
}
