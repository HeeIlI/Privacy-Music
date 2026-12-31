import SwiftUI
import UIKit

/// The embedded cover saved at import, or a placeholder.
struct CoverView: View {
    let track: Track?
    let size: CGFloat
    /// nil keeps the usual rounding of a small cover.
    var corner: CGFloat? = nil
    var palette = PhonePalette()
    @State private var picture: (String, UIImage)?
    @Environment(\.displayScale) private var scale
    private var side: Int { CoverMemory.pixels(size, scale: scale) }
    /// A clip's release cover once it is known (ClipCovers), else the song's own picture.
    private var address: String? { ClipCovers.shared.known(track) ?? track?.thumbnail }
    static func key(address: String?, id: String?, side: Int) -> String {
        (address ?? id ?? "") + "#square" + String(side)
    }
    private var imageID: String { Self.key(address: address, id: track?.id, side: side) }

    var body: some View {
        Group {
            if let image = picture?.0 == imageID ? picture?.1 : CoverMemory.hit(imageID) {
                Image(uiImage: image).resizable().scaledToFill()
            } else if UIDevice.current.userInterfaceIdiom == .phone {
                ZStack {
                    LinearGradient(colors: [palette.glow, palette.ink, palette.bright], startPoint: .topLeading, endPoint: .bottomTrailing)
                    RecordArt(seed: track?.id ?? "PM").padding(size * 0.075)
                }
            } else {
                ZStack {
                    Rectangle().fill(.quaternary)
                    Image(systemName: track?.isBundled == true ? "waveform" : "music.note")
                        .font(.system(size: size * 0.4))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner ?? size * 0.12, style: .continuous))
        .accessibilityHidden(true)
        .task(id: imageID) {
            let key = imageID
            guard let track, picture?.0 != key else { return }
            // One that could not be had is asked for again when the app comes back.
            while !Task.isCancelled {
                await AppFront.notInBackground()
                if let image = CoverMemory.hit(key) { picture = (key, image); return }
                let address = self.address
                var url = track.isRemote ? ImageCache.cached(address) : track.coverURL
                if url == nil, let address { url = await ImageCache.shared.load(address) }
                if let url, let image = await CoverMemory.picture(key, local: url, side: side), !Task.isCancelled {
                    picture = (key, image)
                    return
                }
                await AppFront.nextReturn()
            }
        }
    }
}

func formatTime(_ seconds: Double) -> String {
    guard seconds > 0, let total = Int(exactly: seconds.rounded(.down)) else { return "0:00" }
    let h = total / 3600, m = total / 60 % 60, s = total % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}

import ImageIO

/// The app's return, for work that waits for it. Views do not read `scenePhase` for that: every cover and shelf on
/// all the tabs was rebuilt in the first frames after each return.
@MainActor
enum AppFront {
    static func notInBackground() async {
        while !Task.isCancelled, UIApplication.shared.applicationState == .background { await nextReturn() }
    }

    /// Until the app is active again, or the waiting task is cancelled.
    static func nextReturn() async {
        let returns = NotificationCenter.default.notifications(named: UIApplication.didBecomeActiveNotification)
        for await _ in returns.map({ _ in true }) { return }
    }
}

enum CoverWarmup {
    static func unique(_ urls: [String?], limit: Int) -> [String] {
        var seen = Set<String>()
        return urls.compactMap { $0 }.prefix(max(0, limit)).filter { seen.insert($0).inserted }
    }

    private static var permitted: Bool { !Task.isCancelled && !PhonePolicy.energySaving && !PhonePolicy.offline }
    /// Reads covers from disk (or the network) and decodes them into memory before a new set is shown, so they
    /// appear together with the cards instead of popping in one by one.
    static func warm(_ urls: [String?], limit: Int = 16) async {
        guard permitted else { return }
        let list = unique(urls, limit: limit)
        await withTaskGroup(of: Void.self) { group in
            for url in list {
                group.addTask {
                    guard permitted, CoverMemory.hit(url) == nil, let file = await ImageCache.shared.load(url), permitted else { return }
                    _ = await CoverMemory.picture(url, local: file, side: nil)
                }
            }
        }
    }
}

extension CoverWarmup {
    /// Puts the covers of rows further down on disk and decodes the first ones into memory, so a row finds its
    /// picture ready instead of decoding it on the main thread as it appears (F38.7, P1).
    static func ahead(_ urls: [String?], limit: Int = 200, decoded: Int = 60) async {
        guard !PhonePolicy.energySaving, !PhonePolicy.offline else { return }
        let list = Array(unique(urls, limit: limit).enumerated())
        await withTaskGroup(of: Void.self) { group in
            var next = 0
            while next < min(4, list.count) {
                let (place, url) = list[next]
                group.addTask { await ready(url, decode: place < decoded) }
                next += 1
            }
            while await group.next() != nil {
                guard next < list.count, permitted else { continue }
                let (place, url) = list[next]
                group.addTask { await ready(url, decode: place < decoded) }
                next += 1
            }
        }
    }

    /// One cover of a row: on disk, and in memory under the key `RemoteImage` asks for.
    private static func ready(_ url: String, decode: Bool) async {
        let key = url + "#square150"
        guard permitted, CoverMemory.hit(key) == nil, let first = YTParser.videoThumbnails(url).first,
              let file = await ImageCache.shared.load(first), decode, permitted else { return }
        _ = await CoverMemory.picture(key, local: file, side: 150)
    }
}

extension View {
    /// The rows of this list get their covers before they are scrolled into view.
    func coversAhead(_ songs: [Song], pixels: Int = 120) -> some View {
        modifier(VisibleCovers(songs: songs, keys: songs.prefix(200).map(\.id), pixels: pixels))
    }
}

struct VisibleCovers: ViewModifier {
    let songs: [Song]
    let keys: [String]
    let pixels: Int
    @Environment(\.tabPlayer) private var tabPlayer
    @Environment(\.snowSeen) private var seen
    func body(content: Content) -> some View {
        let ready = seen && tabPlayer?.mounted != true
        return content.task(id: ready ? keys : nil) {
            guard ready else { return }
            await AppFront.notInBackground()
            guard !Task.isCancelled else { return }
            await CoverWarmup.ahead(songs.prefix(200).map { YTParser.resize($0.thumbnail, pixels) })
        }
    }
}

/// NSCache evicts decoded thumbnails on memory pressure. Never decode full-size JPEGs in a row body.
enum CoverMemory {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 32 * 1024 * 1024
        cache.countLimit = 240
        return cache
    }()

    static func pixels(_ size: CGFloat, scale: CGFloat) -> Int {
        guard size.isFinite, scale.isFinite, size > 0, scale > 0 else { return 1 }
        // Bucket nearby widths to avoid another decode during layout changes.
        return min(1080, Int(min(1080, ceil(size * scale / 12) * 12)))
    }

    static func clear() { cache.removeAllObjects() }
    static func hit(_ key: String?) -> UIImage? {
        guard let key else { return nil }
        return cache.object(forKey: key as NSString)
    }

    static func picture(_ key: String, local file: URL, side: Int? = nil) async -> UIImage? {
        if let saved = hit(key) { return saved }
        // One cover always goes to the same decoder, so two callers still share one decode.
        return await decoders[Int(UInt(bitPattern: key.hashValue) % UInt(decoders.count))].read(key, file: file, side: side)
    }

    // Mutable profile artwork has no stable cache key.
    static func localPicture(_ file: URL) async -> UIImage? {
        UIImage(contentsOfFile: file.path)
    }

    static func now(_ url: String, key: String, side: Int? = nil, memoryOnly: Bool = false) -> UIImage? {
        if let saved = hit(key) { return saved }
        guard !memoryOnly else { return nil }
        guard let first = YTParser.videoThumbnails(url).first, let file = ImageCache.cached(first),
              let bytes = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, bytes <= 20_000 else { return nil }
        let marked = Diag.now()
        guard let image = decode(file, side: side) else { return nil }
        if Thread.isMainThread { MainActor.assumeIsolated { Diag.mark("decode", since: marked) } }
        store(image, key)
        return image
    }

    private static func store(_ image: UIImage, _ key: String) {
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        cache.setObject(image, forKey: key as NSString, cost: cost)
    }

    // Short ImageIO jobs off the UI actor, three at a time: one queue fell behind a fast scroll (F38.6).
    // A second caller waiting for the same artwork reuses the first decode, including Control Center.
    private static let decoders = [DecoderQueue(), DecoderQueue(), DecoderQueue()]
    private actor DecoderQueue {
        func read(_ key: String, file: URL, side: Int?) -> UIImage? {
            guard !Task.isCancelled else { return nil }
            if let saved = CoverMemory.hit(key) { return saved }
            guard let image = CoverMemory.decode(file, side: side) else { return nil }
            CoverMemory.store(image, key)
            return image
        }
    }

    // Some 4:3 video previews include a 16:9 frame between two baked-in
    // black bars. Require both bars and a visible frame before cropping.
    private static func letterboxed(_ image: CGImage) -> Bool {
        guard abs(image.width * 3 - image.height * 4) <= 4,
              let ctx = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8,
                                  bytesPerRow: 32, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = ctx.data else { return false }
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: 32, height: 32))
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        func bright(_ row: Int) -> Int {
            (2..<30).reduce(0) { $0 + (bytes[row * 32 + $1] > 20 ? 1 : 0) }
        }
        return [1, 2, 29, 30].allSatisfy { bright($0) <= 1 } && bright(5) >= 4 && bright(26) >= 4
    }

    /// Without bars baked into the picture; a video frame inside a 4:3 preview becomes its 16:9 again.
    static func clean(_ image: CGImage) -> CGImage {
        var cut = EdgeTrim.trimmed(image)
        if cut == nil, letterboxed(image) {
            let height = image.width * 9 / 16
            cut = image.cropping(to: CGRect(x: 0, y: (image.height - height) / 2, width: image.width, height: height))
        }
        // A 4:3 or wider picture is a video's frame, which may carry one more strip of its own.
        guard image.width * 3 >= image.height * 4 else { return cut ?? image }
        return EdgeTrim.withoutBlackStrips(cut ?? image)
    }

    static func square(_ picture: CGImage) -> CGImage? {
        let image = clean(picture)
        let side = min(image.width, image.height)
        let rect = CGRect(x: (image.width - side) / 2, y: (image.height - side) / 2, width: side, height: side)
        return image.cropping(to: rect)
    }

    static func decode(_ file: URL, side: Int?) -> UIImage? {
        guard let src = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        var maxEdge = 720
        if let side {
            let info = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
            let w = (info?[kCGImagePropertyPixelWidth] as? Int) ?? 1
            let h = (info?[kCGImagePropertyPixelHeight] as? Int) ?? 1
            let ratio = Double(max(w, h)) / Double(max(1, min(w, h)))
            maxEdge = Int(Double(side) * min(2, ratio))
        }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxEdge]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else { return nil }
        guard side != nil else { return UIImage(cgImage: clean(cg)) }
        guard let cropped = square(cg) else { return nil }
        return UIImage(cgImage: cropped)
    }
}
