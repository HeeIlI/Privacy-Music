import Foundation

/// The first bytes of a YouTube audio file (fragmented MP4: ftyp, moov, sidx, then moof+mdat pairs) made into a file
/// AVPlayer plays on its own: whole fragments as they are, the first unfinished one cut to the samples that arrived
/// whole, the index (sidx) renamed `free` so nothing points past the end. Mirrors plans/instant/mp4prefix_reference.py.
enum Mp4Prefix {
    struct Made: Sendable { let bytes: [UInt8]; let seconds: Double; let fragments: Int }
    struct Box {
        let type: String; let start: Int; let size: Int; let header: Int
        var end: Int { start + size }
        var body: Int { start + header }
    }
    struct Track { let timescale: UInt32; let defaultDuration: UInt32; let defaultSize: UInt32 }
    struct Fragment {
        let traf: Box; let trun: Box; let count: Int; let entry: Int; let firstEntry: Int
        let dataOffsetAt: Int?; let dataStart: Int; let sizes: [Int]; let durations: [Int]
    }

    static func u32(_ b: [UInt8], _ o: Int) -> UInt32? {
        guard o >= 0, o + 4 <= b.count else { return nil }
        return UInt32(b[o]) << 24 | UInt32(b[o + 1]) << 16 | UInt32(b[o + 2]) << 8 | UInt32(b[o + 3])
    }
    static func u64(_ b: [UInt8], _ o: Int) -> UInt64? {
        guard let hi = u32(b, o), let lo = u32(b, o + 4) else { return nil }
        return UInt64(hi) << 32 | UInt64(lo)
    }
    static func put32(_ b: inout [UInt8], _ o: Int, _ v: UInt32) {
        b[o] = UInt8(truncatingIfNeeded: v >> 24); b[o + 1] = UInt8(truncatingIfNeeded: v >> 16)
        b[o + 2] = UInt8(truncatingIfNeeded: v >> 8); b[o + 3] = UInt8(truncatingIfNeeded: v)
    }

    /// A box whose header fits before `limit` (its body may be cut).
    static func box(_ b: [UInt8], _ o: Int, limit: Int) -> Box? {
        guard o >= 0, o + 8 <= limit, o + 8 <= b.count, let s = u32(b, o) else { return nil }
        let type = String(decoding: b[(o + 4)..<(o + 8)], as: UTF8.self)
        var size = Int(s), header = 8
        if s == 1 {
            guard let large = u64(b, o + 8), large < UInt64(Int32.max) else { return nil }
            size = Int(large); header = 16
        } else if s == 0 {
            size = limit - o
        }
        guard size >= header else { return nil }
        return Box(type: type, start: o, size: size, header: header)
    }

    static func children(_ b: [UInt8], of p: Box) -> [Box] {
        var out: [Box] = [], o = p.body
        while o < p.end, let c = box(b, o, limit: p.end), c.end <= p.end { out.append(c); o = c.end }
        return out
    }
    static func child(_ b: [UInt8], _ p: Box, _ type: String) -> Box? { children(b, of: p).first { $0.type == type } }

    /// The track's timescale (moov/trak/mdia/mdhd) and its defaults (moov/mvex/trex).
    static func track(_ b: [UInt8], moov: Box) -> Track? {
        guard let trak = child(b, moov, "trak"), let mdia = child(b, trak, "mdia"), let mdhd = child(b, mdia, "mdhd"),
              mdhd.body < b.count, let ts = u32(b, mdhd.body + (b[mdhd.body] == 1 ? 20 : 12)) else { return nil }
        var dd: UInt32 = 0, ds: UInt32 = 0
        if let mvex = child(b, moov, "mvex"), let trex = child(b, mvex, "trex") {
            dd = u32(b, trex.body + 12) ?? 0
            ds = u32(b, trex.body + 16) ?? 0
        }
        return Track(timescale: ts, defaultDuration: dd, defaultSize: ds)
    }

    static func fragment(_ b: [UInt8], moof: Box, mdat: Box, track: Track) -> Fragment? {
        guard moof.header == 8 else { return nil }
        let parts = children(b, of: moof)
        let trafs = parts.filter { $0.type == "traf" }
        guard trafs.count == 1, let traf = trafs.first, traf.header == 8, let tfhd = child(b, traf, "tfhd"),
              children(b, of: traf).filter({ $0.type == "trun" }).count == 1, let trun = child(b, traf, "trun"),
              trun.header == 8, let tfRaw = u32(b, tfhd.body) else { return nil }
        let tf = tfRaw & 0xFFFFFF
        var p = tfhd.body + 8, base = moof.start
        if tf & 0x1 != 0 { guard let v = u64(b, p), v < UInt64(Int32.max) else { return nil }; base = Int(v); p += 8 }
        if tf & 0x2 != 0 { p += 4 }
        var dd = track.defaultDuration, ds = track.defaultSize
        if tf & 0x8 != 0 { guard let v = u32(b, p) else { return nil }; dd = v; p += 4 }
        if tf & 0x10 != 0 { guard let v = u32(b, p) else { return nil }; ds = v; p += 4 }
        guard let trRaw = u32(b, trun.body), let n = u32(b, trun.body + 4) else { return nil }
        let flags = trRaw & 0xFFFFFF, count = Int(n)
        var q = trun.body + 8, dataOffsetAt: Int?, dataStart = mdat.body
        if flags & 0x1 != 0 {
            guard let v = u32(b, q) else { return nil }
            dataOffsetAt = q; dataStart = base + Int(Int32(bitPattern: v)); q += 4
        }
        if flags & 0x4 != 0 { q += 4 }
        let entry = 4 * (flags & 0xF00).nonzeroBitCount
        guard count > 0, q + count * entry <= trun.end else { return nil }
        var sizes: [Int] = [], durations: [Int] = []
        sizes.reserveCapacity(count); durations.reserveCapacity(count)
        for i in 0..<count {
            var r = q + i * entry, d = dd, s = ds
            if flags & 0x100 != 0 { d = u32(b, r) ?? 0; r += 4 }
            if flags & 0x200 != 0 { s = u32(b, r) ?? 0 }
            sizes.append(Int(s)); durations.append(Int(d))
        }
        return Fragment(traf: traf, trun: trun, count: count, entry: entry, firstEntry: q,
                        dataOffsetAt: dataOffsetAt, dataStart: dataStart, sizes: sizes, durations: durations)
    }

    /// nil when the bytes are not a fragmented MP4 this understands, or hold less than `minSeconds` of audio.
    static func make(_ b: [UInt8], minSeconds: Double = 1) -> Made? {
        var out: [UInt8] = [], o = 0, moov: Box?
        while true {
            guard let x = box(b, o, limit: b.count) else { return nil }
            if x.type == "moof" { break }
            guard x.end <= b.count else { return nil }
            if x.type == "moov" { moov = x }
            var copy = Array(b[x.start..<x.end])
            if x.type == "sidx" { copy.replaceSubrange(4..<8, with: Array("free".utf8)) }
            out += copy
            o = x.end
        }
        guard let moov, let info = track(b, moov: moov), info.timescale > 0 else { return nil }
        var ticks = 0, fragments = 0
        while let moof = box(b, o, limit: b.count) {
            if moof.type != "moof" {
                // Some muxers put `uuid` boxes between fragments; `mfra` indexes the whole file, so it is dropped.
                guard moof.end <= b.count else { break }
                var copy = Array(b[moof.start..<moof.end])
                if moof.type == "sidx" { copy.replaceSubrange(4..<8, with: Array("free".utf8)) }
                if moof.type != "mfra" { out += copy }
                o = moof.end
                continue
            }
            guard moof.end <= b.count, let mdat = box(b, moof.end, limit: b.count), mdat.type == "mdat",
                  let f = fragment(b, moof: moof, mdat: mdat, track: info) else { break }
            if mdat.end <= b.count {
                out += b[moof.start..<mdat.end]
                ticks += f.durations.reduce(0, +); fragments += 1; o = mdat.end
                continue
            }
            guard f.dataStart == mdat.body, mdat.header == 8 else { break }
            var n = 0, bytes = 0
            while n < f.count, f.dataStart + bytes + f.sizes[n] <= b.count { bytes += f.sizes[n]; n += 1 }
            guard n > 0 else { break }
            let removed = (f.count - n) * f.entry
            var head = Array(b[moof.start..<moof.end])
            let rel = { (absolute: Int) in absolute - moof.start }
            head.removeSubrange(rel(f.firstEntry + n * f.entry)..<rel(f.firstEntry + f.count * f.entry))
            put32(&head, rel(f.trun.start), UInt32(f.trun.size - removed))
            put32(&head, rel(f.traf.start), UInt32(f.traf.size - removed))
            put32(&head, 0, UInt32(moof.size - removed))
            put32(&head, rel(f.trun.body) + 4, UInt32(n))
            if let at = f.dataOffsetAt, let v = u32(b, at) {
                put32(&head, rel(at), UInt32(bitPattern: Int32(bitPattern: v) - Int32(removed)))
            }
            out += head
            var mdatHeader = [UInt8](repeating: 0, count: 8)
            put32(&mdatHeader, 0, UInt32(8 + bytes))
            mdatHeader.replaceSubrange(4..<8, with: Array("mdat".utf8))
            out += mdatHeader
            out += b[f.dataStart..<(f.dataStart + bytes)]
            ticks += f.durations.prefix(n).reduce(0, +); fragments += 1
            break
        }
        let seconds = Double(ticks) / Double(info.timescale)
        guard fragments > 0, seconds >= minSeconds else { return nil }
        return Made(bytes: out, seconds: seconds, fragments: fragments)
    }
}
