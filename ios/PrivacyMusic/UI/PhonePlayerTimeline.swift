import SwiftUI
import UIKit

/// Scrubbing numbers (TL2), apart from the view so they can be tested.
enum ScrubModel {
    /// A movement shorter than this is a tap.
    static let slop: CGFloat = 6

    /// Relative dragging: nothing jumps under the finger at the touch itself.
    static func dragged(from start: Double, by dx: CGFloat, width: CGFloat, duration: Double) -> Double {
        clamp(start + Double(dx / max(1, width)) * duration, duration)
    }

    static func tapped(_ x: CGFloat, width: CGFloat, duration: Double) -> Double {
        clamp(Double(x / max(1, width)) * duration, duration)
    }

    static func clamp(_ value: Double, _ duration: Double) -> Double { min(max(0, duration), max(0, value)) }
}

struct PhonePlayerTimeline: View {
    @EnvironmentObject private var player: PlayerController
    @ObservedObject var clock: PlaybackClock
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private struct Drag: Equatable {
        let start: Double
        var value: Double
        var moved = false
        var atEdge = false
        let began = Date()
    }
    @State private var drag: Drag?
    @GestureState private var touching = false
    /// No sound for more than two seconds: the track breathes instead of a spinner (BR2).
    @State private var quiet = false
    static let quietWait: Duration = .seconds(2)

    var body: some View {
        let _ = Diag.count("timeline.body")
        let duration = max(0, player.duration)
        let position = ScrubModel.clamp(drag?.value ?? clock.position, duration)
        VStack(spacing: 6) { // optical: the times belong to the bar
            GeometryReader { proxy in
                let width = max(1, proxy.size.width)
                let fraction = CGFloat(position / max(duration, 0.001))
                let held = drag != nil
                ZStack(alignment: .leading) {
                    track
                    Rectangle().fill(.primary.opacity(0.32))
                        .scaleEffect(x: CGFloat(min(1, max(0, clock.buffered / max(duration, 0.001)))), y: 1, anchor: .leading)
                    Rectangle().fill(.primary).scaleEffect(x: fraction, y: 1, anchor: .leading)
                }
                .frame(width: width, height: held && !reduceMotion ? 14 : 6)
                .clipShape(Capsule())
                .animation(reduceMotion ? nil : PM.standard, value: held)
                .frame(width: width, height: PD.hit)
                .contentShape(Rectangle())
                .gesture(gesture(width: width, duration: duration))
            }
            // A 44-point touch area around a 6-point bar.
            .frame(height: PD.hit)
            .padding(.vertical, -(PD.hit - 6) / 2)
            .zIndex(1)
            HStack {
                Text(formatTime(position))
                Spacer()
                Text("−" + formatTime(duration - position))
            }.font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.72)
        }
        .onChange(of: touching) { _, down in if !down { drag = nil } }
        .task(id: player.isBuffering) {
            quiet = false
            guard player.isBuffering else { return }
            try? await Task.sleep(for: Self.quietWait)
            if !Task.isCancelled { quiet = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("player.timeline")
        .accessibilityLabel(T("Позиція"))
        .accessibilityValue(formatTime(position) + " / " + formatTime(duration) + (player.isBuffering ? ", " + T("Буферизація…") : ""))
        .accessibilityAdjustableAction { direction in
            guard duration > 0 else { return }
            player.seek(to: ScrubModel.clamp(position + (direction == .increment ? 10 : -10), duration))
        }
    }

    @ViewBuilder private var track: some View {
        if quiet && !reduceMotion {
            Rectangle().fill(.primary)
                .phaseAnimator([0.22, 0.38]) { view, level in view.opacity(level) } animation: { _ in PM.pulse }
        } else {
            Rectangle().fill(.primary).opacity(quiet ? 0.30 : 0.22)
        }
    }

    private func gesture(width: CGFloat, duration: Double) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { value in
                guard duration > 0 else { return }
                if drag == nil {
                    drag = Drag(start: clock.position, value: clock.position)
                    Haptics.impact(.light)
                }
                guard var next = drag else { return }
                if abs(value.translation.width) > ScrubModel.slop { next.moved = true }
                if next.moved {
                    next.value = ScrubModel.dragged(from: next.start, by: value.translation.width, width: width, duration: duration)
                    let edge = next.value <= 0 || next.value >= duration
                    if edge && !next.atEdge { Haptics.impact(.rigid) }
                    next.atEdge = edge
                }
                drag = next
            }
            .onEnded { value in
                defer { drag = nil }
                guard duration > 0, let drag else { return }
                if drag.moved {
                    player.seek(to: drag.value)
                } else if Date().timeIntervalSince(drag.began) < 0.25 {
                    // `seek` writes the clock at once, so nothing jumps back while the sound catches up.
                    player.seek(to: ScrubModel.tapped(value.location.x, width: width, duration: duration))
                }
            }
    }
}

/// What stands in a closed player: the same size as the timeline, and it observes nothing.
struct PhonePlayerStillTimeline: View {
    let position: Double
    let duration: Double

    var body: some View {
        let length = max(0, duration)
        let at = ScrubModel.clamp(position, length)
        VStack(spacing: 6) {
            Color.clear.frame(height: PD.hit).padding(.vertical, -(PD.hit - 6) / 2)
            HStack {
                Text(formatTime(at))
                Spacer()
                Text("−" + formatTime(length - at))
            }.font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.72)
        }
        .accessibilityHidden(true)
    }
}
