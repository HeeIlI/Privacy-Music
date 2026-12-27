import CryptoKit
import Foundation
import Network

/// "Devices nearby" for the iPhone: an end-to-end encrypted link to the user's own computer on the local network,
/// the same protocol byte for byte as the Android app (net/LinkProtocol.kt) and the computer (desktop/src/link.rs):
/// P-256 ECDH (ephemeral + paired static keys) → HKDF-SHA256 → AES-256-GCM, a 6-digit code on both screens while
/// pairing — or the QR code on the computer's screen (`LinkQR`) instead of comparing digits. The iPhone connects
/// by the computer's address; no servers, nothing else leaves.
/// It syncs likes, playlists, listening statistics and equalizer presets (each in the chosen direction), lets
/// the music move between the devices, lets the computer control playback here, and can keep an encrypted backup
/// there.
@MainActor
final class Link: ObservableObject {
    static let shared = Link()

    struct Peer: Codable, Hashable { var id: String; var name: String; var spk: String; var host: String }
    private struct Ident: Codable { var id: String; var key: Data; var peers: [Peer] }

    enum Status: Equatable {
        case off, connecting, pairing(code: String), connected, failed(String)
    }

    @Published private(set) var status: Status = .off
    @Published private(set) var peers: [Peer] = []
    @Published private(set) var lastSync: Date?
    /// What the computer plays (shown in the devices sheet).
    @Published private(set) var remoteSong: Song?
    @Published private(set) var remotePlaying = false
    @Published var enabled: Bool { didSet { UserDefaults.standard.set(enabled, forKey: "link_on"); enabled ? connect() : disconnect() } }
    @Published var syncOn: Bool { didSet { UserDefaults.standard.set(syncOn, forKey: "link_sync"); if syncOn { syncNow() } } }

    private var ident: Ident
    private var identityReadable = true
    private var session: Session?
    private var pairDecision: CheckedContinuation<Bool, Never>?
    private var lastSentVersion = -1
    private var attempt: Task<Void, Never>?
    private var reconnect: Task<Void, Never>?
    private var pendingSession: Session?
    private var timers: [Task<Void, Never>] = []
    private var failedAttempts = 0
    private var backupSaved: CheckedContinuation<Bool, Never>?
    private var backupFetched: CheckedContinuation<Data?, Never>?
    private var backupTimeout: Task<Void, Never>?
    private var backupRequest: UUID?

    init() {
        do {
            if let existing = try Storage.read(Ident.self, from: Storage.linkFile) {
                ident = existing
            } else {
                ident = Ident(id: UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16).lowercased(),
                              key: P256.KeyAgreement.PrivateKey().rawRepresentation, peers: [])
            }
        } catch {
            identityReadable = false
            ident = Ident(id: "", key: Data(), peers: [])
        }
        peers = ident.peers
        enabled = UserDefaults.standard.bool(forKey: "link_on")
        syncOn = UserDefaults.standard.object(forKey: "link_sync") as? Bool ?? true
        if enabled && !PhonePolicy.offline { connect() }
        _ = NotificationCenter.default.addObserver(forName: PhoneResources.networkChanged, object: nil,
                                                   queue: .main) { [weak self] _ in
            Task { @MainActor in self?.networkChanged() }
        }
    }

    @discardableResult private func saveIdent() -> Bool {
        guard identityReadable else { return false }
        ident.peers = peers
        do {
            try Storage.write(JSONEncoder().encode(ident), to: Storage.linkFile)
            return true
        } catch {
            status = .failed(T("Не вдалося з'єднатися: {0}", error.localizedDescription))
            return false
        }
    }

    static var deviceName: String { "iPhone" }

    /// 20, 40, 80, 160, then every 300 s: the computer may be asleep or on another network.
    nonisolated static func retryDelay(after failures: Int) -> Double { min(300, 20 * pow(2, Double(min(failures, 4)))) }

    // MARK: - UI actions

    /// Pairs with the computer at this address (shown on the computer in Devices nearby).
    func pair(host: String) {
        guard !PhonePolicy.offline else { return }
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard identityReadable else { status = .failed(T("Не з'єднано")); return }
        guard enabled, !host.isEmpty else { return }
        disconnect()
        status = .connecting
        reconnect?.cancel()
        attempt = Task { await run(host: host, expect: nil) }
    }

    /// Pairs with the computer whose screen shows this code: its key must match, the token replaces the digits.
    func pair(qr: LinkQR) {
        guard !PhonePolicy.offline else { return }
        guard identityReadable else { status = .failed(T("Не з'єднано")); return }
        if !enabled { enabled = true }
        disconnect()
        status = .connecting
        attempt = Task { await run(host: qr.host, expect: nil, qr: qr) }
    }

    /// Hands the computer an encrypted backup file to keep. False when it did not confirm.
    func saveToComputer(_ file: Data) async -> Bool {
        guard let s = session, backupSaved == nil, backupFetched == nil else { return false }
        return await withCheckedContinuation { c in
            backupSaved = c
            expireBackupRequest()
            s.send(["t": "backup_put", "data": file.base64EncodedString()])
        }
    }

    /// The newest backup this iPhone left on the computer, or nil.
    func fetchFromComputer() async -> Data? {
        guard let s = session, backupSaved == nil, backupFetched == nil else { return nil }
        return await withCheckedContinuation { c in
            backupFetched = c
            expireBackupRequest()
            s.send(["t": "backup_get"])
        }
    }

    /// An older computer ignores these messages: do not wait for ever.
    private func expireBackupRequest() {
        backupTimeout?.cancel()
        let token = UUID()
        backupRequest = token
        let owner = session
        backupTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            guard !Task.isCancelled, let self, self.backupRequest == token, self.session === owner else { return }
            self.disconnect()
            self.connect()
        }
    }

    private func endBackupRequest(saved: Bool = false, file: Data? = nil) {
        backupTimeout?.cancel()
        backupTimeout = nil
        backupRequest = nil
        backupSaved?.resume(returning: saved)
        backupSaved = nil
        backupFetched?.resume(returning: file)
        backupFetched = nil
    }

    /// Finds the computer without typing its address: tries TCP 47719 on every address of this Wi‑Fi (/24),
    /// 16 at a time with a 350 ms limit (about 6 s). Needs only the Local Network permission, no Apple entitlement.
    /// The saved addresses are tried first and alone when one of them answers.
    func discover() async -> [String] {
        guard !PhonePolicy.offline else { return [] }
        let saved = await LinkScan.reachable(peers.map(\.host))
        if !saved.isEmpty || Task.isCancelled { return saved }
        guard let own = LinkScan.ownIPv4() else { return [] }
        return await LinkScan.reachable(LinkScan.neighbours(of: own))
    }

    /// Connects to an address found on the network: the paired computer is checked by its key, a new one is paired.
    func open(host: String) {
        guard let peer = peers.first else { pair(host: host); return }
        guard !PhonePolicy.offline, enabled, identityReadable else { return }
        disconnect()
        status = .connecting
        attempt = Task { await run(host: host, expect: peer) }
    }

    func confirmPairing(_ ok: Bool) {
        let waiting = pairDecision
        pairDecision = nil
        waiting?.resume(returning: ok)
    }

    func connect() {
        guard pendingSession == nil, pairDecision == nil else { return }
        guard identityReadable else { status = .failed(T("Не з'єднано")); return }
        guard !PhonePolicy.offline, enabled, let peer = peers.first, session == nil, status != .connecting else { return }
        status = .connecting
        reconnect?.cancel()
        attempt = Task { await run(host: peer.host, expect: peer) }
    }

    /// Back on a network: try the computer at once instead of waiting out the pause.
    func networkChanged() {
        guard enabled, session == nil, !PhonePolicy.offline, !peers.isEmpty else { return }
        failedAttempts = 0
        reconnect?.cancel()
        if status == .connecting { return }
        connect()
    }

    func disconnect() {
        reconnect?.cancel()
        reconnect = nil
        attempt?.cancel()
        attempt = nil
        pendingSession?.close()
        pendingSession = nil
        remoteSong = nil
        remotePlaying = false
        session?.close(); session = nil
        endBackupRequest()
        for t in timers { t.cancel() }
        timers = []
        confirmPairing(false)
        status = enabled ? .failed(T("Не з'єднано")) : .off
    }

    func forget() {
        disconnect()
        peers = []
        saveIdent()
        status = enabled ? .failed(T("Не з'єднано")) : .off
    }

    func syncNow() {
        guard syncOn, let s = session else { return }
        lastSentVersion = MusicLibrary.shared.version
        s.send(syncDump())
    }

    /// Sends what plays here to the computer and pauses here: the music continues there.
    func playOnComputer() {
        let p = PlayerController.shared
        guard let s = session, let cur = p?.current else { return }
        let q = p!.queue.compactMap(MusicLibrary.song(from:))
        guard !q.isEmpty else { return }
        let idx = q.firstIndex { $0.id == cur.videoId } ?? 0
        s.send(["t": "take", "queue": q.map(PlaylistShare.wire), "index": idx, "pos": Int64((p!.position) * 1000), "playing": true])
        p!.pause()
    }

    func listenHere() { session?.send(["t": "cmd", "c": "handoff"]) }

    // MARK: - one session

    private func run(host: String, expect: Peer?, qr: LinkQR? = nil) async {
        guard !PhonePolicy.offline, enabled, identityReadable, !Task.isCancelled else { return }
        let privateKey: P256.KeyAgreement.PrivateKey
        do {
            // The Keychain may take tens of milliseconds: not on the main thread.
            let key = ident.key, account = ident.id
            let data = try await Task.detached(priority: .userInitiated) { try LinkKey.migrate(key, account: account) }.value
            privateKey = try P256.KeyAgreement.PrivateKey(rawRepresentation: data)
        } catch {
            status = .failed(T("Не вдалося з'єднатися: {0}", error.localizedDescription))
            return
        }
        do {
            let s = try await Session.connect(host: host, myID: ident.id, myName: Self.deviceName, key: privateKey,
                                              expect: expect.flatMap { Data(base64Encoded: $0.spk) }, qr: qr)
            guard !Task.isCancelled else { s.close(); return }
            pendingSession = s
            defer {
                if pendingSession === s { pendingSession = nil; s.close() }
            }
            // What an already known computer says first after a scan; handled once the session is ours.
            var early: JSONObj?
            if let code = s.code {
                var theirs: Bool?
                if let qr {
                    // The key matched the screen's fingerprint: prove we saw that screen, inside the channel.
                    try await s.sendNow(["t": "qr", "v": qr.token])
                    let reply = try await s.receive()
                    try Task.checkCancellation()
                    switch reply.s("t") ?? "" {
                    case "pair": theirs = (reply["ok"] as? Bool) ?? false
                    case "qr": break // the code on screen had expired: compare the digits instead
                    // Safe only because the computer's key already matched the QR's fingerprint: never move this
                    // branch above that check.
                    default: theirs = true; early = reply
                    }
                }
                if theirs == nil {
                    status = .pairing(code: code)
                    let mine = await withCheckedContinuation { pairDecision = $0 }
                    try Task.checkCancellation()
                    try await s.sendNow(["t": "pair", "ok": mine])
                    try Task.checkCancellation()
                    guard mine else { status = .failed(T("Під'єднання скасовано")); return }
                    while theirs == nil {
                        let m = try await s.receive()
                        try Task.checkCancellation()
                        if m.s("t") == "pair" { theirs = (m["ok"] as? Bool) ?? false }
                    }
                }
                guard theirs == true else { status = .failed(T("Комп'ютер не підтвердив під'єднання")); return }
                let previous = peers
                peers = [Peer(id: s.peerID, name: T("Комп'ютер"), spk: s.peerSPK.base64EncodedString(), host: host)]
                guard saveIdent() else { peers = previous; return }
            } else if var p = peers.first, p.host != host {
                p.host = host; peers = [p]; saveIdent()
            }
            guard enabled, !PhonePolicy.offline, !Task.isCancelled else { return }
            pendingSession = nil
            session = s
            status = .connected
            failedAttempts = 0
            if let early { handle(early) }
            s.send(["t": "info", "name": Self.deviceName])
            s.send(stateMessage())
            s.send(SyncDirsIOS.message())
            if syncOn { syncNow() }
            timers = [
                Task { [weak self] in while !Task.isCancelled { try? await Task.sleep(nanoseconds: 15_000_000_000); if !Task.isCancelled { self?.session?.send(["t": "ping"]) } } },
                Task { [weak self] in
                    var last = ""
                    while !Task.isCancelled {
                        // Screen off: nothing on the phone shows this state; the computer still gets it within 10 s.
                        try? await Task.sleep(nanoseconds: PhoneResources.shared.inactive ? 10_000_000_000 : 2_000_000_000)
                        guard !Task.isCancelled, let self, let s = self.session else { continue }
                        let msg = self.stateMessage()
                        let key = "\(msg["song"].map { "\($0)" } ?? "")|\(msg["playing"] ?? "")|\(msg["idx"] ?? "")"
                        if key != last { last = key; s.send(msg) }
                        if self.syncOn, MusicLibrary.shared.version != self.lastSentVersion { self.syncNow() }
                    }
                },
            ]
            while !Task.isCancelled {
                let message = try await s.receive()
                guard enabled, !PhonePolicy.offline, !Task.isCancelled, session === s else { return }
                handle(message)
            }
        } catch {
            guard !Task.isCancelled else { return }
            session?.close(); session = nil
            endBackupRequest()
            for t in timers { t.cancel() }
            timers = []
            if enabled || expect == nil {
                status = .failed(T("Не вдалося з'єднатися: {0}", error.localizedDescription))
                // Try again later while the link is on (the computer may be asleep or on another network).
                if expect != nil, enabled {
                    let delay = Self.retryDelay(after: failedAttempts)
                    failedAttempts += 1
                    reconnect = Task { [weak self] in
                        do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                        guard !Task.isCancelled else { return }
                        self?.connect()
                    }
                }
            }
        }
    }

    private func stateMessage() -> JSONObj {
        guard let p = PlayerController.shared else { return ["t": "state", "playing": false] }
        let song = p.current.flatMap(MusicLibrary.song(from:))
        return ["t": "state", "song": song.map { PlaylistShare.wire($0) as Any } ?? NSNull(), "playing": p.isPlaying, "pos": Int64(p.position * 1000),
                "dur": Int64(p.duration * 1000), "vol": 1.0, "len": p.queue.count, "idx": p.index]
    }

    private func syncDump() -> JSONObj {
        let cats = SyncDirsIOS.sends()
        var o = MusicLibrary.shared.syncDump(cats: cats)
        if cats.contains("eq") {
            let st = Equalizer.shared.state
            o["eq"] = ["presets": st.presets.map { p -> [Any] in [p.name, p.gains.map { Double($0) }] },
                       "songs": st.songs.mapValues { g in g.map { Double($0) } }] as JSONObj
        }
        return o
    }

    private func handle(_ m: JSONObj) {
        let p = PlayerController.shared
        switch m.s("t") ?? "" {
        case "info":
            if let name = m.s("name"), var peer = peers.first, peer.name != name { peer.name = String(name.prefix(64)); peers = [peer]; saveIdent() }
        case "state":
            remoteSong = (m["song"] as? JSONObj).flatMap(PlaylistShare.song)
            remotePlaying = (m["playing"] as? Bool) ?? false
        case "cmd":
            switch m.s("c") ?? "" {
            case "toggle": p?.togglePlayPause()
            case "play": p?.resume()
            case "pause": p?.pause()
            case "next": p?.next()
            case "prev": p?.previous()
            case "seek": p?.seek(to: Double((m["v"] as? NSNumber)?.int64Value ?? 0) / 1000)
            case "skip": p?.jump(to: (m["v"] as? Int) ?? 0)
            case "handoff": playOnComputer()
            default: break
            }
        case "take":
            let songs = ((m["queue"] as? [Any]) ?? []).compactMap { ($0 as? JSONObj).flatMap(PlaylistShare.song) }
            guard !songs.isEmpty else { return }
            p?.playSongs(songs, startAt: min((m["index"] as? Int) ?? 0, songs.count - 1))
            if let pos = (m["pos"] as? NSNumber)?.doubleValue, pos > 0 { p?.seek(to: pos / 1000) }
        case "enqueue":
            let songs = ((m["songs"] as? [Any]) ?? []).compactMap { ($0 as? JSONObj).flatMap(PlaylistShare.song) }
            for s in songs { if (m["next"] as? Bool) == true { p?.playNext(s.track) } else { p?.enqueue(s.track) } }
        case "sync":
            guard syncOn else { return }
            _ = MusicLibrary.shared.syncMerge(m, accept: SyncDirsIOS.accepts())
            if SyncDirsIOS.accepts().contains("eq"), (m["cats"] as? [String])?.contains("eq") == true, let eq = m["eq"] as? JSONObj {
                let presets = ((eq["presets"] as? [Any]) ?? []).compactMap { x -> Equalizer.Preset? in
                    guard let a = x as? [Any], a.count == 2, let n = a[0] as? String, let g = a[1] as? [NSNumber] else { return nil }
                    return Equalizer.Preset(name: n, gains: g.map { $0.floatValue })
                }
                var songs: [String: [Float]] = [:]
                for (k, v) in (eq["songs"] as? JSONObj) ?? [:] { if let g = v as? [NSNumber] { songs[k] = g.map { $0.floatValue } } }
                Equalizer.shared.merge(presets: presets, songs: songs)
            }
            lastSentVersion = MusicLibrary.shared.version
            lastSync = Date()
        case "dirs":
            if SyncDirsIOS.adopt(m) { syncNow() }
        case "backup_saved" where backupSaved != nil:
            endBackupRequest(saved: (m["ok"] as? Bool) ?? false)
        case "backup" where backupFetched != nil:
            endBackupRequest(file: m.s("data").flatMap { Data(base64Encoded: $0) })
        default:
            break
        }
    }
}

/// What syncs and which way (same rules and messages as the phone's SyncDirs.kt): "both", "to_pc" (this iPhone →
/// computer), "to_phone" (computer → this iPhone) or "off" per kind; the newer choice wins on both devices.
enum SyncDirsIOS {
    static let cats = ["likes", "playlists", "saved", "eq"]
    static let dirs = ["to_pc", "both", "to_phone", "off"]

    static func get() -> [String: String] {
        let stored = UserDefaults.standard.dictionary(forKey: "link_dirs") as? [String: String] ?? [:]
        return Dictionary(uniqueKeysWithValues: cats.map { c in (c, stored[c].flatMap { dirs.contains($0) ? $0 : nil } ?? "both") })
    }
    static var at: Int64 { (UserDefaults.standard.object(forKey: "link_dirs_at") as? NSNumber)?.int64Value ?? 0 }

    static func set(_ cat: String, _ dir: String) {
        var d = get(); d[cat] = dir
        UserDefaults.standard.set(d, forKey: "link_dirs")
        UserDefaults.standard.set(NSNumber(value: MusicLibrary.now()), forKey: "link_dirs_at")
    }
    static func sends() -> Set<String> { Set(get().filter { $0.value == "both" || $0.value == "to_pc" }.keys) }
    static func accepts() -> Set<String> { Set(get().filter { $0.value == "both" || $0.value == "to_phone" }.keys) }
    static func message() -> JSONObj { ["t": "dirs", "v": get().merging(["stats": "off"]) { _, new in new }, "at": at] }

    static func adopt(_ m: JSONObj) -> Bool {
        let when = (m["at"] as? NSNumber)?.int64Value ?? 0
        guard when > at, let v = m["v"] as? JSONObj else { return false }
        let d = Dictionary(uniqueKeysWithValues: cats.map { c in (c, (v[c] as? String).flatMap { dirs.contains($0) ? $0 : nil } ?? "both") })
        UserDefaults.standard.set(d, forKey: "link_dirs")
        UserDefaults.standard.set(NSNumber(value: when), forKey: "link_dirs_at")
        return true
    }
}

/// One encrypted connection to the computer (client side of the handshake in LinkProtocol.kt).
final class Session: @unchecked Sendable {
    let code: String?
    let peerID: String
    let peerSPK: Data
    private let conn: NWConnection
    private let tx: SymmetricKey
    private let rx: SymmetricKey
    private var ntx: UInt64 = 0
    private var nrx: UInt64 = 0
    private let lock = NSLock()

    private init(conn: NWConnection, tx: SymmetricKey, rx: SymmetricKey, code: String?, peerID: String, peerSPK: Data) {
        self.conn = conn; self.tx = tx; self.rx = rx; self.code = code; self.peerID = peerID; self.peerSPK = peerSPK
    }

    struct Failure: LocalizedError { let message: String; var errorDescription: String? { message } }

    // MARK: primitives (same as LinkProtocol.kt)

    static func hmac(_ key: Data, _ data: Data) -> Data { Data(HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: key))) }
    static func hkdf(_ salt: Data, _ ikm: Data, _ info: String, _ len: Int) -> Data { hkdf(salt, ikm, info: Data(info.utf8), len) }
    static func hkdf(_ salt: Data, _ ikm: Data, info: Data, _ len: Int) -> Data {
        let prk = hmac(salt, ikm)
        var out = Data(), t = Data(), i: UInt8 = 1
        while out.count < len { t = hmac(prk, t + info + Data([i])); out += t; i += 1 }
        return Data(out.prefix(len))
    }
    static func dh(_ priv: P256.KeyAgreement.PrivateKey, _ pub: Data) throws -> Data {
        let key = try P256.KeyAgreement.PublicKey(x963Representation: pub)
        return try priv.sharedSecretFromKeyAgreement(with: key).withUnsafeBytes { Data($0) }
    }
    private static func lp(_ b: Data) -> Data { Data([UInt8(b.count >> 8), UInt8(b.count & 0xff)]) + b }
    private static func nonce(_ n: UInt64) -> AES.GCM.Nonce {
        var b = Data(repeating: 0, count: 4)
        for i in 0..<8 { b.append(UInt8((n >> (56 - 8 * UInt64(i))) & 0xff)) }
        return try! AES.GCM.Nonce(data: b)
    }

    // MARK: connecting

    static func connect(host: String, myID: String, myName: String, key: P256.KeyAgreement.PrivateKey, expect: Data?,
                        qr: LinkQR? = nil) async throws -> Session {
        let conn = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: 47719)!, using: .tcp)
        final class Once: @unchecked Sendable { var done = false }
        let once = Once()
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            conn.stateUpdateHandler = { state in
                guard !once.done else { return }
                switch state {
                case .ready: once.done = true; c.resume()
                case .failed(let e): once.done = true; c.resume(throwing: e)
                case .waiting(let e): once.done = true; conn.cancel(); c.resume(throwing: e)
                default: break
                }
            }
            conn.start(queue: .main)
        }
        do {
            let eph = P256.KeyAgreement.PrivateKey()
            let pairing = expect == nil
            let mySPK = key.publicKey.x963Representation, myEPK = eph.publicKey.x963Representation
            var n = Data(count: 32); for i in 0..<32 { n[i] = UInt8.random(in: 0...255) }
            let hello: JSONObj = ["v": 1, "id": myID, "name": pairing ? myName : "", "kind": "phone", "spk": mySPK.base64EncodedString(),
                                  "epk": myEPK.base64EncodedString(), "n": n.base64EncodedString(), "pair": pairing]
            let mine = try JSONSerialization.data(withJSONObject: hello)
            try await write(conn, try JSONSerialization.data(withJSONObject: ["v": 1, "c": Data(SHA256.hash(data: mine)).base64EncodedString()] as JSONObj))
            guard let them = try JSONSerialization.jsonObject(with: try await read(conn)) as? JSONObj,
                  let tid = them["id"] as? String,
                  let tspk = (them["spk"] as? String).flatMap({ Data(base64Encoded: $0) }),
                  let tepk = (them["epk"] as? String).flatMap({ Data(base64Encoded: $0) }),
                  let tn = (them["n"] as? String).flatMap({ Data(base64Encoded: $0) }), tn.count == 32 else { throw Failure(message: "bad hello") }
            if let expect, expect != tspk { throw Failure(message: T("Це інший комп'ютер. Під'єднайте його знову.")) }
            // Before our hello or anything else: the computer must hold the key whose fingerprint was scanned.
            if let qr, !qr.matches(spk: tspk) { throw Failure(message: T("Це не ваш комп'ютер")) }
            try await write(conn, mine)
            let t = proto + lp(Data(myID.utf8)) + lp(mySPK) + lp(myEPK) + lp(n) + lp(Data(tid.utf8)) + lp(tspk) + lp(tepk) + lp(tn)
            let th = Data(SHA256.hash(data: t))
            let ikm = try dh(eph, tepk) + dh(key, tspk)
            let keys = hkdf(th, ikm, "pm-link-v1 keys", 64)
            var code: String?
            if pairing {
                let s = hkdf(th, ikm, "pm-link-v1 sas", 4)
                let v = (UInt32(s[s.startIndex]) << 24) | (UInt32(s[s.startIndex + 1]) << 16) | (UInt32(s[s.startIndex + 2]) << 8) | UInt32(s[s.startIndex + 3])
                code = String(format: "%06u", v % 1_000_000)
            }
            return Session(conn: conn, tx: SymmetricKey(data: keys.prefix(32)), rx: SymmetricKey(data: keys.suffix(32)), code: code, peerID: tid, peerSPK: tspk)
        } catch {
            conn.cancel()
            throw error
        }
    }
    private static let proto = Data("PMLINK1".utf8)

    // MARK: frames

    private static func read(_ conn: NWConnection, _ n: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { c in
            conn.receive(minimumIncompleteLength: n, maximumLength: n) { data, _, complete, error in
                if let error { c.resume(throwing: error) }
                else if let data, data.count == n { c.resume(returning: data) }
                else { c.resume(throwing: Failure(message: complete ? T("З'єднання закрито") : "short read")) }
            }
        }
    }
    static func read(_ conn: NWConnection) async throws -> Data {
        let head = try await read(conn, 4)
        let len = Int(head[head.startIndex]) << 24 | Int(head[head.startIndex + 1]) << 16 | Int(head[head.startIndex + 2]) << 8 | Int(head[head.startIndex + 3])
        guard len >= 0, len <= 32 << 20 else { throw Failure(message: "frame too big") }
        return len == 0 ? Data() : try await read(conn, len)
    }
    static func write(_ conn: NWConnection, _ data: Data) async throws {
        var frame = Data([UInt8(data.count >> 24 & 0xff), UInt8(data.count >> 16 & 0xff), UInt8(data.count >> 8 & 0xff), UInt8(data.count & 0xff)])
        frame += data
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            conn.send(content: frame, completion: .contentProcessed { e in if let e { c.resume(throwing: e) } else { c.resume() } })
        }
    }

    private func seal(_ msg: JSONObj) -> Data? {
        lock.lock(); defer { lock.unlock() }
        guard let plain = try? JSONSerialization.data(withJSONObject: msg),
              let box = try? AES.GCM.seal(plain, using: tx, nonce: Self.nonce(ntx)) else { return nil }
        ntx += 1
        return box.ciphertext + box.tag
    }

    /// Seals and queues a message (frames go out in nonce order: one serial connection queue).
    func send(_ msg: JSONObj) {
        lock.lock(); defer { lock.unlock() }
        guard let plain = try? JSONSerialization.data(withJSONObject: msg),
              let box = try? AES.GCM.seal(plain, using: tx, nonce: Self.nonce(ntx)) else { return }
        ntx += 1
        let data = box.ciphertext + box.tag
        var frame = Data([UInt8(data.count >> 24 & 0xff), UInt8(data.count >> 16 & 0xff), UInt8(data.count >> 8 & 0xff), UInt8(data.count & 0xff)])
        frame += data
        conn.send(content: frame, completion: .idempotent)
    }

    func sendNow(_ msg: JSONObj) async throws {
        guard let data = seal(msg) else { throw Failure(message: "seal") }
        try await Self.write(conn, data)
    }

    func receive() async throws -> JSONObj {
        let data = try await Self.read(conn)
        guard data.count >= 16 else { throw Failure(message: "short frame") }
        let n = nrx; nrx += 1
        let box = try AES.GCM.SealedBox(nonce: Self.nonce(n), ciphertext: data.prefix(data.count - 16), tag: data.suffix(16))
        let plain = try AES.GCM.open(box, using: rx)
        guard let o = try JSONSerialization.jsonObject(with: plain) as? JSONObj else { throw Failure(message: "bad message") }
        return o
    }

    func close() { conn.cancel() }
}

/// Which addresses of the local network accept a connection on the computer's port. Nothing is sent to them.
enum LinkScan {
    static let port: UInt16 = 47719
    static let parallel = 16
    static let timeout = 0.35

    /// The other addresses of this /24 network.
    static func neighbours(of address: String) -> [String] {
        let parts = address.split(separator: ".")
        guard parts.count == 4, let last = Int(parts[3]) else { return [] }
        let base = parts.prefix(3).joined(separator: ".")
        return (1...254).filter { $0 != last }.map { "\(base).\($0)" }
    }

    /// The iPhone's own IPv4 address on Wi‑Fi.
    static func ownIPv4() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        for item in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let address = item.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  String(cString: item.pointee.ifa_name) == "en0" else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            return String(cString: host)
        }
        return nil
    }

    /// The hosts that answer, in the order given. Never more than `parallel` connections at once.
    static func reachable(_ hosts: [String]) async -> [String] {
        var answered = Set<String>()
        await withTaskGroup(of: (String, Bool).self) { group in
            var waiting = hosts.makeIterator()
            for _ in 0..<parallel {
                if let host = waiting.next() { group.addTask { (host, await probe(host)) } }
            }
            for await (host, ok) in group {
                if ok { answered.insert(host) }
                if !Task.isCancelled, let next = waiting.next() { group.addTask { (next, await probe(next)) } }
            }
        }
        return hosts.filter { answered.contains($0) }
    }

    private static func probe(_ host: String) async -> Bool {
        guard !Task.isCancelled, let endpoint = NWEndpoint.Port(rawValue: Self.port) else { return false }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: endpoint, using: .tcp)
        let queue = DispatchQueue(label: "link.scan")
        final class Once: @unchecked Sendable { var done = false }
        let once = Once()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                // Every caller runs on `queue`, so the flag needs no lock.
                let finish: @Sendable (Bool) -> Void = { ok in
                    guard !once.done else { return }
                    once.done = true
                    connection.cancel()
                    continuation.resume(returning: ok)
                }
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready: finish(true)
                    case .failed, .waiting, .cancelled: finish(false)
                    default: break
                    }
                }
                connection.start(queue: queue)
                queue.asyncAfter(deadline: .now() + timeout) { finish(false) }
            }
        } onCancel: {
            connection.cancel()
        }
    }
}
