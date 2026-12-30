import Foundation

/// A fetched file is looked over before it is kept: a half or garbled one would be played for as long as it is saved.
enum Mp4Check {
    enum Fail: String { case size, parse, length }
    /// Longer files are only measured: reading them costs several times their size in memory.
    static let parseLimit = 12_000_000

    /// nil: the file is whole. `total` is the size the server gave, `stated` the length YouTube stated, in seconds.
    static func whole(_ file: URL, total: Int, stated: Double?) -> Fail? {
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int
        guard size == total else { return .size }
        guard total <= parseLimit else { return nil }
        // Only a trailing index may be left out by the parser.
        guard let data = try? Data(contentsOf: file), let made = Mp4Prefix.make([UInt8](data)),
              made.bytes.count >= total - 64 * 1024 else { return .parse }
        if let stated, abs(made.seconds - stated) > 1.5 { return .length }
        return nil
    }

    /// `whole` against the length the book has from YouTube for this id; a failure goes into the diagnostics.
    static func passes(_ file: URL, total: Int, id: String, lane: String) -> Bool {
        let known = LengthBook.shared.get(id)
        guard let fail = whole(file, total: total, stated: known?.origin == .stated ? known?.seconds : nil) else { return true }
        Diag.log("integrity", ["tag": Diag.tag(id), "result": "fail", "why": fail.rawValue, "lane": lane])
        return false
    }
}
