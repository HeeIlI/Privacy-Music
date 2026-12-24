import ImageIO
import CryptoKit
import PhotosUI
import SwiftUI

/// Covers stay inside the active profile, separate from shared playlists and cloud exports.
enum PlaylistArt {
    static let changed = Notification.Name("PlaylistArt.changed")

    static func file(_ id: String) -> URL {
        let digest = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        return PhoneProfile.currentDirectory.appendingPathComponent("playlist-\(digest).jpg")
    }

    static func save(_ image: UIImage?, for id: String) throws {
        let url = file(id)
        if let image {
            guard let bytes = image.jpegData(compressionQuality: 0.9) else { throw CocoaError(.fileWriteUnknown) }
            try Storage.write(bytes, to: url)
        } else if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        NotificationCenter.default.post(name: changed, object: url)
    }

    static func composite(_ images: [UIImage]) -> UIImage? {
        guard images.count == 1 || images.count == 4 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let side: CGFloat = 1024
        let tile = images.count == 4 ? side / 2 : side
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            for (i, image) in images.enumerated() {
                let cell = CGRect(x: CGFloat(i % 2) * tile, y: CGFloat(i / 2) * tile, width: tile, height: tile)
                let scale = tile / max(1, min(image.size.width, image.size.height))
                let w = image.size.width * scale, h = image.size.height * scale
                context.cgContext.saveGState()
                context.cgContext.clip(to: cell)
                image.draw(in: CGRect(x: cell.midX - w / 2, y: cell.midY - h / 2, width: w, height: h))
                context.cgContext.restoreGState()
            }
        }
    }
}

struct PlaylistCover: View {
    let playlist: UserPlaylist
    @State private var image: UIImage?
    @State private var version = 0
    /// The picture's key as last read, so that drawing does not ask the disk.
    @MainActor private static var shown: [String: String] = [:]

    var body: some View {
        let url = PlaylistArt.file(playlist.id)
        // Decoded before: there in the first frame, not a grey square on every return to the Library.
        let ready = image ?? CoverMemory.hit(Self.shown[playlist.id])
        Color.clear.overlay {
            if let image = ready {
                Image(uiImage: image).resizable().scaledToFill()
            } else if playlist.id.isEmpty {
                LinearGradient(colors: [.pink, .purple, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "heart.fill").resizable().scaledToFit().scaleEffect(0.44).foregroundStyle(.white)
            } else {
                RemoteImage(url: YTParser.resize(playlist.songs.first?.thumbnail, 544))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: PD.rowArtRadius, style: .continuous))
        .task(id: "\(playlist.id)|\(version)") {
            guard let key = key(url) else { image = nil; Self.shown[playlist.id] = nil; return }
            Self.shown[playlist.id] = key
            // 660 px covers the largest place it is shown (220 pt on a 3× screen).
            image = await CoverMemory.picture(key, local: url, side: 660)
        }
        .onReceive(NotificationCenter.default.publisher(for: PlaylistArt.changed)) { note in
            if note.object as? URL == url { version += 1 }
        }
        .accessibilityHidden(true)
    }

    /// The person's own picture for this playlist, by its date; nil when there is none.
    private func key(_ url: URL) -> String? {
        let date = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        return date.map { "playlist:\(playlist.id):\($0.timeIntervalSince1970)" }
    }
}

struct PlaylistArtPicker: View {
    let playlist: UserPlaylist
    @Environment(\.dismiss) private var dismiss
    @State private var item: PhotosPickerItem?
    @State private var busy = false
    @State private var failure: String?
    @State private var search = ""

    private var choices: [Song] {
        var seen = Set<String>()
        return playlist.songs.filter { song in
            guard let url = song.thumbnail, song.matchesPlaylistQuery(search) else { return false }
            return seen.insert(url).inserted
        }
    }

    var body: some View {
        let songs = choices
        NavigationStack {
            List {
                Section {
                    PhotosPicker(selection: $item, matching: .images) {
                        Label(T("Вибрати з Фото"), systemImage: "photo.on.rectangle")
                    }
                    if songs.count >= 4 {
                        Button { choose(Array(songs.prefix(4))) } label: {
                            HStack {
                                Label(T("Колаж"), systemImage: "square.grid.2x2")
                                Spacer()
                                ForEach(songs.prefix(4), id: \.thumbnail) { song in
                                    RemoteImage(url: YTParser.resize(song.thumbnail, 120), thumbnail: true).frame(width: 30, height: 30)
                                }
                            }
                        }
                    }
                    Button { save(nil) } label: { Label(T("Стандартна обкладинка"), systemImage: "arrow.uturn.backward") }
                }.phoneRows()
                if let failure { Text(failure).foregroundStyle(.red) }
                if !songs.isEmpty {
                    Section(T("З пісень плейлиста")) {
                        ForEach(songs, id: \.thumbnail) { song in
                            Button { choose([song]) } label: {
                                HStack {
                                    RemoteImage(url: YTParser.resize(song.thumbnail, 180), thumbnail: true).frame(width: 56, height: 56)
                                    VStack(alignment: .leading) {
                                        Text(song.title)
                                        Text(song.artistText).font(.caption).foregroundStyle(.secondary)
                                    }.lineLimit(1)
                                }
                            }.buttonStyle(.plain)
                        }
                    }.phoneRows()
                }
            }
            .disabled(busy)
            .overlay { if busy { ProgressView().padding(PD.gap).background(.regularMaterial, in: Capsule()) } }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: T("Пісня, виконавець або альбом"))
            .navigationTitle(T("Змінити обкладинку"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { SheetCloseButton { dismiss() }.disabled(busy) } }
            .task(id: item) {
                guard let item else { return }
                busy = true
                defer { busy = false }
                guard let bytes = try? await item.loadTransferable(type: Data.self),
                      let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { failed(); return }
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2048]
                guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                      let image = PlaylistArt.composite([UIImage(cgImage: cgImage)]) else { failed(); return }
                if !Task.isCancelled { save(image) }
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private func choose(_ songs: [Song]) {
        busy = true
        Task {
            defer { busy = false }
            var images: [UIImage] = []
            for song in songs {
                guard let url = YTParser.resize(song.thumbnail, 544), let file = await ImageCache.shared.load(url),
                      let image = UIImage(contentsOfFile: file.path) else { failed(); return }
                images.append(image)
            }
            guard let result = PlaylistArt.composite(images) else { failed(); return }
            save(result)
        }
    }

    private func failed() { failure = T("Не вдалося прочитати обкладинку") }

    private func save(_ image: UIImage?) {
        do {
            try PlaylistArt.save(image, for: playlist.id)
            dismiss()
        } catch { failure = error.userMessage }
    }
}
