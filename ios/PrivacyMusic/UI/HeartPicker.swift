import SwiftUI
import UIKit

/// One row of the heart's long-press list. An empty id is Liked songs.
struct HeartChoice: Identifiable, Equatable {
    let id: String
    let name: String
}

/// The heart's list without views, so tests can check it.
enum HeartPickerModel {
    static let delay: Duration = .milliseconds(250)
    /// Movement before the hold opens that makes it neither a tap nor a hold.
    static let slop: CGFloat = 10
    static let recent = 4
    static let width: CGFloat = 300

    /// Liked songs first, then the most recently changed playlists.
    static func choices(_ playlists: [UserPlaylist], liked: String) -> [HeartChoice] {
        [HeartChoice(id: "", name: liked)]
            + playlists.sorted { $0.modified > $1.modified }.prefix(recent).map { HeartChoice(id: $0.id, name: $0.name) }
    }

    /// The row under the finger. Nil between rows or outside the list.
    static func row(at point: CGPoint, in frames: [Int: CGRect]) -> Int? {
        frames.first { $0.value.contains(point) }?.key
    }

    /// The list's top-left corner: on the right margin, above the heart; below it when there is no room; never off screen.
    static func origin(panel: CGSize, heart: CGRect, bounds: CGRect, margin: CGFloat, gap: CGFloat = 8) -> CGPoint {
        let x = max(bounds.minX + margin, bounds.maxX - margin - panel.width)
        let above = heart.minY - gap - panel.height
        if above >= bounds.minY + margin { return CGPoint(x: x, y: above) }
        let below = heart.maxY + gap
        if below + panel.height <= bounds.maxY - margin { return CGPoint(x: x, y: below) }
        return CGPoint(x: x, y: max(bounds.minY + margin, bounds.maxY - margin - panel.height))
    }

    @MainActor static func contains(_ id: String, song: String, music: MusicLibrary) -> Bool {
        id.isEmpty ? music.isLiked(song) : music.inPlaylist(song, id)
    }

    /// Adds the song where it is missing and removes it where it is. True when it was added.
    @MainActor @discardableResult
    static func apply(_ id: String, song: Song, music: MusicLibrary) -> Bool {
        let add = !contains(id, song: song.id, music: music)
        if id.isEmpty { music.setLiked(song, add) } else { music.toggle(song, in: id) }
        return add
    }
}

/// The open list and the note after it. Owned by the full-screen player.
@MainActor final class HeartPicker: ObservableObject {
    struct Session { let song: Song; let choices: [HeartChoice]; let heart: CGRect }
    struct Toast: Equatable {
        let id = UUID()
        let text: String
        let song: Song
        let choice: String
        static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
    }

    @Published private(set) var session: Session?
    /// Index in `session.choices`; `choices.count` is the last row («Усі плейлисти» / «Новий плейлист»).
    @Published private(set) var hovered: Int?
    @Published var toast: Toast?
    /// Rows in the player's space, written by the list as it lays out.
    var rowFrames: [Int: CGRect] = [:]
    private var closedAt = Date.distantPast

    /// The heading's swipe must not act on a finger that was choosing a playlist.
    var busy: Bool { session != nil || Date().timeIntervalSince(closedAt) < 0.4 }

    func open(song: Song, choices: [HeartChoice], heart: CGRect) {
        rowFrames = [:]
        hovered = nil
        toast = nil
        withAnimation(PM.quick) { session = Session(song: song, choices: choices, heart: heart) }
        Haptics.impact(.medium)
    }

    func move(to point: CGPoint) {
        guard session != nil else { return }
        let row = HeartPickerModel.row(at: point, in: rowFrames)
        guard row != hovered else { return }
        hovered = row
        if row != nil, Haptics.on { UISelectionFeedbackGenerator().selectionChanged() }
    }

    func close() {
        guard session != nil else { return }
        closedAt = Date()
        withAnimation(PM.quick) { session = nil; hovered = nil }
    }

    func show(_ text: String, song: Song, choice: String) {
        withAnimation(PM.quick) { toast = Toast(text: text, song: song, choice: choice) }
        UIAccessibility.post(notification: .announcement, argument: text)
    }
}

private struct HeartPickerKey: EnvironmentKey {
    static let defaultValue: HeartPicker? = nil
}

extension EnvironmentValues {
    /// Set only by the full-screen player; elsewhere the heart stays a plain button.
    var heartPicker: HeartPicker? {
        get { self[HeartPickerKey.self] }
        set { self[HeartPickerKey.self] = newValue }
    }
}

/// The glass list over the player. It never takes touches: the finger stays with the heart.
struct HeartPickerPanel: View {
    @ObservedObject var picker: HeartPicker
    var palette = PhonePalette()
    @EnvironmentObject private var music: MusicLibrary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var size = CGSize.zero

    var body: some View {
        GeometryReader { proxy in
            if let session = picker.session {
                let bounds = CGRect(origin: .zero, size: proxy.size)
                let width = min(HeartPickerModel.width, proxy.size.width - 2 * PD.margin)
                let origin = HeartPickerModel.origin(panel: CGSize(width: width, height: size.height),
                                                     heart: session.heart, bounds: bounds, margin: PD.margin)
                ZStack(alignment: .topLeading) {
                    Color.black.opacity(0.28).ignoresSafeArea()
                    list(session)
                        .frame(width: width)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                        .opacity(size == .zero ? 0 : 1)
                        .padding(.leading, origin.x)
                        .padding(.top, origin.y)
                        .transition(reduceMotion ? .opacity
                                    : .scale(scale: 0.85, anchor: .bottomTrailing).combined(with: .opacity))
                }
                .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func list(_ session: HeartPicker.Session) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(T("Додати до")).font(.footnote.weight(.semibold)).textCase(.uppercase)
                .foregroundStyle(.secondary)
                .padding(.horizontal, PD.gap).padding(.top, 10).padding(.bottom, 4)
            ForEach(Array(session.choices.enumerated()), id: \.element.id) { index, choice in
                row(index, name: choice.name,
                    check: HeartPickerModel.contains(choice.id, song: session.song.id, music: music)) {
                    PlaylistCover(playlist: music.playlist(choice.id)
                                  ?? UserPlaylist(id: "", name: choice.name, created: 0, modified: 0))
                }
            }
            Divider().padding(.horizontal, 10).padding(.vertical, 4)
            let empty = music.playlists.isEmpty
            row(session.choices.count, name: empty ? T("Новий плейлист") : T("Усі плейлисти"), check: false) {
                Image(systemName: empty ? "plus" : "ellipsis").font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: PD.rowArtRadius, style: .continuous))
            }
        }
        .padding(PD.tight)
        .phoneGlass(radius: 26)
    }

    private func row<Art: View>(_ index: Int, name: String, check: Bool, @ViewBuilder art: () -> Art) -> some View {
        HStack(spacing: PD.gap) {
            art().frame(width: 38, height: 38)
            Text(name).font(.body).lineLimit(1)
            Spacer(minLength: 0)
            if check {
                Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(palette.tint)
            }
        }
        .padding(.horizontal, 10)
        .frame(minHeight: PD.hit + 8)
        .background {
            if picker.hovered == index {
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.16))
            }
        }
        .animation(PM.quick, value: picker.hovered)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("player")) } action: { picker.rowFrames[index] = $0 }
    }
}

/// «Додано в «X»» with «Скасувати», at the top of the player.
struct HeartToastView: View {
    @ObservedObject var picker: HeartPicker
    var palette = PhonePalette()
    @EnvironmentObject private var music: MusicLibrary

    var body: some View {
        if let toast = picker.toast {
            HStack(spacing: PD.tight) {
                Text(toast.text).font(.body).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Button(T("Скасувати")) {
                    HeartPickerModel.apply(toast.choice, song: toast.song, music: music)
                    withAnimation(PM.quick) { picker.toast = nil }
                }
                .font(.body.weight(.semibold))
                .foregroundStyle(palette.tint)
                .frame(minHeight: PD.hit)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 56)
            .phoneGlass(radius: 28)
            .padding(.horizontal, PD.playerMargin)
            .padding(.top, PD.tight)
            .transition(.move(edge: .top).combined(with: .opacity))
            .task(id: toast.id) {
                try? await Task.sleep(for: UIAccessibility.isVoiceOverRunning ? .seconds(6) : .seconds(3))
                if !Task.isCancelled, picker.toast?.id == toast.id { withAnimation(PM.quick) { picker.toast = nil } }
            }
        }
    }
}
