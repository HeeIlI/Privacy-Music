import ImageIO
import SwiftUI

struct LibraryCollectionInput: Equatable {
    let liked: [Song]
    let downloaded: [Song]
    let playlists: [UserPlaylist]
    let local: [Track]

    var tracks: [Track] {
        var seen = Set<String>()
        let songs = liked + downloaded + playlists.flatMap(\.songs)
        return songs.filter { seen.insert($0.id).inserted }.map(\.track) + local
    }
}

private struct LibraryHistoryRow<Content: View>: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var music: MusicLibrary
    @ObservedObject private var log = PlayLog.shared
    let content: ([Track]) -> Content

    /// The last dozen songs played, newest first; the whole log is not walked for them.
    private var recent: [Track] {
        var seen = Set<String>()
        var found: [Track] = []
        if !PrivateSession.isOn(), let song = log.current, let track = historyTrack(song, library: library) {
            seen.insert(song.id)
            found.append(track)
        }
        for play in music.plays.reversed() {
            if found.count == 12 { break }
            guard seen.insert(play.song).inserted, let song = music.songs[play.song],
                  let track = historyTrack(song, library: library) else { continue }
            found.append(track)
        }
        return found
    }

    var body: some View {
        let tracks = recent
        if !tracks.isEmpty { content(tracks) }
    }
}

/// The phone's Library (approved mockup, plans/HANDOFF-ios-073-library.md): section chips, then History,
/// Playlists and Artists with their music. An empty section is not shown.
///
/// It watches neither the player nor download progress: the playing mark reads only the song's id.
struct LibraryHome: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var music: MusicLibrary
    @Environment(\.dynamicTypeSize) private var type
    @State private var downloaded: [Song] = [] // the publisher sends the current list at once
    @State private var artists: [LibraryArtists.Group] = []
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    /// The «На цьому пристрої» page, built by the Library screen.
    let onDevice: AnyView

    init(onDevice: AnyView) { self.onDevice = onDevice }

    @State private var collection: [Track] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                chips(collection)
                LibraryHistoryRow { history($0) }
                if !music.playlists.isEmpty { playlists }
                if !artists.isEmpty { performers(collection) }
            }
            .padding(.top, PD.tight)
            .padding(.bottom, 24)
        }
        .diagScroll()
        .onReceive(Downloads.shared.$songs) { if $0 != downloaded { downloaded = $0 } }
        .onChange(of: LibraryCollectionInput(liked: music.liked, downloaded: downloaded,
                                             playlists: music.playlists, local: library.tracks),
                  initial: true) { _, input in collection = input.tracks }
        .task(id: collection) {
            let tracks = collection
            let groups = await Task.detached(priority: .utility) {
                Array(LibraryArtists.groups(tracks).sorted { $0.tracks.count > $1.tracks.count }.prefix(10))
            }.value
            if !Task.isCancelled, groups != artists { artists = groups }
        }
    }

    // MARK: - chips

    private func chips(_ collection: [Track]) -> some View {
        // One column only when the text is too large for two.
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: type.isAccessibilitySize ? 1 : 2)
        // A section that stands below as well gets another picture here.
        let artistCover = artists.last?.cover
        let playlistCover = music.playlists.first?.songs.last?.track
        return LazyVGrid(columns: columns, spacing: 8) {
            chip(T("Вподобані"), "heart.fill", music.liked.first?.track) { LikedSongsView() }
            chip(T("Завантажено"), "arrow.down.circle.fill", downloaded.first?.track) { DownloadsView() }
            chip(T("Плейлисти"), "music.note.list", playlistCover) { PlaylistsView() }
            chip(T("Альбоми"), "square.stack.fill", collection.first { $0.albumID != nil && $0.thumbnail != nil }) {
                LibraryGroups(tracks: collection, albums: true)
            }
            chip(T("Виконавці"), "music.mic", artistCover) { LibraryGroups(tracks: collection, albums: false) }
            chip(T("Колекція"), "music.note", collection.last) {
                LibraryGroupPage(title: T("Колекція"), browseID: nil, tracks: collection)
            }
            if !library.tracks.isEmpty {
                chip(T("На цьому пристрої"), "iphone", library.tracks.first) { onDevice }
            }
        }
        .padding(.horizontal, PD.margin)
    }

    private func chip<Destination: View>(_ title: String, _ icon: String, _ cover: Track?,
                                         @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink {
            destination().phoneSurface().phoneBack()
        } label: {
            LibraryChipLabel(title: title, icon: icon, cover: cover, height: 56 * min(scale, 1.3))
        }
        .buttonStyle(.plain)
    }

    // MARK: - sections

    private func header<Destination: View>(_ title: String, @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink {
            destination().phoneSurface().phoneBack()
        } label: {
            HStack(spacing: 10) {
                Text(title).font(PT.section).lineLimit(1).minimumScaleFactor(0.8)
                Image(systemName: "chevron.forward").font(.footnote.bold()).foregroundStyle(.tertiary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, PD.margin)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isHeader)
    }

    private func shelf<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) { content() }
                .padding(.horizontal, PD.margin)
                // Room for the card's shadow.
                .padding(.bottom, 16)
        }
        .padding(.bottom, -16)
    }

    private func history(_ tracks: [Track]) -> some View {
        let side = min(216 * scale, 260)
        return VStack(alignment: .leading, spacing: 12) {
            header(T("Історія")) { HistoryView() }
            shelf {
                ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                    // No state of the player is read here, so it is not observed.
                    Button { PlayerController.shared?.play(tracks, startAt: index) } label: {
                        LibraryHistoryCard(track: track, side: side)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var playlists: some View {
        VStack(alignment: .leading, spacing: 12) {
            header(T("Плейлисти")) { PlaylistsView() }
            shelf {
                ForEach(music.playlists) { list in
                    NavigationLink {
                        UserPlaylistView(id: list.id).phoneBack().phoneSurface()
                    } label: {
                        LibraryStack(playlist: list, width: min(164 * scale, 200))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func performers(_ collection: [Track]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header(T("Виконавці")) { LibraryGroups(tracks: collection, albums: false) }
            shelf {
                ForEach(artists, id: \.key) { group in
                    NavigationLink {
                        LibraryGroupPage(title: group.name, browseID: group.channel, tracks: group.tracks)
                            .phoneSurface().phoneBack()
                    } label: {
                        LibraryArtistCard(group: group, width: min(216 * scale, 260))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - cards

/// The thin light edge that gives a card its depth for next to nothing.
private struct LibraryRim: View {
    let radius: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(LinearGradient(colors: [.white.opacity(0.12), .white.opacity(0.04)],
                                         startPoint: .top, endPoint: .bottom), lineWidth: 1)
            .allowsHitTesting(false)
    }
}

private struct LibraryChipLabel: View {
    let title: String
    let icon: String
    let cover: Track?
    let height: CGFloat
    var palette = PhonePalette()
    @State private var tone: LibraryTone.Tone?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        HStack(spacing: 8) {
            if let cover {
                CoverView(track: cover, size: height, corner: 0)
            } else {
                Image(systemName: icon).font(.title3).foregroundStyle(palette.tint).frame(width: height * 0.75, height: height)
            }
            TileTitle(text: title)
            Spacer(minLength: 0)
        }
        .padding(.trailing, 6)
        .frame(height: height)
        .background((tone ?? LibraryTone.cached(cover))?.color(dark: palette.dark, lightness: 0.19) ?? palette.tint.opacity(0.16))
        .clipShape(shape)
        .overlay { LibraryRim(radius: 13) }
        // One shadow from a plain shape, not from the pictures and text above it.
        .background { shape.fill(palette.base).shadow(color: .black.opacity(0.22), radius: 3, y: 2) }
        .contentShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .task(id: cover?.id) {
            guard LibraryTone.cached(cover) == nil else { return }
            let found = await LibraryTone.shared.tone(for: cover)
            withAnimation(.easeOut(duration: 0.2)) { tone = found }
        }
    }
}

private struct LibraryHistoryCard: View {
    let track: Track
    let side: CGFloat
    var palette = PhonePalette()

    var body: some View {
        // The only thing of the player this card reads.
        let playing = track.videoId != nil && NowPlayingMark.shared.videoID == track.videoId
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        VStack(alignment: .leading, spacing: 2) {
            CoverView(track: track, size: side, corner: 16)
                .overlay { LibraryRim(radius: 16) }
                .overlay(alignment: .bottomLeading) {
                    if playing {
                        Image(systemName: "waveform").font(.footnote.weight(.bold)).foregroundStyle(palette.tint)
                            .padding(.horizontal, 10).frame(height: 28)
                            .background(.black.opacity(0.75), in: Capsule())
                            .padding(10)
                    }
                }
                .background { shape.fill(palette.base).shadow(color: .black.opacity(0.35), radius: 8, y: 6) }
                .padding(.bottom, 8)
            Text(track.displayTitle).font(PT.card)
                .foregroundStyle(playing ? AnyShapeStyle(palette.tint) : AnyShapeStyle(.primary))
            Text(track.displayArtist).font(PT.cardSub).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .frame(width: side, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A playlist as a small stack: its cover in front, two more of its songs peeking out behind.
private struct LibraryStack: View {
    let playlist: UserPlaylist
    let width: CGFloat
    var palette = PhonePalette()

    private var behind: [Track] {
        var seen = Set<String>()
        if let first = playlist.songs.first?.thumbnail { seen.insert(first) }
        var found: [Track] = []
        for song in playlist.songs where found.count < 2 {
            guard let picture = song.thumbnail, seen.insert(picture).inserted else { continue }
            found.append(song.track)
        }
        return found
    }

    var body: some View {
        let front = width * 0.8
        let behind = self.behind
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        VStack(alignment: .leading, spacing: 2) {
            ZStack(alignment: .leading) {
                ForEach(Array(behind.enumerated().reversed()), id: \.element.id) { index, track in
                    let size = front - CGFloat(index + 1) * 16
                    CoverView(track: track, size: size, corner: 14)
                        .brightness(index == 0 ? -0.12 : -0.3)
                        .offset(x: front - size + CGFloat(index + 1) * (width - front) / 2)
                }
                PlaylistCover(playlist: playlist)
                    .frame(width: front, height: front)
                    .clipShape(shape)
                    .overlay { LibraryRim(radius: 16) }
                    .background { shape.fill(palette.base).shadow(color: .black.opacity(0.4), radius: 7, x: 4, y: 5) }
            }
            .frame(width: width, height: front, alignment: .leading)
            .padding(.bottom, 8)
            Text(playlist.name).font(PT.card)
            Text(songCount(playlist.songs.count)).font(PT.cardSub).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A tall card in the colour of the artist's picture: the portrait (or a cover of theirs), other covers of the
/// same artist at the sides, and the name in large letters.
private struct LibraryArtistCard: View {
    let group: LibraryArtists.Group
    let width: CGFloat
    var palette = PhonePalette()
    @State private var tone: LibraryTone.Tone?

    private var sides: [Track] {
        var seen = Set<String>()
        if let cover = group.cover?.thumbnail { seen.insert(cover) }
        var found: [Track] = []
        for track in group.tracks where found.count < 2 {
            guard let picture = track.thumbnail, seen.insert(picture).inserted else { continue }
            found.append(track)
        }
        return found
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let art = width * 0.667
        let small = width * 0.444
        let sides = self.sides
        let portrait = group.channel.flatMap { ArtistPortraits.shared.url(for: $0) }
        VStack(spacing: 0) {
            ZStack {
                ForEach(Array(sides.enumerated()), id: \.element.id) { index, track in
                    CoverView(track: track, size: small, corner: 12)
                        .brightness(-0.15)
                        .offset(x: (index == 0 ? -1 : 1) * width / 2)
                }
                Group {
                    if let portrait {
                        RemoteImage(url: YTParser.resize(portrait, 360)).frame(width: art, height: art)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    } else {
                        CoverView(track: group.cover, size: art, corner: 16)
                    }
                }
                .background {
                    RoundedRectangle(cornerRadius: 16, style: .continuous).fill(palette.base)
                        .shadow(color: .black.opacity(0.4), radius: 8, y: 6)
                }
            }
            .frame(width: width, height: art)
            .padding(.top, 20)
            Spacer(minLength: 10)
            Text(group.name)
                .font(PT.card)
                .lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.bottom, 16)
        }
        .frame(width: width)
        .frame(minHeight: width * 1.1)
        .background {
            ZStack {
                (tone ?? LibraryTone.cached(group.cover))?.color(dark: palette.dark, lightness: 0.28) ?? palette.tint.opacity(0.2)
                LinearGradient(colors: [.clear, .black.opacity(palette.dark ? 0.35 : 0)], startPoint: .center, endPoint: .bottom)
            }
        }
        .clipShape(shape)
        .overlay { LibraryRim(radius: 18) }
        .background { shape.fill(palette.base).shadow(color: .black.opacity(0.35), radius: 8, y: 6) }
        .contentShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(group.name)
        .accessibilityIdentifier("library.artist")
        .task(id: group.cover?.id) {
            guard LibraryTone.cached(group.cover) == nil else { return }
            let found = await LibraryTone.shared.tone(for: group.cover)
            withAnimation(.easeOut(duration: 0.2)) { tone = found }
        }
    }
}

// MARK: - colour

/// The colour of a cover, worked out once per picture off the main thread.
actor LibraryTone {
    static let shared = LibraryTone()

    struct Tone: Equatable, Sendable {
        let hue: Double
        let saturation: Double

        /// Muted to sit under the theme: dark cards on a dark theme, pale ones on a light theme.
        func color(dark: Bool, lightness: Double) -> Color {
            let l = dark ? lightness : 0.86
            let s = min(saturation, 0.42)
            let value = l + s * min(l, 1 - l)
            return Color(hue: hue, saturation: value == 0 ? 0 : 2 * (1 - l / value), brightness: value)
        }
    }

    /// Read in `body`, so a card that comes back into view is not repainted a frame later.
    private nonisolated static let lock = NSLock()
    private nonisolated(unsafe) static var known: [String: Tone] = [:]

    private nonisolated static func key(_ track: Track?) -> String? {
        guard let track else { return nil }
        return track.thumbnail ?? (track.hasCover ? track.id : nil)
    }

    nonisolated static func cached(_ track: Track?) -> Tone? {
        guard let key = key(track) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return known[key]
    }

    private nonisolated static func keep(_ tone: Tone, _ key: String) {
        lock.lock()
        defer { lock.unlock() }
        known[key] = tone
    }

    func tone(for track: Track?) async -> Tone? {
        guard let track, let key = Self.key(track) else { return nil }
        if let tone = Self.cached(track) { return tone }
        var file = track.coverURL
        if file == nil, let thumbnail = track.thumbnail { file = await ImageCache.shared.load(thumbnail) }
        guard let file, let tone = Self.read(file) else { return nil }
        Self.keep(tone, key)
        return tone
    }

    /// The average of the more colourful half of a 24-pixel copy.
    static func read(_ file: URL) -> Tone? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 24]
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return tone(of: image)
    }

    private struct Pixel {
        let r: Double
        let g: Double
        let b: Double
        var colourfulness: Double { max(r, g, b) - min(r, g, b) }
    }

    static func tone(of image: CGImage) -> Tone? {
        let side = 24
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        var pixels: [Pixel] = []
        for start in stride(from: 0, to: bytes.count, by: 4) {
            let red = Double(bytes[start]) / 255.0
            let green = Double(bytes[start + 1]) / 255.0
            let blue = Double(bytes[start + 2]) / 255.0
            pixels.append(Pixel(r: red, g: green, b: blue))
        }
        let chosen = pixels.sorted { $0.colourfulness > $1.colourfulness }.prefix(pixels.count / 2)
        var r = 0.0, g = 0.0, b = 0.0
        for pixel in chosen {
            r += pixel.r
            g += pixel.g
            b += pixel.b
        }
        let count = Double(chosen.count)
        r /= count
        g /= count
        b /= count
        let high = max(r, g, b), low = min(r, g, b), spread = high - low
        let lightness = (high + low) / 2
        guard spread > 0.001 else { return Tone(hue: 0, saturation: 0) }
        var hue: Double
        if high == r { hue = (g - b) / spread + (g < b ? 6 : 0) }
        else if high == g { hue = (b - r) / spread + 2 }
        else { hue = (r - g) / spread + 4 }
        return Tone(hue: hue / 6, saturation: spread / (1 - abs(2 * lightness - 1)))
    }
}
