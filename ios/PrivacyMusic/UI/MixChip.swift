import SwiftUI

/// The transition between two songs, as Spotify Mix draws it: a thin line down the cover column and a glass
/// pill on it. One view for the queue and the panel.
struct MixChip: View {
    enum Kind { case ready, auto, album, warn }
    let text: String
    let kind: Kind
    var note: String? = nil
    /// Whether a tap opens something: without, no chevron and no button for VoiceOver.
    var opens = true
    var action: () -> Void
    var palette = PhonePalette()

    var body: some View {
        // The whole row is the button: a tap in its middle, past the pill, is a tap on the transition too.
        Button(action: action) {
            HStack(spacing: PD.tight + 2) {
                Capsule().fill(Color.primary.opacity(0.16)).frame(width: 2).padding(.leading, PD.rowArt / 2 - 1)
                    .accessibilityHidden(true)
                HStack(spacing: 6) {
                    Image(systemName: symbol).font(.footnote.weight(.semibold))
                    Text(text).font(PT.tile).lineLimit(1)
                    if opens { Image(systemName: "chevron.forward").font(.caption2.weight(.bold)).opacity(0.7) }
                }
                .padding(.horizontal, 12).frame(minHeight: 32)
                .foregroundStyle(ink)
                .background(Capsule().fill(fill))
                .overlay(Capsule().strokeBorder(edge))
                .frame(minHeight: PD.hit)              // the touch area
                if let note {
                    Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(T("Перехід") + ", " + text + (note.map { ", " + $0 } ?? ""))
        .accessibilityAddTraits(opens ? .isButton : [])
        .accessibilityAction { action() }
        .accessibilityIdentifier("mix.chip")
    }

    private var ink: Color {
        switch kind {
        case .warn: return .orange
        case .ready: return palette.tint
        case .auto, .album: return .primary
        }
    }

    private var fill: Color {
        switch kind {
        case .warn: return Color.orange.opacity(0.14)
        case .ready: return palette.tint.opacity(0.18)
        case .auto, .album: return Color.primary.opacity(0.06)
        }
    }

    private var edge: Color {
        switch kind {
        case .warn: return Color.orange.opacity(0.5)
        case .ready: return palette.tint.opacity(0.55)
        case .auto, .album: return Color.primary.opacity(0.12)
        }
    }

    private var symbol: String {
        switch kind {
        case .ready: return "waveform.path"
        case .auto: return "sparkle"
        case .album: return "link"
        case .warn: return "exclamationmark.triangle.fill"
        }
    }
}

extension MixStatus {
    var chipKind: MixChip.Kind {
        switch self {
        case .ready: return .ready
        case .album: return .album
        case .blocked: return .warn
        case .off, .pending, .later, .plain: return .auto
        }
    }
}

/// The chip of the coming pair, as the queue and the panel both show it: a planned mix counts down to its start.
struct MixNextChip: View {
    @EnvironmentObject private var player: PlayerController
    var opens = true
    var action: () -> Void

    var body: some View {
        let status = player.mixStatus
        if case .ready = status {
            // The position is not published on the phone: once a second, and only while there is a time to show.
            TimelineView(.periodic(from: .now, by: 1)) { _ in chip(status) }
        } else {
            chip(status)
        }
    }

    private func chip(_ status: MixStatus) -> some View {
        MixChip(text: status.chip, kind: status.chipKind, note: note(status), opens: opens, action: action)
    }

    private func note(_ status: MixStatus) -> String? {
        switch status {
        case .ready: return player.mixCountdown.map { T("за {0}", $0) }
        case .blocked(let reason): return reason.text
        default: return nil
        }
    }
}

extension PlayerController {
    /// Time left to the planned mix, as «1:12».
    var mixCountdown: String? {
        mixNext.map { formatTime(max(0, ($0.aFrom ?? $0.plan.aStart) - position).rounded()) }
    }
}
