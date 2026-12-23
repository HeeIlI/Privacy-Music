import SwiftUI

/// Settings → Offline music → Free up space. Nothing is chosen for the person, and removing asks first.
struct FreeSpaceView: View {
    @EnvironmentObject private var downloads: Downloads
    @EnvironmentObject private var music: MusicLibrary
    var palette = PhonePalette()
    @State private var groups: [FreeSpace.Group] = []
    @State private var loaded = false
    @State private var chosen = Set<String>()
    @State private var confirming = false
    @State private var toast: String?

    private var picked: [FreeSpace.Group] { groups.filter { chosen.contains($0.id) } }
    private var pickedBytes: Int64 { picked.reduce(0) { $0 + $1.bytes } }

    var body: some View {
        ScrollView {
            VStack(spacing: PD.gap) {
                Button(role: .destructive) { confirming = true } label: {
                    Text(T("Видалити вибране ({0})", sizeText(pickedBytes))).font(.headline)
                        .contentTransition(.numericText()).frame(maxWidth: .infinity)
                }
                .phoneAction(prominent: true)
                .disabled(chosen.isEmpty)
                if groups.isEmpty && loaded {
                    Text(T("Тут поки порожньо")).foregroundStyle(palette.secondaryText).frame(maxWidth: .infinity, minHeight: 88)
                }
                LazyVStack(spacing: PD.tight) {
                    ForEach(groups) { group in row(group) }
                }
            }
            .padding(.horizontal, PD.margin)
            .padding(.vertical, PD.gap)
        }
        .contentMargins(.bottom, PD.section, for: .scrollContent)
        .phoneSurface()
        .navigationTitle(T("Звільнити місце"))
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(T("Видалити вибране ({0})", sizeText(pickedBytes)), isPresented: $confirming,
                            titleVisibility: .visible) {
            Button(T("Видалити"), role: .destructive, action: remove)
        }
        .phoneToast($toast, symbol: "checkmark.circle")
        .task { await load() }
    }

    private func row(_ group: FreeSpace.Group) -> some View {
        let on = chosen.contains(group.id)
        let first = group.songs[0].song
        return Button {
            if on { chosen.remove(group.id) } else { chosen.insert(group.id) }
        } label: {
            HStack(spacing: PD.gap) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(on ? palette.tint : Color.secondary)
                RemoteImage(url: YTParser.resize(first.thumbnail, 240))
                    .frame(width: PD.rowArt, height: PD.rowArt)
                    .clipShape(RoundedRectangle(cornerRadius: PD.rowArtRadius))
                VStack(alignment: .leading, spacing: PD.tight / 2) {
                    Text(group.title ?? first.title).lineLimit(1)
                    Text(note(group)).font(.caption).foregroundStyle(palette.secondaryText).lineLimit(1)
                }
                Spacer(minLength: PD.tight)
                Text(sizeText(group.bytes)).font(.subheadline.monospacedDigit()).lineLimit(1).fixedSize()
                    .foregroundStyle(palette.secondaryText)
            }
            .frame(minHeight: PD.trackRow)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func note(_ group: FreeSpace.Group) -> String {
        let count = group.title == nil ? "" : T("Пісень: {0}", group.songs.count) + " · "
        guard let last = group.lastPlayed else { return count + T("Ще не слухали") }
        let months = max(2, Int(Date().timeIntervalSince(last) / (30 * 86_400)))
        return count + T("Не слухали {0} міс.", months)
    }

    private func load() async {
        let songs = downloads.songs
        let plays = music.plays
        let playlists = downloads.offlinePlaylists.sorted().map { id in
            (id: id, name: id == Downloads.likedID ? T("Вподобані пісні") : music.playlist(id)?.name ?? "",
             songs: Set(Downloads.songs(of: id, in: music).map(\.id)))
        }
        let found = await Task.detached(priority: .userInitiated) {
            func value(_ id: String) -> URLResourceValues? {
                try? Downloads.localFile(id)?.resourceValues(forKeys: [.fileSizeKey, .creationDateKey])
            }
            return FreeSpace.groups(songs: songs, plays: plays, saved: { value($0)?.creationDate },
                                    size: { Int64(value($0)?.fileSize ?? 0) }, playlists: playlists)
        }.value
        groups = found
        chosen.formIntersection(found.map(\.id))
        loaded = true
    }

    private func remove() {
        let removed = downloads.remove(picked.reduce(into: Set<String>()) { $0.formUnion($1.ids) })
        chosen = []
        toast = T("Видалено пісень: {0}", removed)
        Task { await load() }
    }
}
