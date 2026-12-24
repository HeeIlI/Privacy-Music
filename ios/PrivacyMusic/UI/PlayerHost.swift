import SwiftUI

/// The phone's full-screen player as a layer over the app, not a system cover (0.7.3, B5.B): the mini player
/// grows into it, the cover flies from its place, and a finger can lead it both ways.
///
/// `progress` is 0 at the mini player and 1 full screen. Only small views and animatable modifiers read it, so
/// a frame of the movement does not rebuild the player.
@MainActor @Observable final class PlayerTransition {
    var progress: CGFloat = 0
    /// The player is in the tree.
    private(set) var mounted = false
    /// The player is open or on its way there.
    private(set) var shown = false
    /// Between the two ends: the flying cover stands in for the large one.
    private(set) var moving = false
    /// Where the mini player and its cover are on the screen.
    var miniFrame = CGRect.zero
    var miniCover = CGRect.zero
    /// Closing from the fully open player (the button, not a finger half-way down): the controls then stay until
    /// the player has nearly landed. With the thresholds of the opening they were gone in the first two frames.
    private(set) var closingFromTop = false
    /// Reduce Motion: a plain fade.
    @ObservationIgnored var still = false
    @ObservationIgnored private var token = 0

    private var spring: Animation {
        still ? .easeOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.86).speed(PM.rate)
    }

    func open() {
        token += 1
        let current = token
        mounted = true
        shown = true
        closingFromTop = false
        moving = !still
        // One frame later: the player is built and measured before it starts to move.
        DispatchQueue.main.async { self.run(to: 1, current) }
    }

    func close() {
        guard mounted else { return }
        token += 1
        let current = token
        shown = false
        closingFromTop = progress > 0.95
        // Only from the still, open player: under a finger the tabs are drawn already, and waiting froze it.
        let hidden = !moving && progress >= 1
        moving = !still
        // Two frames first: the tabs under the open player are not drawn (RootView), and moving at once showed a
        // half-empty page without the mini player and the bar.
        Task { @MainActor in
            if hidden { await TwoFrames.wait() }
            self.run(to: 0, current)
        }
    }

    /// A finger holds the player at `value`.
    func drag(to value: CGFloat) {
        token += 1
        mounted = true
        shown = true
        closingFromTop = false
        if !moving { moving = !still }
        withAnimation(.interactiveSpring(response: 0.15, dampingFraction: 0.86)) {
            progress = min(1, max(0, value))
        }
    }

    private func run(to target: CGFloat, _ current: Int) {
        guard current == token else { return }
        withAnimation(spring, completionCriteria: .logicallyComplete) {
            progress = target
        } completion: {
            guard current == self.token else { return }
            self.moving = false
        }
    }

    /// Closed, but still built: opening it again does not build it under the finger. It loads nothing then.
    var closed: Bool { !shown && !moving }

    /// Only for the background and a memory warning.
    func release() {
        if !shown && !moving { mounted = false }
    }
}

/// Resumes after two screen refreshes: a sleep by the clock did not say that a frame had been drawn.
@MainActor private final class TwoFrames: NSObject {
    private var left = 2
    private var done: CheckedContinuation<Void, Never>?

    static func wait() async {
        let frames = TwoFrames()
        await withCheckedContinuation { continuation in
            frames.done = continuation
            CADisplayLink(target: frames, selector: #selector(tick)).add(to: .main, forMode: .common)
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        left -= 1
        guard left <= 0 else { return }
        link.invalidate()
        done?.resume()
        done = nil
    }
}

private struct PlayerCloseKey: EnvironmentKey {
    static let defaultValue: (@MainActor () -> Void)? = nil
}

extension EnvironmentValues {
    /// Set inside `PlayerHost`, where there is no system cover for `dismiss` to close.
    var playerClose: (@MainActor () -> Void)? {
        get { self[PlayerCloseKey.self] }
        set { self[PlayerCloseKey.self] = newValue }
    }
}

/// The layer itself: the dimmed page, and the player cut to the shape that grows out of the mini player.
struct PlayerHost<Content: View>: View {
    let model: PlayerTransition
    @ViewBuilder let content: () -> Content
    /// The whole screen and the player's own frame on it: the clip reaches past the safe area.
    @State private var screen = CGRect.zero
    @State private var area = CGRect.zero

    var body: some View {
        if model.mounted {
            ZStack {
                Color.black.opacity(0.35 * model.progress)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { screen = $0 }
                content()
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { area = $0 }
                    .modifier(PlayerGrowth(progress: model.progress, from: model.miniFrame, screen: screen,
                                           area: area, still: model.still))
                    .accessibilityAddTraits(.isModal)
            }
            .allowsHitTesting(model.shown)
            .accessibilityHidden(!model.shown)
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                model.release()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
                model.release()
            }
        }
    }
}

private struct PlayerGrowth: ViewModifier, Animatable {
    var progress: CGFloat
    let from: CGRect
    let screen: CGRect
    let area: CGRect
    let still: Bool

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            // A clip by a path, not a mask: a mask drew the whole player off screen with every frame.
            .clipShape(PlayerShape(progress: still ? 1 : progress, from: from, screen: screen, area: area))
            .opacity(still ? progress : min(1, max(0, progress / 0.12)))
    }
}

/// From the mini player's capsule to the whole screen. `clipShape` hands the shape the player's own frame, so the
/// screen and the mini player, known in screen coordinates, are moved into it; the path may reach outside.
private struct PlayerShape: Shape {
    var progress: CGFloat
    let from: CGRect
    let screen: CGRect
    let area: CGRect

    func path(in rect: CGRect) -> Path {
        let t = min(1, max(0, progress))
        let measured = screen.width > 0 && area.width > 0
        // Not measured yet: nothing on the way (not a flash of the whole player), far past every edge at the end.
        if !measured && t < 1 { return Path() }
        let full = measured ? screen.offsetBy(dx: -area.minX, dy: -area.minY) : rect.insetBy(dx: -200, dy: -200)
        guard t < 1, from.width > 0 else { return Path(full) }
        let mini = from.offsetBy(dx: -area.minX, dy: -area.minY)
        let frame = CGRect(x: mini.minX + (full.minX - mini.minX) * t,
                           y: mini.minY + (full.minY - mini.minY) * t,
                           width: mini.width + (full.width - mini.width) * t,
                           height: mini.height + (full.height - mini.height) * t)
        let start = from.height / 2
        let radius = start + (44 - start) * t // the capsule's corner to the screen's
        return Path(roundedRect: frame, cornerRadius: radius, style: .continuous)
    }
}

/// A row of the large player comes in over the second half of the movement, rising a little.
struct PlayerReveal: ViewModifier {
    @Environment(PlayerTransition.self) private var model: PlayerTransition?
    let start: CGFloat

    func body(content: Content) -> some View {
        content.modifier(RevealEffect(progress: model?.progress ?? 1,
                                      start: model?.closingFromTop == true ? start * 0.3 : start))
    }
}

private struct RevealEffect: ViewModifier, Animatable {
    var progress: CGFloat
    let start: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let shown = min(1, max(0, (progress - start) / (1 - start)))
        content.opacity(shown).offset(y: 12 * (1 - shown))
    }
}
