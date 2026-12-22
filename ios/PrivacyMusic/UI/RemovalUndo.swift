import SwiftUI

/// The identity of a playlist row: the song and which copy of it this is, so that removing one row does not
/// rename all the rows below it (imports can bring the same song twice).
struct PlaylistRow: Identifiable, Hashable {
    struct ID: Hashable {
        let song: String
        let occurrence: Int
    }
    let id: ID
    let song: Song

    static func rows(_ songs: [Song]) -> [PlaylistRow] {
        var seen: [String: Int] = [:]
        return songs.map { song in
            let occurrence = seen[song.id, default: 0]
            seen[song.id] = occurrence + 1
            return PlaylistRow(id: ID(song: song.id, occurrence: occurrence), song: song)
        }
    }

    /// Where the row stands in the list it was made from.
    static func index(of id: ID, in songs: [Song]) -> Int? {
        var occurrence = 0
        for (index, song) in songs.enumerated() where song.id == id.song {
            if occurrence == id.occurrence { return index }
            occurrence += 1
        }
        return nil
    }
}

/// Songs taken out of a list, newest last; undone from the newest, each returns to its own place.
struct RemovalStack {
    struct Entry: Equatable {
        let song: Song
        let index: Int
        var likedAt: Int64? = nil
    }
    private(set) var entries: [Entry] = []
    var count: Int { entries.count }

    mutating func push(_ song: Song, at index: Int, likedAt: Int64? = nil) {
        entries.append(Entry(song: song, index: index, likedAt: likedAt))
    }

    /// Everything in the order it has to be put back.
    mutating func popAll() -> [Entry] {
        defer { entries = [] }
        return entries.reversed()
    }

    mutating func clear() { entries = [] }

    static func restore(_ entries: [Entry], into songs: inout [Song]) {
        for entry in entries { songs.insert(entry.song, at: min(entry.index, songs.count)) }
    }
}

private struct UndoBar: ViewModifier {
    /// How many removals the bar stands for; it closes five seconds after the last one.
    let count: Int
    let undo: () -> Void
    let expired: () -> Void
    var palette = PhonePalette()

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom) {
                if count > 0 {
                    HStack(spacing: PD.gap) {
                        Text(count == 1 ? T("Прибрано") : T("Прибрано") + " · \(count)").font(.subheadline)
                        Button(T("Повернути")) { withAnimation(PM.standard) { undo() } }
                            .font(.subheadline.bold()).foregroundStyle(palette.tint).frame(minHeight: PD.hit)
                    }
                    .padding(.horizontal, PD.margin)
                    .background { PhoneBacking().clipShape(Capsule()) }
                    .padding(.bottom, PD.tight)
                    .transition(.phoneFade)
                }
            }
            .animation(PM.standard, value: count)
            .task(id: count) {
                guard count > 0 else { return }
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled { expired() }
            }
    }
}

extension View {
    func undoBar(count: Int, undo: @escaping () -> Void, expired: @escaping () -> Void) -> some View {
        modifier(UndoBar(count: count, undo: undo, expired: expired))
    }

    /// The one swipe that takes a row away: a full swipe does it, as in Telegram's archive.
    func swipeToRemove(_ title: String, remove: @escaping () -> Void) -> some View {
        swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive, action: remove) { Label(title, systemImage: "minus.circle.fill") }
        }
    }
}
