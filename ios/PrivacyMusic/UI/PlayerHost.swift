import SwiftUI

/// The phone's full-screen player as a layer over the app, not a system cover (0.7.3, B5.B): the mini player
/// grows into it, the cover flies from its place, and a finger can lead it both ways.
///
/// `progress` is 0 at the mini player and 1 full screen. Only small views and animatable modifiers read it, so
/// a frame of the movement does not rebuild the player.
@MainActor @Observable final class PlayerTransition {
    private(set) var progress: CGFloat = 0
    var mounted: Bool { shown || moving }
    private(set) var shown = false
    private(set) var moving = false
    var miniFrame = CGRect.zero
    var miniCover = CGRect.zero
    var coverReady = false
    var miniTitle = CGRect.zero
    var miniPlay = CGRect.zero
    var miniNext = CGRect.zero
    var miniPrevious = CGRect.zero
    var still = false

    @ObservationIgnored private var link: CADisplayLink?
    /// 0 until the first tick: the clock starts with the movement, not with the tap.
    @ObservationIgnored private var start: CFTimeInterval = 0
    /// The player was just mounted: its first frame is drawn at the starting point, before any time passes.
    @ObservationIgnored private var building = false
    @ObservationIgnored private var seconds: CFTimeInterval = 0
    @ObservationIgnored private var from: CGFloat = 0
    @ObservationIgnored private var tangent: CGFloat = 0
    @ObservationIgnored private var grip: CGFloat?
    @ObservationIgnored private var distance: CGFloat = 1

    var pendingCredit: PlayerCredit?
    func open() { pendingCredit = nil; settle(true) }
    func close() { settle(false) }

    // A new gesture takes over the visible position, never the old target.
    func drag(by dy: CGFloat) {
        if grip == nil {
            stop()
            grip = progress
            // No measured mini player yet: a point of the finger must not be the whole way.
            distance = miniFrame.isEmpty ? UIScreen.main.bounds.height * 0.8 : max(1, miniFrame.minY)
            moving = true
            Diag.count("player.drag")
        }
        progress = min(1, max(0, (grip ?? progress) - dy / distance))
    }

    static func opens(progress: CGFloat, velocity: CGFloat, opening: Bool) -> Bool {
        if abs(velocity) > 500 { return velocity < 0 }
        return opening ? progress > 0.30 && velocity < 200 : progress >= 0.75 || velocity <= -200
    }

    func endDrag(velocity: CGFloat) {
        guard grip != nil else { return }
        settle(Self.opens(progress: progress, velocity: velocity, opening: !shown), velocity: -velocity / distance)
    }

    func cancelDrag() {
        if grip != nil { settle(shown) }
    }

    private func settle(_ open: Bool, velocity: CGFloat = 0) {
        if grip == nil && shown == open && (link != nil || !moving) { return }
        stop()
        let wasMounted = mounted
        grip = nil
        from = progress
        let delta = (open ? CGFloat(1) : 0) - from
        moving = delta != 0
        shown = open
        if !mounted { coverReady = false }
        Diag.count(open ? "player.open" : "player.close")
        guard moving else { return }
        seconds = still ? 0.2 : PM.playerTime * sqrt(Double(abs(delta))) / PM.rate
        tangent = still ? 2 : velocity * CGFloat(seconds) / delta
        start = 0
        building = !wasMounted
        let clock = CADisplayLink(target: PlayerTick(self), selector: #selector(PlayerTick.tick(_:)))
        link = clock
        clock.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        clock.add(to: .main, forMode: .common)
    }

    fileprivate func advance(_ clock: CADisplayLink) {
        guard clock === link else { return }
        tick(target: clock.targetTimestamp, duration: clock.duration)
    }

    /// One frame of the movement; apart from `advance` so that a test can give the times.
    func tick(target time: CFTimeInterval, duration: CFTimeInterval) {
        guard moving, grip == nil else { return }
        if building { building = false; return }
        if start == 0 { start = time - duration }
        let t = CGFloat((time - start) / seconds)
        let target: CGFloat = shown ? 1 : 0
        if t >= 1 {
            stop()
            progress = target
            moving = false
            if !shown { coverReady = false }
        } else {
            progress = from + (target - from) * PM.flight(t, tangent: tangent)
        }
    }

    private func stop() {
        link?.invalidate()
        link = nil
    }
}

@MainActor private final class PlayerTick: NSObject {
    weak var owner: PlayerTransition?
    init(_ owner: PlayerTransition) { self.owner = owner }
    @objc func tick(_ link: CADisplayLink) {
        guard let owner else { link.invalidate(); return }
        owner.advance(link)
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
    var body: some View {
        if model.mounted {
            ZStack {
                PlayerDim(model: model)
                content()
                    .modifier(PlayerGrowth(model: model))
                    .accessibilityAddTraits(.isModal)
            }
            .transition(.identity)
            .allowsHitTesting(model.shown)
            .accessibilityHidden(!model.shown)
        }
    }
}

private struct PlayerDim: View {
    let model: PlayerTransition
    var body: some View {
        Color.black.opacity(0.35 * model.progress).ignoresSafeArea().contentShape(Rectangle())
    }
}

private struct PlayerGrowth: ViewModifier {
    let model: PlayerTransition

    func body(content: Content) -> some View {
        // Only Reduce Motion fades the entire screen. Keep the real safe-area mask:
        // a clip on the column cuts off its backdrop at the status and home bars.
        content.mask { PlayerWindow(model: model).ignoresSafeArea() }
            .opacity(model.still || model.miniFrame.isEmpty ? model.progress : 1)
    }
}

/// The mask alone observes the moving edge. Keep global and mask coordinates distinct.
private struct PlayerWindow: View {
    let model: PlayerTransition
    var body: some View {
        GeometryReader { proxy in
            let origin = proxy.frame(in: .global).origin
            let mini = model.miniFrame.offsetBy(dx: -origin.x, dy: -origin.y)
            PlayerShape(progress: model.still ? 1 : model.progress, from: mini)
        }
    }
}

struct PlayerShape: Shape {
    let progress: CGFloat
    let from: CGRect

    func frame(in rect: CGRect) -> CGRect {
        let t = min(1, max(0, progress))
        guard t < 1, !from.isEmpty else { return rect }
        return CGRect(x: from.minX + (rect.minX - from.minX) * t,
                      y: from.minY + (rect.minY - from.minY) * t,
                      width: from.width + (rect.width - from.width) * t,
                      height: from.height + (rect.height - from.height) * t)
    }

    func path(in rect: CGRect) -> Path {
        guard progress < 1, !from.isEmpty else { return Path(rect) }
        let radius = from.height / 2 + (44 - from.height / 2) * max(0, progress)
        return Path(roundedRect: frame(in: rect), cornerRadius: radius, style: .continuous)
    }
}

/// Crossfade only the backing with the real accessory. The carried artwork stays opaque.
struct PlayerBacking: ViewModifier {
    @Environment(PlayerTransition.self) private var model: PlayerTransition?
    func body(content: Content) -> some View {
        let t = model?.still == true ? 1 : model?.progress ?? 1
        content.opacity(min(1, t / 0.16))
    }
}

/// Secondary controls follow one reveal in either direction. The primary controls
/// instead travel all the way to their measured mini-player positions.
struct PlayerReveal: ViewModifier {
    @Environment(PlayerTransition.self) private var model: PlayerTransition?

    func body(content: Content) -> some View {
        let t = model?.still == true ? 1 : model?.progress ?? 1
        let y = model?.miniFrame.midY ?? 0
        content.visualEffect { view, proxy in
            let dy = y - proxy.frame(in: .global).midY
            return view.scaleEffect(t).offset(y: dy * (1 - t))
                .opacity(Double(min(1, max(0, (t - 0.72) / 0.28))))
        }
    }
}

enum PlayerPart: Sendable { case title, play, next, previous }

struct PlayerMatch: ViewModifier {
    @Environment(PlayerTransition.self) private var model: PlayerTransition?
    let part: PlayerPart

    private var source: CGRect {
        switch part {
        case .title: return model?.miniTitle ?? .zero
        case .play: return model?.miniPlay ?? .zero
        case .next: return model?.miniNext ?? .zero
        case .previous: return model?.miniPrevious ?? .zero
        }
    }

    func body(content: Content) -> some View {
        let mini = source
        let t = model?.still == true ? 1 : model?.progress ?? 1
        let title = part == .title
        let fraction = 1 - PM.controlTravel(t)
        let horizontal = title ? 1 - PM.titleTravel(t) : fraction
        let midY = mini.isEmpty ? model?.miniFrame.midY ?? 0 : mini.midY
        let alpha = mini.isEmpty ? (t - 0.72) / 0.28 : t / 0.16
        content.visualEffect { view, proxy in
            let full = proxy.frame(in: .global)
            let fit = min(1, mini.width / max(1, full.width), mini.height / max(1, full.height))
            let scale = 1 - (1 - fit) * fraction
            let dx = mini.isEmpty ? 0 : (title ? mini.minX - full.minX : mini.midX - full.midX)
            return view.scaleEffect(scale, anchor: title ? .leading : .center)
                .offset(x: dx * horizontal, y: (midY - full.midY) * (1 - t))
                .opacity(Double(min(1, max(0, alpha))))
        }
    }
}
