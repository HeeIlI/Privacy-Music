import Darwin
import Foundation

/// Developer diagnostics. Calls compile to nothing without PM_DIAGNOSTICS (removed before a public release).
/// Never titles (unless switched on), ids, addresses, IPs or names of devices.
enum Diag {
    /// The app's memory as iOS counts it, in MB; 0 when it cannot be read.
    static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : 0
    }

    static func log(_ kind: String, _ fields: [String: String] = [:]) {
        #if PM_DIAGNOSTICS
        DiagLog.shared.add(kind, fields)
        #endif
    }

    /// One run of an on-device model: the report's counters then tell whether the models could have warmed the phone.
    static func model(since began: Date) {
        count("mlRuns")
        count("mlMs", Int(Date().timeIntervalSince(began) * 1000))
    }

    /// Between a tap and its sound the journal waits with its writing.
    static func startBegan() {
        #if PM_DIAGNOSTICS
        DiagLog.shared.journal?.hold(10)
        #endif
    }

    static func startEnded() {
        #if PM_DIAGNOSTICS
        DiagLog.shared.journal?.hold(0)
        #endif
    }

    static func count(_ key: String, _ amount: Int = 1) {
        #if PM_DIAGNOSTICS
        DiagLog.shared.count(key, amount)
        #endif
    }

    /// A step on the main thread: the next late frame names it. Names are fixed words.
    @MainActor static func mark(_ name: String, since: Double = 0) {
        #if PM_DIAGNOSTICS
        DiagHitch.shared.note(name, since: since)
        #endif
    }

    /// Work off the main thread: how often it ran and what it cost, for the report.
    static func timed<T>(_ name: String, _ work: () -> T) -> T {
        let started = now()
        defer {
            count(name)
            count(name + ".ms", Int((now() - started) * 1000))
        }
        return work()
    }

    /// The clock for `mark(_:since:)`.
    static func now() -> Double { ProcessInfo.processInfo.systemUptime }

    /// An anonymous stand-in for a song, stable only within one launch.
    static func tag(_ id: String?) -> String {
        #if PM_DIAGNOSTICS
        return id.map(DiagLog.shared.tag) ?? "-"
        #else
        return "-"
        #endif
    }

    /// The song's title, only when the person has switched that on for a report.
    static func title(_ title: String) -> [String: String] {
        #if PM_DIAGNOSTICS
        return DiagLog.titlesOn() ? ["title": title] : [:]
        #else
        return [:]
        #endif
    }
}

#if PM_DIAGNOSTICS
import CryptoKit

final class DiagLog: @unchecked Sendable {
    struct Event {
        let time: Double
        let kind: String
        let fields: [String: String]
        var date = Date()
    }

    /// Each launch begins with its build, so that the journal can tell them apart after an update.
    static let shared: DiagLog = {
        let log = DiagLog(journal: DiagJournal())
        log.add("session", ["build": DiagSummary.build])
        return log
    }()
    /// Written to disk at once: the app may not live for another second.
    private static let urgent: Set<String> = ["fail", "stuckStart", "error", "hang", "freeze", "exit", "crash"]
    let journal: DiagJournal?
    static let capacity = 2000
    static let titlesKey = "phone.diagTitles"
    static let collectKey = "phone.diagCollect"
    static let titlesSinceKey = "phone.diagTitlesSince"

    /// Song names go into a report only for a day after the switch (F11): a forgotten switch must not leak them.
    static func titlesOn(_ defaults: UserDefaults = .standard, now: Date = Date()) -> Bool {
        defaults.bool(forKey: titlesKey) && now.timeIntervalSince1970 - defaults.double(forKey: titlesSinceKey) < 86_400
    }

    private let lock = NSLock()
    private let salt: String
    private let now: @Sendable () -> Double
    private let started: Double
    private var ring: [Event] = []
    private var next = 0
    private var counters: [String: Int] = [:]

    init(salt: String = UUID().uuidString, journal: DiagJournal? = nil,
         now: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.journal = journal
        self.salt = salt
        self.now = now
        started = now()
    }

    private var collecting: Bool { UserDefaults.standard.object(forKey: Self.collectKey) as? Bool ?? true }

    func add(_ kind: String, _ fields: [String: String] = [:]) {
        guard collecting else { return }
        let event = Event(time: now(), kind: kind, fields: fields)
        lock.lock(); defer { lock.unlock() }
        if ring.count < Self.capacity { ring.append(event) } else { ring[next] = event }
        next = (next + 1) % Self.capacity
        // Song titles never reach the disk.
        journal?.append(Self.body(kind, fields.filter { $0.key != "title" }), at: Date(), urgent: Self.urgent.contains(kind))
    }

    func count(_ key: String, _ amount: Int = 1) {
        guard collecting else { return }
        lock.lock(); defer { lock.unlock() }
        counters[key, default: 0] += amount
    }

    /// The report's "+ms" of a moment that lies `seconds` back.
    func offset(ago seconds: Double) -> Int { Int((now() - started - seconds) * 1000) }

    func tag(_ id: String) -> String {
        SHA256.hash(data: Data((salt + id).utf8)).prefix(3).map { String(format: "%02x", $0) }.joined()
    }

    /// Oldest first.
    var events: [Event] {
        lock.lock(); defer { lock.unlock() }
        return ring.count < Self.capacity ? ring : Array(ring[next...] + ring[..<next])
    }

    var totals: [String: Int] {
        lock.lock(); defer { lock.unlock() }
        return counters
    }

    func clear() {
        lock.lock(); defer { lock.unlock() }
        ring = []
        next = 0
        counters = [:]
        journal?.clear()
    }

    /// An address or an IP that slipped into a value by mistake does not leave the phone.
    static func sanitize(_ value: String) -> String {
        if value.contains("://") || value.contains("watch?v=") || value.contains("videoId=")
            || value.contains("googlevideo")
            || value.range(of: #"\b\d{1,3}(\.\d{1,3}){3}\b"#, options: .regularExpression) != nil
            // IPv6: four groups or more, or the short form with "::" (D3).
            || value.range(of: #"([0-9a-fA-F]{1,4}:){4,}|[0-9a-fA-F]{0,4}::[0-9a-fA-F]{1,4}"#,
                           options: .regularExpression) != nil
            // A channel id (C2.5).
            || value.range(of: #"UC[A-Za-z0-9_-]{22}"#, options: .regularExpression) != nil { return "removed" }
        return value.replacingOccurrences(of: "\n", with: " ")
    }

    /// A value that is nothing but a video id goes too (C2.5): eleven characters of an id's alphabet with both cases
    /// and a digit, «-» or «_», which words of the log never are. A title is there by the person's own switch.
    private static func clean(_ key: String, _ value: String) -> String {
        let id = #"^(?=.*[A-Z])(?=.*[a-z])(?=.*[0-9_-])[A-Za-z0-9_-]{11}$"#
        return key != "title" && value.range(of: id, options: .regularExpression) != nil ? "removed" : sanitize(value)
    }

    func line(_ event: Event) -> String {
        "+\(Int((event.time - started) * 1000))ms " + Self.body(event.kind, event.fields)
    }

    private static func body(_ kind: String, _ fields: [String: String]) -> String {
        ([kind] + fields.sorted { $0.key < $1.key }.map { "\($0.key)=\(clean($0.key, $0.value))" }).joined(separator: " ")
    }

    /// Without the switch, names logged while it was on are left out too; with it, the header says so.
    func report(header: [String], titles: Bool = DiagLog.titlesOn()) -> String {
        let counts = totals.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        let listed = events.map { event -> Event in
            titles ? event : Event(time: event.time, kind: event.kind, fields: event.fields.filter { $0.key != "title" })
        }
        let earlier = journal?.earlier() ?? []
        return (header + (titles ? ["titles=on"] : []) + ["", "[counters]"] + counts
                + (earlier.isEmpty ? [] : ["", "[earlier launches]"] + earlier)
                + ["", "[events]"] + listed.map(line))
            .joined(separator: "\n")
    }
}
#endif
