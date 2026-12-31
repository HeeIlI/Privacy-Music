import CryptoKit
import Foundation

/// The model that finds the words (Whisper tiny). It is not in the app: turning word recognition on downloads it
/// once, from pinned addresses, and every file is checked against the SHA-256 the app was built with.
@MainActor
final class WordModel: ObservableObject {
    static let shared = WordModel()

    enum State: Equatable {
        case missing
        /// Megabytes so far.
        case loading(Int)
        case ready
        case failed
    }

    struct File: Decodable, Sendable {
        let path: String
        let sha256: String
        let from: String
    }

    @Published private(set) var state: State
    private var job: Task<Void, Never>?
    /// Turned off and on again while the old download still winds down: it starts anew.
    private var wanted = false

    private init() { state = Self.complete() ? .ready : .missing }

    /// Named after the revision, so another model never mixes with this one. Not backed up.
    nonisolated static let folder = URL.applicationSupportDirectory
        .appendingPathComponent("WordModel-0f63a780", isDirectory: true)
    /// Written last, when every file has been checked.
    private nonisolated static let mark = ".complete"

    nonisolated static func complete(_ folder: URL = WordModel.folder) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(mark).path)
    }

    nonisolated static func files() -> [File] {
        guard let list = Bundle.main.url(forResource: "files", withExtension: "json", subdirectory: "WordModel"),
              let data = try? Data(contentsOf: list) else { return [] }
        return (try? JSONDecoder().decode([File].self, from: data)) ?? []
    }

    /// A line for the switch: nil when the model is here.
    var text: String? {
        switch state {
        case .ready: return nil
        case .missing: return T("Завантажиться один раз, до 80 МБ")
        case .loading(let megabytes): return T("Завантажую модель: {0} МБ", megabytes)
        case .failed: return T("Не вдалося завантажити модель")
        }
    }

    func start() {
        wanted = true
        guard job == nil, state != .ready else { return }
        state = .loading(0)
        job = Task {
            let began = Date()
            var why = "-"
            do {
                try await Self.fetch { bytes in
                    Task { @MainActor in
                        if case .loading = self.state { self.state = .loading(bytes / 1_000_000) }
                    }
                }
            } catch { why = Task.isCancelled ? "stopped" : "\((error as NSError).code)" }
            Diag.log("wordModel", ["done": why == "-" ? "yes" : "no", "why": why,
                                   "ms": "\(Int(Date().timeIntervalSince(began) * 1000))"])
            job = nil
            state = why == "-" ? .ready : why == "stopped" ? .missing : .failed
            if why == "stopped", wanted { start() }
        }
    }

    /// What has arrived stays and is gone on with.
    func stop() {
        wanted = false
        job?.cancel()
    }

    func remove() async {
        stop()
        await job?.value
        await WordAlignQueue.shared.cancelAll(why: "removed")
        await WordAligner.shared.unload()
        try? FileManager.default.removeItem(at: Self.folder)
        state = Self.complete() ? .ready : .missing
    }

    private nonisolated static func fetch(progress: @escaping @Sendable (Int) -> Void) async throws {
        let list = files()
        guard !list.isEmpty else { throw CocoaError(.fileReadNoSuchFile) }
        var root = folder
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)
        var done = 0
        for file in list {
            let target = root.appendingPathComponent(file.path)
            if !matches(target, file.sha256) {
                guard let url = URL(string: file.from + "/" + file.path) else { throw URLError(.badURL) }
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                let before = done
                try await fetch(url, to: target, sha256: file.sha256) { progress(before + $0) }
            }
            done += size(target)
            progress(done)
        }
        try Task.checkCancellation()
        try Data().write(to: root.appendingPathComponent(mark))
    }

    private nonisolated static func fetch(_ url: URL, to target: URL, sha256: String,
                                          progress: (Int) -> Void) async throws {
        let part = target.appendingPathExtension("part")
        if !FileManager.default.fileExists(atPath: part.path) { try Data().write(to: part) }
        var offset = size(part)
        var total: Int?
        while total == nil || offset < total ?? 0 {
            // The song that is starting has the link first.
            await MediaFirst.wait()
            try Task.checkCancellation()
            var request = URLRequest(url: url)
            request.setValue("bytes=\(offset)-\(offset + 3_999_999)", forHTTPHeaderField: "Range")
            let data: Data, http: HTTPURLResponse
            do { (data, http) = try await Net.response(request, for: .wordModel) }
            catch let error as Net.HTTPError where error.code == 416 && offset > 0 { break } // all of it was here
            guard let next = range(status: http.statusCode, header: http.value(forHTTPHeaderField: "Content-Range"),
                                   count: data.count, offset: offset) else { throw URLError(.badServerResponse) }
            let handle = try FileHandle(forWritingTo: part)
            defer { try? handle.close() }
            try handle.truncate(atOffset: UInt64(next.from))
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
            offset = next.from + data.count
            total = next.total
            progress(offset)
        }
        guard matches(part, sha256) else {
            try? FileManager.default.removeItem(at: part)
            throw CocoaError(.fileReadCorruptFile)
        }
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: part, to: target)
    }

    /// Where the answer's bytes begin and how long the whole file is. A small file may come whole (200).
    nonisolated static func range(status: Int, header: String?, count: Int, offset: Int) -> (from: Int, total: Int)? {
        if status == 200 { return (0, count) }
        guard status == 206, count > 0, let header, header.hasPrefix("bytes ") else { return nil }
        let fields = header.dropFirst(6).split(separator: "/")
        guard fields.count == 2, let total = Int(fields[1]), total <= 200_000_000, offset + count <= total,
              fields[0] == "\(offset)-\(offset + count - 1)" else { return nil }
        return (offset, total)
    }

    private nonisolated static func size(_ file: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber)?.intValue ?? 0
    }

    nonisolated static func matches(_ file: URL, _ sha256: String) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try? handle.read(upToCount: 1_048_576), !data.isEmpty { hash.update(data: data) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined() == sha256
    }
}
