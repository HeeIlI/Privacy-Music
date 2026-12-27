import SwiftUI

/// Several performers can arrive as one label ("The Weeknd, Future").
enum ArtistCandidates {
    static func split(_ label: String) -> [String] {
        label.replacingOccurrences(of: #"\s*,\s*|\s+(&|x|feat\.|ft\.|і)\s+"#, with: "\n",
                                   options: [.regularExpression, .caseInsensitive])
            .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// The whole label first, so "Tyler, The Creator" stays one name; only then each part on its own.
    static func resolve(_ label: String, search: @escaping (String) async -> [ArtistItem]) async -> [TasteArtist] {
        func match(_ name: String) async -> TasteArtist? {
            let key = ArtistName.key(name)
            return await search(name).first { ArtistName.key($0.name) == key }
                .map { TasteArtist(name: $0.name, browseID: $0.browseId, thumbnail: $0.thumbnail) }
        }
        if let whole = await match(label) { return [whole] }
        let parts = split(label)
        guard parts.count > 1 else { return [TasteArtist(name: label, browseID: nil)] }
        var people: [TasteArtist] = []
        for part in parts { people.append(await match(part) ?? TasteArtist(name: part, browseID: nil)) }
        return people
    }
}

/// Capture the tapped track rather than consulting the live queue after an async lookup.
struct PlayerCredit: Identifiable {
    enum Kind { case artist, album }
    let kind: Kind
    let name: String
    let channel: String?
    let track: Track
    /// Every performer with its own channel, when the song says who they are.
    let refs: [NameRef]
    var id: String { track.id + (kind == .artist ? ":artist" : ":album") }
    var artist: TasteArtist { TasteArtist(name: name, browseID: channel) }
    var people: [TasteArtist] {
        guard kind == .artist, refs.count > 1 else { return [artist] }
        return refs.map { TasteArtist(name: $0.name, browseID: $0.id) }
    }

    init?(_ kind: Kind, track: Track, credits: Song? = nil, fallbackArtist: String? = nil) {
        let source = credits?.id == track.videoId ? credits : nil
        let performers = kind == .artist ? (track.artists?.isEmpty == false ? track.artists! : source?.artists ?? []) : []
        let ref = kind == .artist ? performers.first : source?.album
        let label = kind == .artist ? track.artist : track.album
        let storedID = kind == .artist ? track.artistID : track.albumID
        let cleaned = label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let candidate = ref?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let joined = kind == .artist && performers.map(\.name).joined(separator: ", ") == cleaned
        let same = ArtistName.key(candidate) == ArtistName.key(cleaned)
        if !candidate.isEmpty && (cleaned.isEmpty || same || joined) {
            name = candidate
            channel = ref?.id ?? storedID
        } else {
            let fallback = kind == .artist ? fallbackArtist?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
            name = cleaned.isEmpty ? (fallback ?? "") : cleaned
            channel = storedID
        }
        guard !name.isEmpty else { return nil }
        self.kind = kind
        self.track = track
        refs = performers
    }

    func useLocal(offline: Bool) -> Bool { offline || !track.isRemote }

    func matches(_ item: Track) -> Bool {
        if let channel, let other = kind == .album ? item.albumID : item.artistID { return other == channel }
        if kind == .album && item.artist?.lowercased() != track.artist?.lowercased() { return false }
        let label = kind == .artist ? item.artist : item.album
        return label.map { ArtistName.key($0) == ArtistName.key(name) } ?? false
    }
}

/// Present above the player so dismissal returns to the same panel and playback is untouched.
extension PlayerCredit: Hashable {
    static func == (a: PlayerCredit, b: PlayerCredit) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// An album or artist asked for in the player opens as a page of the open tab, not as a sheet over the player
/// (F39, bug 6). Only where there is nothing to choose first; the choice and local lists stay in a sheet.
@MainActor
final class PlayerRouter: ObservableObject {
    static let shared = PlayerRouter()
    @Published var credit: PlayerCredit?
    /// Only the paging tabs take the page: not the tablet layout, not iOS 17, not Classic navigation before iOS 26.
    private var available: Bool {
        guard #available(iOS 18.0, *) else { return false }
        guard UIDevice.current.userInterfaceIdiom == .phone else { return false }
        if #available(iOS 26.0, *) { return true }
        return !UserDefaults.standard.bool(forKey: "phone.classicTabs")
    }

    func takes(_ credit: PlayerCredit, offline: Bool) -> Bool {
        available && !credit.useLocal(offline: offline)
            && (credit.kind == .artist ? credit.refs.count <= 1 && ArtistCandidates.split(credit.name).count <= 1
                                       : credit.channel != nil)
    }
}

struct PlayerCreditPage: View {
    let credit: PlayerCredit
    /// Inside a tab's own stack: no stack of its own and no close button.
    var pushed = false
    @AppStorage("phone.offline") private var offline = false
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var downloads: Downloads
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @State private var resolved: PlayerCredit?
    @State private var checked = false
    @State private var found: [TasteArtist] = []
    @State private var chosen: TasteArtist?
    private var needsCredit: Bool {
        credit.kind == .artist ? credit.refs.isEmpty && ArtistCandidates.split(credit.name).count > 1
            : credit.channel == nil
    }
    private var people: [TasteArtist] { found.isEmpty ? (resolved ?? credit).people : found }
    private var choosing: Bool {
        credit.kind == .artist && !credit.useLocal(offline: offline) && (checked || !needsCredit)
            && people.count > 1 && chosen == nil
    }

    var body: some View {
        // The choice between several artists is a small sheet; a page is a whole one.
        Group {
            if choosing { chooser } else if pushed { content } else { page }
        }
        .task(id: offline) {
            // A joined label is split only after the whole of it was not found (e.g. Tyler, The Creator).
            guard !credit.useLocal(offline: offline), needsCredit, !checked,
                  let id = credit.track.videoId else { return }
            let entry = try? await YTMusic.shared.songs(ids: [id]).first
            guard !Task.isCancelled else { return }
            resolved = PlayerCredit(credit.kind, track: credit.track, credits: entry)
            if credit.kind == .artist, (resolved ?? credit).refs.isEmpty {
                found = await ArtistCandidates.resolve(credit.name) { name in
                    let shelves = (try? await YTMusic.shared.search(name)) ?? []
                    return shelves.flatMap(\.items).compactMap { item -> ArtistItem? in
                        if case .artist(let artist) = item { return artist }
                        return nil
                    }
                }
            }
            guard !Task.isCancelled else { return }
            Diag.log("artistOpen", ["candidates": "\(people.count)", "path": found.isEmpty ? "id" : "name"])
            checked = true
        }
        .sheet(item: $music.addToPlaylist) { pick in AddToPlaylistSheet(songs: pick.songs) }
    }

    private var page: some View {
        NavigationStack {
            // The whole sheet, also while the page is still coming: the backdrop is as large as the content.
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .phoneSurface()
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { SheetCloseButton { dismiss() } }
                }
                .musicDestinations()
        }
    }

    private var content: some View {
        Group {
                if credit.useLocal(offline: offline) {
                    localTracks
                } else if !checked && needsCredit {
                    PhoneLoading(delay: 0).transition(.phoneFade)
                } else if credit.kind == .artist {
                    let artist = chosen ?? people[0]
                    BrowsePageView(browseId: artist.browseID ?? "", expectedArtist: artist)
                } else if let album = (resolved ?? credit).channel {
                    BrowsePageView(browseId: album, openingHeader: PageHeader(title: credit.name,
                        subtitle: credit.track.artist ?? "", thumbnail: credit.track.thumbnail, kind: .album))
                } else {
                    localTracks
                }
        }
    }

    private var chooser: some View {
        PhoneCompactSheet(title: T("До виконавця")) {
            VStack(spacing: 0) {
                ForEach(people) { person in
                    Button { chosen = person } label: {
                        HStack(spacing: PD.gap) {
                            TastePortrait(artist: person).frame(width: PD.hit, height: PD.hit)
                            Text(person.shownName).font(.body.weight(.semibold)).lineLimit(1)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary).accessibilityHidden(true)
                        }
                        .padding(.horizontal, PD.gap)
                        .frame(minHeight: 64).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(PhoneCardFill(radius: PD.cardRadius))
        }
    }

    private var localTracks: some View {
        var tracks = library.tracks.filter(credit.matches)
        tracks += downloads.songs.map(\.track).filter(credit.matches)
        if !tracks.contains(where: { $0.id == credit.track.id }) { tracks.insert(credit.track, at: 0) }
        let items = tracks
        return List {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, track in
                Button {
                    player.play(items, startAt: index)
                    dismiss()
                } label: { TrackRow(track: track, isCurrent: player.current?.id == track.id) }
                .buttonStyle(.plain)
            }.phoneRows()
        }.navigationTitle(credit.name)
    }
}
