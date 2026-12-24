#if PM_DIAGNOSTICS
import Foundation

/// One event, from this launch or parsed back from the journal.
struct DiagRecord: Equatable {
    let kind: String
    let fields: [String: String]
    /// "MM-dd HH:mm:ss", the phone's own clock.
    let stamp: String

    init(kind: String, fields: [String: String], stamp: String = "") {
        self.kind = kind
        self.fields = fields
        self.stamp = stamp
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
        self.init(kind: parts[2], fields: fields, stamp: parts[0] + " " + parts[1])
    }
}

/// When something happened, and what the app was doing then.
struct DiagMoment: Equatable {
    let stamp: String
    let doing: String

    /// "12-24 18:03:11" → "24.12 18:03".
    var when: String {
        let parts = stamp.split(separator: " ")
        let day = parts.first?.split(separator: "-") ?? []
        guard parts.count == 2, day.count == 2 else { return "" }
        return "\(day[1]).\(day[0]) \(parts[1].prefix(5))"
    }

    var text: String {
        let what: String
        switch doing {
        case "tab": what = T("під час переходу між вкладками")
        case "open": what = T("під час відкриття плеєра")
        case "close": what = T("під час закриття плеєра")
        case "song": what = T("під час зміни пісні")
        case "network": what = T("пісня завантажувалася з мережі")
        case "file": what = T("пісня грала з пам'яті телефона")
        case "ready": what = T("пісня була підготовлена наперед")
        default: what = ""
        }
        return [when.isEmpty ? "" : T("Востаннє {0}", when), what].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// The few numbers that say what is wrong, shown above the report and on the diagnostics screen.
struct DiagSummary {
    static let slowStart = 5000.0
    /// From here a wait for a song is felt as slow on the screen.
    static let feltStart = 3000.0

    private(set) var exits = 0
    private(set) var failures = 0
    private(set) var stuck = 0
    /// Songs that were buffered ahead, and songs that had to be fetched or opened: never one number.
    private(set) var ready: [Double] = []
    private(set) var cold: [Double] = []
    /// Skipped or stopped before any sound.
    private(set) var unheard = 0
    private(set) var stalls: [Double] = []
    private(set) var hitches: [Double] = []
    private(set) var hangs: [Double] = []
    private(set) var thermal = 0
    private(set) var networkMoves = 0
    /// Requests of the busiest minute that passed the background guard's limit ("netBurst"); zero if none did.
    private(set) var burst = 0
    private(set) var lastExit: DiagMoment?
    private(set) var lastFailure: DiagMoment?
    private(set) var worstStart: DiagMoment?
    private(set) var lastStall: DiagMoment?
    private(set) var lastHitch: DiagMoment?
    private(set) var lastHang: DiagMoment?
    private(set) var hottest: DiagMoment?

    var slow: Int { (ready + cold).filter { $0 > Self.slowStart }.count }
    var median: Double? { StartupSample.percentile(cold, 0.5) }
    var readyMedian: Double? { StartupSample.percentile(ready, 0.5) }

    init(_ records: [DiagRecord]) {
        var freezes = 0
        /// The last thing the person or the queue did, for "what was the app doing".
        var doing = ""
        for record in records {
            let ms = record.fields["ms"].flatMap(Double.init)
            func moment(_ what: String) -> DiagMoment { DiagMoment(stamp: record.stamp, doing: what) }
            switch record.kind {
            case "action":
                if record.fields["tab"] != nil { doing = "tab" }
                if let player = record.fields["player"] { doing = player == "open" ? "open" : "close" }
            case "start", "skip": doing = "song"
            case "launch", "session": doing = ""
            case "exit": exits += 1; lastExit = moment(record.fields["was"] == "playing" ? "song" : "")
            case "fail": failures += 1; lastFailure = moment("")
            case "stuckStart": stuck += 1; lastFailure = moment("")
            case "song":
                let result = record.fields["result"]
                if result == "skipped" || result == "stopped" { unheard += 1 }
                guard result == "ok", record.fields["held"] == nil, let ms else { break }
                let source = record.fields["src"] ?? ""
                if ms >= Self.feltStart, ms >= (cold + ready).max() ?? 0 {
                    worstStart = moment(source == "file" ? "file" : source == "ready" ? "ready" : "network")
                }
                if source == "ready" { ready.append(ms) } else { cold.append(ms) }
            case "netBurst": burst = max(burst, record.fields["requests"].flatMap(Int.init) ?? 0)
            case "stall": if let ms { stalls.append(ms); lastStall = moment("") }
            case "hitch":
                if let worst = record.fields["worst_ms"].flatMap(Double.init) {
                    hitches.append(worst)
                    let place = ["tab": "tab", "playerOpen": "open", "playerClose": "close", "song": "song"]
                    lastHitch = moment(place[record.fields["where"] ?? ""] ?? "")
                }
            case "hang": if let ms { hangs.append(ms); lastHang = moment(doing) }
            case "freeze": freezes += 1; lastHang = moment(doing)
            case "system":
                if let level = record.fields["thermal"].flatMap(Int.init) {
                    if level >= 2 && level >= thermal { hottest = moment(doing) }
                    thermal = max(thermal, level)
                }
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
        if let median, median > Self.feltStart { return T("Найперше: пісні стартують повільно.") }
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

    /// One thing the screen says: good or bad, in a sentence or two, and when it last went wrong.
    struct Row: Identifiable {
        let title: String
        let good: Bool
        let detail: String
        var last = ""
        var id: String { title }
    }

    var rows: [Row] {
        var start: [String] = []
        if failures + stuck > 0 { start.append(T("Не запустилося пісень: {0}.", failures + stuck)) }
        if let median, let worst = cold.max() {
            start.append(T("З нуля зазвичай за {0} с, найдовше {1} с.", seconds(median), seconds(worst)))
        }
        if let readyMedian { start.append(T("Підготовлені наперед: за {0} с.", seconds(readyMedian))) }
        let startGood = failures == 0 && stuck == 0 && slow == 0 && (median ?? 0) <= Self.feltStart

        let stall = stalls.max().map { T("Зупинялася разів: {0}, найдовше {1} с.", stalls.count, seconds($0)) }
        let hitch = hitches.max().map { T("Помітних ривків: {0}, найдовший {1} мс.", hitches.count, Int($0)) }
        var closing: [String] = []
        if exits > 0 { closing.append(T("Несподівано закривався разів: {0}.", exits)) }
        if let worst = hangs.max() { closing.append(T("Зависав разів: {0}, найдовше {1} с.", hangs.count, seconds(worst))) }

        let failed = lastFailure?.text ?? ""
        return [
            Row(title: T("Запуск пісень"), good: startGood,
                detail: start.isEmpty ? T("Ще немає даних") : start.joined(separator: " "),
                last: failed.isEmpty ? worstStart?.text ?? "" : failed),
            Row(title: T("Музика без пауз"), good: stalls.isEmpty, detail: stall ?? T("Не зупинялася."),
                last: lastStall?.text ?? ""),
            Row(title: T("Плавність"), good: hitches.count < 3, detail: hitch ?? T("Помітних ривків не було."),
                last: hitches.isEmpty ? "" : lastHitch?.text ?? ""),
            Row(title: T("Зависання і закриття"), good: exits == 0 && !hangs.contains { $0 >= 1000 },
                detail: closing.isEmpty ? T("Не було.") : closing.joined(separator: " "),
                last: exits > 0 ? lastExit?.text ?? "" : lastHang?.text ?? ""),
            Row(title: T("Нагрів телефона"), good: thermal < 2, detail: heat, last: hottest?.text ?? ""),
        ]
    }

    /// The top of the report file: the same rows, and the counts behind them.
    var text: [String] {
        var lines = ["[summary]", verdict]
        for row in rows {
            let mark = row.good ? "+" : "!"
            lines.append("\(mark) \(row.title): \(row.detail) \(row.last)")
        }
        if burst > 0 { lines.append("! " + T("Мережа: {0} запитів за найгіршу хвилину, це забагато.", burst)) }
        lines.append("starts cold=\(cold.count) ready=\(ready.count) unheard=\(unheard) slow=\(slow) networkMoves=\(networkMoves)")
        return lines
    }
}

extension DiagSummary {
    /// The counts of this build apart from those of builds before it: a new build must not show old troubles.
    /// Each launch says its build; an "exit" tells about the launch before the one that wrote it.
    static func split(earlier: [DiagRecord], now: [DiagRecord], build: String) -> (mine: [DiagRecord], older: [DiagRecord]) {
        var mine: [DiagRecord] = [], older: [DiagRecord] = []
        var running: String?, before: String?
        // "session" opens a launch; journals of builds before it have only "launch".
        var sessions = false
        for record in earlier {
            if record.kind == "session" { sessions = true }
            if record.kind == (sessions ? "session" : "launch") { (before, running) = (running, record.fields["build"]) }
            if (record.kind == "exit" ? before : running) == build { mine.append(record) } else { older.append(record) }
        }
        for record in now {
            if record.kind == "exit" && running != build { older.append(record) } else { mine.append(record) }
        }
        return (mine, older)
    }

    static var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?" }

    /// The summary of this build, and one line about the ones before.
    static func report(of log: DiagLog, build: String = DiagSummary.build) -> (summary: DiagSummary, older: DiagSummary) {
        let parts = split(earlier: log.earlierRecords, now: log.currentRecords, build: build)
        return (DiagSummary(parts.mine), DiagSummary(parts.older))
    }
}

extension DiagLog {
    var earlierRecords: [DiagRecord] { (journal?.earlier() ?? []).compactMap(DiagRecord.init(line:)) }
    var currentRecords: [DiagRecord] {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "MM-dd HH:mm:ss"
        return events.map { DiagRecord(kind: $0.kind, fields: $0.fields, stamp: format.string(from: $0.date)) }
    }

    /// Earlier launches from the journal, then this one.
    var records: [DiagRecord] { earlierRecords + currentRecords }
}
#endif
