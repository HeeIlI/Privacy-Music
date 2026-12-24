#if PM_DIAGNOSTICS
import Foundation

/// One event, from this launch or parsed back from the journal.
struct DiagRecord: Equatable {
    let kind: String
    let fields: [String: String]

    init(kind: String, fields: [String: String]) {
        self.kind = kind
        self.fields = fields
    }

    /// "MM-dd HH:mm:ss kind key=value …"
    init?(line: String) {
        let parts = line.split(separator: " ").map(String.init)
        guard parts.count > 2 else { return nil }
        var fields: [String: String] = [:]
        for part in parts.dropFirst(3) {
            guard let equals = part.firstIndex(of: "=") else { continue }
            fields[String(part[..<equals])] = String(part[part.index(after: equals)...])
        }
        self.init(kind: parts[2], fields: fields)
    }
}

/// The few numbers that say what is wrong, shown above the report and on the diagnostics screen.
struct DiagSummary {
    static let slowStart = 5000.0

    private(set) var exits = 0
    private(set) var failures = 0
    private(set) var stuck = 0
    private(set) var starts: [Double] = []
    private(set) var stalls: [Double] = []
    private(set) var hitches: [Double] = []
    private(set) var hangs: [Double] = []
    private(set) var thermal = 0
    private(set) var networkMoves = 0

    var slow: Int { starts.filter { $0 > Self.slowStart }.count }
    var median: Double? { StartupSample.percentile(starts, 0.5) }

    init(_ records: [DiagRecord]) {
        var freezes = 0
        for record in records {
            let ms = record.fields["ms"].flatMap(Double.init)
            switch record.kind {
            case "exit": exits += 1
            case "fail": failures += 1
            case "stuckStart": stuck += 1
            case "started": if let ms { starts.append(ms) }
            case "stall": if let ms { stalls.append(ms) }
            case "hitch": if let worst = record.fields["worst_ms"].flatMap(Double.init) { hitches.append(worst) }
            case "hang": if let ms { hangs.append(ms) }
            case "freeze": freezes += 1
            case "system":
                if let level = record.fields["thermal"].flatMap(Int.init) { thermal = max(thermal, level) }
                if record.fields["network"] != nil { networkMoves += 1 }
            default: break
            }
        }
        // A freeze the app never came back from has no "hang" line.
        if freezes > 0 && hangs.isEmpty { hangs.append(2000) }
    }

    /// The worst thing first.
    var verdict: String {
        if exits > 0 { return T("Найперше: застосунок несподівано закривався.") }
        if failures > 0 || stuck > 0 { return T("Найперше: пісні не запускалися.") }
        // Short stalls are counted below, but only a second or more is the first thing to fix.
        if hangs.contains(where: { $0 >= 1000 }) { return T("Найперше: застосунок зависав.") }
        if stalls.count >= 3 { return T("Найперше: музика зупинялася на буферизацію.") }
        if let median, median > Self.slowStart { return T("Найперше: пісні стартують повільно.") }
        if hitches.count >= 3 { return T("Найперше: анімації смикаються.") }
        if thermal >= 2 { return T("Найперше: телефон сильно грівся.") }
        return T("Усе гаразд: серйозних збоїв не видно.")
    }

    private func seconds(_ ms: Double) -> String { String(format: "%.1f", ms / 1000) }

    var heat: String {
        switch thermal {
        case 0: return T("Нормальний")
        case 1: return T("Теплий")
        case 2: return T("Гарячий")
        default: return T("Дуже гарячий")
        }
    }

    struct Row: Identifiable {
        let title: String
        let value: String
        var id: String { title }
    }

    var rows: [Row] {
        let stall = stalls.max().map { T("{0}, найдовша {1} с", stalls.count, seconds($0)) } ?? "0"
        let hitch = hitches.max().map { T("{0}, найдовший {1} мс", hitches.count, Int($0)) } ?? "0"
        let hang = hangs.max().map { T("{0}, найдовше {1} с", hangs.count, seconds($0)) } ?? "0"
        return [
            Row(title: T("Несподівані закриття"), value: "\(exits)"),
            Row(title: T("Не вдалося запустити пісню"), value: "\(failures)"),
            Row(title: T("Стояли на 0:00"), value: "\(stuck)"),
            Row(title: T("Зазвичай пісня стартує за"), value: median.map { T("{0} с", seconds($0)) } ?? T("немає даних")),
            Row(title: T("Повільні старти (понад 5 с)"), value: "\(slow)"),
            Row(title: T("Паузи на буферизацію"), value: stall),
            Row(title: T("Ривки анімацій"), value: hitch),
            Row(title: T("Зависання застосунку"), value: hang),
            Row(title: T("Нагрів телефона"), value: heat),
            Row(title: T("Зміни мережі"), value: "\(networkMoves)"),
        ]
    }

    var text: [String] {
        ["[summary]", verdict] + rows.map { "\($0.title): \($0.value)" }
    }
}

extension DiagSummary {
    /// The counts of this build apart from those of builds before it: a new build must not show old troubles.
    /// Each launch says its build; an "exit" tells about the launch before the one that wrote it.
    static func split(earlier: [DiagRecord], now: [DiagRecord], build: String) -> (mine: [DiagRecord], older: [DiagRecord]) {
        var mine: [DiagRecord] = [], older: [DiagRecord] = []
        var running: String?, before: String?
        for record in earlier {
            if record.kind == "launch" { (before, running) = (running, record.fields["build"]) }
            if (record.kind == "exit" ? before : running) == build { mine.append(record) } else { older.append(record) }
        }
        for record in now {
            if record.kind == "exit" && running != build { older.append(record) } else { mine.append(record) }
        }
        return (mine, older)
    }

    static var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?" }

    /// The summary of this build, and one line about the ones before.
    static func report(of log: DiagLog, build: String = DiagSummary.build) -> (summary: DiagSummary, older: String) {
        let parts = split(earlier: log.earlierRecords, now: log.currentRecords, build: build)
        let old = DiagSummary(parts.older)
        return (DiagSummary(parts.mine),
                "older builds: exits=\(old.exits) hitches=\(old.hitches.count) hangs=\(old.hangs.count) fails=\(old.failures)")
    }
}

extension DiagLog {
    var earlierRecords: [DiagRecord] { (journal?.earlier() ?? []).compactMap(DiagRecord.init(line:)) }
    var currentRecords: [DiagRecord] { events.map { DiagRecord(kind: $0.kind, fields: $0.fields) } }

    /// Earlier launches from the journal, then this one.
    var records: [DiagRecord] { earlierRecords + currentRecords }
}
#endif
