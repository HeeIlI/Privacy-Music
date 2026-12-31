import SwiftUI
import UIKit

/// Snow as decoration (0.7.3, S): under all content, drawn by the render server through `CAEmitterLayer`.

enum SnowSettings {
    static let enabledKey = "phone.snow"
    static let levelKey = "phone.snow.level"
    static let placeKey = "phone.snow.place"
    static let touchedKey = "phone.snow.touched"
    static let seasonKey = "phone.snow.season"

    /// Once on each 1 December the snow is turned on and once on each 1 February off, unless the switch was ever
    /// touched. The first run only remembers the season it saw.
    static func applySeason(_ defaults: UserDefaults = .standard, now: Date = Date(), calendar: Calendar = .current) {
        let season = SnowPolicy.season(now: now, calendar: calendar)
        let seen = defaults.string(forKey: seasonKey)
        guard seen != season.stamp else { return }
        defaults.set(season.stamp, forKey: seasonKey)
        guard seen != nil, !defaults.bool(forKey: touchedKey) else { return }
        defaults.set(season.winter, forKey: enabledKey)
    }
}

enum SnowLevel: String, CaseIterable {
    case few, medium, more

    /// Flakes on a 6.1″ screen at once.
    var count: Double {
        switch self {
        case .few: return 35
        case .medium: return 70
        case .more: return 120
        }
    }
}

struct SnowPlan: Equatable {
    var running: Bool
    /// Share of the chosen amount of flakes.
    var intensity = 1.0
    var farOnly = false
    /// Why it stands still, for the diagnostics.
    var reason: String? = nil

    var state: String { running ? "on" : "paused:" + (reason ?? "unknown") }
}

enum SnowPolicy {
    struct Input {
        var enabled = true
        var playerOnly = false
        var inPlayer = false
        var active = true
        var lowPower = false
        var eco = false
        var thermal = ProcessInfo.ThermalState.nominal
        var reduceMotion = false
        var reduceTransparency = false
        var video = false
        /// Whether this screen's background is the one being looked at.
        var seen = true
    }

    static func plan(_ input: Input) -> SnowPlan {
        func paused(_ reason: String) -> SnowPlan { SnowPlan(running: false, reason: reason) }
        if !input.enabled { return paused("off") }
        if input.playerOnly && !input.inPlayer { return paused("playerOnly") }
        if !input.seen { return paused("unseen") }
        if input.reduceMotion { return paused("reduceMotion") }
        if !input.active { return paused("inactive") }
        if input.lowPower { return paused("lowPower") }
        if input.eco { return paused("eco") }
        if input.thermal == .serious || input.thermal == .critical { return paused("heat") }
        if input.video { return paused("video") }
        return SnowPlan(running: true, intensity: input.thermal == .fair ? 0.5 : 1, farOnly: input.reduceTransparency)
    }

    /// Flakes on screen for this size: by area against a 6.1″ screen, within 0.7 and 1.15.
    static func count(_ level: SnowLevel, size: CGSize) -> Double {
        let area = Double(size.width * size.height) / (393 * 852)
        return level.count * min(1.15, max(0.7, area))
    }

    /// Flakes born each second so that `share` of the flakes stays on screen at this fall speed.
    static func birthRate(count: Double, share: Double, speed: Double, height: Double) -> Double {
        guard height > 0, speed > 0 else { return 0 }
        return count * share * speed / height
    }

    static func season(now: Date, calendar: Calendar) -> (winter: Bool, stamp: String) {
        let parts = calendar.dateComponents([.year, .month], from: now)
        let year = parts.year ?? 0, month = parts.month ?? 1
        if month == 12 { return (true, "winter-\(year)") }
        if month == 1 { return (true, "winter-\(year - 1)") }
        return (false, "rest-\(year)")
    }
}

/// The YouTube player is on screen: the snow waits.
@MainActor
final class SnowVideo: ObservableObject {
    static let shared = SnowVideo()
    @Published var playing = false
}

private struct TabPlayerKey: EnvironmentKey {
    static let defaultValue: PlayerTransition? = nil
}

private struct SnowSeenKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    // The reference stays stable. Only leaves that need visibility observe the player.
    var tabPlayer: PlayerTransition? {
        get { self[TabPlayerKey.self] }
        set { self[TabPlayerKey.self] = newValue }
    }

    /// False on screens kept built but not looked at (a neighbouring tab, anything under the player): only the
    /// screen in front has snow, so one layer is drawn instead of one per tab.
    var snowSeen: Bool {
        get { self[SnowSeenKey.self] }
        set { self[SnowSeenKey.self] = newValue }
    }
}

struct SnowLayer: View {
    var inPlayer = false
    var palette = PhonePalette()
    @AppStorage(SnowSettings.enabledKey) private var enabled = false
    @AppStorage(SnowSettings.levelKey) private var level = SnowLevel.few.rawValue
    @AppStorage(SnowSettings.placeKey) private var place = "all"
    @AppStorage("phone.eco") private var eco = false
    @ObservedObject private var video = SnowVideo.shared
    @Environment(\.scenePhase) private var phase
    @Environment(\.tabPlayer) private var tabPlayer
    @Environment(\.snowSeen) private var seen
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var solid
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var thermal = PhonePolicy.thermalState

    init(inPlayer: Bool = false) { self.inPlayer = inPlayer }

    var body: some View {
        if UIDevice.current.userInterfaceIdiom == .phone { layer }
    }

    private var plan: SnowPlan {
        SnowPolicy.plan(.init(enabled: enabled, playerOnly: place == "player", inPlayer: inPlayer,
                              active: phase == .active, lowPower: lowPower, eco: eco, thermal: thermal,
                              reduceMotion: reduceMotion, reduceTransparency: solid, video: video.playing,
                              seen: seen && (inPlayer || tabPlayer?.mounted != true)))
    }

    private var layer: some View {
        let current = plan
        return SnowRepresentable(plan: current, level: SnowLevel(rawValue: level) ?? .few, dark: palette.dark)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
                .receive(on: DispatchQueue.main)) { _ in lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled }
            .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)
                .receive(on: DispatchQueue.main)) { _ in thermal = PhonePolicy.thermalState }
            .onChange(of: current.state, initial: true) { _, state in SnowReport.note(state) }
    }
}

/// Every screen has its own layer; the diagnostics hear a change once.
@MainActor
private enum SnowReport {
    static var last = ""
    static func note(_ state: String) {
        // Screens where snow is not wanted at all would hide the real state of the others.
        guard state != "paused:playerOnly", state != "paused:unseen", state != last else { return }
        last = state
        Diag.log("snow", ["state": state])
    }
}

private struct SnowRepresentable: UIViewRepresentable {
    let plan: SnowPlan
    let level: SnowLevel
    let dark: Bool

    func makeUIView(context: Context) -> SnowView { SnowView() }
    func updateUIView(_ view: SnowView, context: Context) { view.apply(plan: plan, level: level, dark: dark) }
}

final class SnowView: UIView {
    private(set) var emitter: CAEmitterLayer?
    private var plan = SnowPlan(running: false)
    private var level = SnowLevel.few
    private var dark = true
    /// What the cells were built for.
    private var built: (size: CGSize, dark: Bool, farOnly: Bool)?
    private var removal: DispatchWorkItem?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        isOpaque = false
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { nil }

    /// Off the screen (another system tab, a covered page) there is nothing to keep alive.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { drop() } else { update() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        update()
    }

    func apply(plan: SnowPlan, level: SnowLevel, dark: Bool) {
        guard plan != self.plan || level != self.level || dark != self.dark else { return }
        self.plan = plan
        self.level = level
        self.dark = dark
        update()
    }

    /// The multiplier of the cells' birth rates, which are built for «Мало».
    private var rate: Float {
        Float(level.count / SnowLevel.few.count * plan.intensity)
    }

    private func update() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        // Nobody sees it, so it goes at once instead of melting.
        if plan.reason == "unseen" { return drop() }
        guard plan.running else { return stop() }
        removal?.cancel()
        removal = nil
        if let built, built.size == bounds.size, built.dark == dark, built.farOnly == plan.farOnly, let emitter {
            if emitter.opacity < 1 { fade(emitter, to: 1, duration: 1) }
            if emitter.birthRate != rate { change(emitter, to: rate) }
            return
        }
        emitter?.removeFromSuperlayer()
        let emitter = makeEmitter()
        layer.addSublayer(emitter)
        self.emitter = emitter
        built = (bounds.size, dark, plan.farOnly)
        fade(emitter, from: 0, to: 1, duration: 1)
    }

    /// No new flakes, the ones on screen melt away, then the layer goes.
    private func stop() {
        guard let emitter, removal == nil else { return }
        emitter.birthRate = 0
        fade(emitter, to: 0, duration: 6)
        let work = DispatchWorkItem { [weak self] in self?.drop() }
        removal = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
    }

    private func drop() {
        removal?.cancel()
        removal = nil
        emitter?.removeFromSuperlayer()
        emitter = nil
        built = nil
    }

    private func fade(_ layer: CALayer, from: Float? = nil, to: Float, duration: CFTimeInterval) {
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = from ?? layer.presentation()?.opacity ?? layer.opacity
        animation.toValue = to
        animation.duration = duration // length-ok: an animation, not a song
        layer.opacity = to
        layer.add(animation, forKey: "fade")
    }

    private func change(_ emitter: CAEmitterLayer, to rate: Float) {
        let animation = CABasicAnimation(keyPath: "birthRate")
        animation.fromValue = emitter.birthRate
        animation.toValue = rate
        animation.duration = 1 // length-ok: an animation, not a song
        emitter.birthRate = rate
        emitter.add(animation, forKey: "rate")
    }

    private func makeEmitter() -> CAEmitterLayer {
        let emitter = CAEmitterLayer()
        emitter.frame = bounds
        emitter.emitterShape = .line
        emitter.emitterPosition = CGPoint(x: bounds.midX, y: -12)
        // Wider than the screen: the wind leaves no bare edge.
        emitter.emitterSize = CGSize(width: bounds.width + 48, height: 1)
        emitter.seed = 7
        emitter.birthRate = rate
        let count = SnowPolicy.count(.few, size: bounds.size)
        var cells = [cell(.far, count: count, share: 0.5)]
        if !plan.farOnly {
            cells += [cell(.middle, count: count, share: 0.35), cell(.near, count: count, share: 0.105),
                      cell(.crystal, count: count, share: 0.045)]
        }
        emitter.emitterCells = cells
        // The screen is already full of snow when it appears.
        emitter.beginTime = CACurrentMediaTime() - Double(cells.map(\.lifetime).max() ?? 0)

        // Gusts: the whole layer drifts a little to one side and back.
        let wind = CAKeyframeAnimation(keyPath: "transform.translation.x")
        wind.values = [0, 14, -4, -16, 0]
        wind.keyTimes = [0, 0.28, 0.5, 0.76, 1]
        wind.duration = 38 // length-ok: an animation, not a song
        wind.repeatCount = .infinity
        wind.timingFunctions = Array(repeating: PM.wind, count: 4)
        wind.isRemovedOnCompletion = false
        // A slow drift needs no 120 Hz.
        wind.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        emitter.add(wind, forKey: "wind")
        return emitter
    }

    /// The flakes are drawn once and shared by every layer.
    private static var pictures: [String: CGImage] = [:]

    private static func picture(_ flake: SnowFlake, dark: Bool, scale: CGFloat) -> CGImage? {
        let key = "\(flake)-\(dark)-\(scale)"
        if let made = pictures[key] { return made }
        let made = flake.image(dark: dark, scale: scale).cgImage
        pictures[key] = made
        return made
    }

    private func cell(_ flake: SnowFlake, count: Double, share: Double) -> CAEmitterCell {
        let cell = CAEmitterCell()
        let scale = window?.screen.scale ?? UIScreen.main.scale
        cell.contents = Self.picture(flake, dark: dark, scale: scale)
        cell.contentsScale = scale
        let speed = flake.speed
        let height = Double(bounds.height) + 24
        cell.birthRate = Float(SnowPolicy.birthRate(count: count, share: share, speed: speed, height: height))
        cell.lifetime = Float(height / (speed - flake.speedRange))
        cell.velocity = CGFloat(speed)
        cell.velocityRange = CGFloat(flake.speedRange)
        cell.emissionLongitude = .pi
        cell.emissionRange = 0.15
        cell.scaleRange = flake.scaleRange
        cell.spinRange = flake.spin
        return cell
    }
}

/// The four kinds of flakes, drawn in code.
enum SnowFlake: CaseIterable {
    case far, middle, near, crystal

    var size: CGFloat {
        switch self {
        case .far: return 2.5
        case .middle: return 4.25
        case .near: return 7
        case .crystal: return 9
        }
    }

    var scaleRange: CGFloat {
        switch self {
        case .far: return 0.2
        case .middle: return 0.18
        case .near: return 0.14
        case .crystal: return 0.11
        }
    }

    var alpha: CGFloat {
        switch self {
        case .far: return 0.35
        case .middle: return 0.55
        case .near, .crystal: return 0.75
        }
    }

    var speed: Double {
        switch self {
        case .far: return 16
        case .middle: return 26
        case .near, .crystal: return 38
        }
    }

    var speedRange: Double {
        switch self {
        case .far: return 4
        case .middle: return 6
        case .near, .crystal: return 8
        }
    }

    var spin: CGFloat {
        switch self {
        case .far: return 0
        case .middle: return 0.3
        case .near, .crystal: return 0.5
        }
    }

    /// White on dark themes; on light ones a thin grey-blue rim keeps the white visible.
    func image(dark: Bool, scale: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        let side = size + 2
        let alpha = min(1, self.alpha * (dark ? 1 : 1.1))
        let rim = UIColor(red: 0x8C / 255, green: 0x99 / 255, blue: 0xAD / 255, alpha: 0.6)
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { renderer in
            let context = renderer.cgContext
            context.setAlpha(alpha)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            let box = CGRect(x: 1, y: 1, width: size, height: size)
            switch self {
            case .far:
                // A soft edge.
                let colors = [UIColor.white.cgColor, (dark ? UIColor.white.withAlphaComponent(0) : rim).cgColor]
                let center = CGPoint(x: side / 2, y: side / 2)
                if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray,
                                             locations: [0.35, 1]) {
                    context.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                               endCenter: center, endRadius: size / 2 + 0.5, options: [])
                }
            case .middle, .near:
                context.setFillColor(UIColor.white.cgColor)
                context.fillEllipse(in: box)
                if !dark {
                    context.setStrokeColor(rim.cgColor)
                    context.setLineWidth(0.5)
                    context.strokeEllipse(in: box)
                }
            case .crystal:
                let path = SnowFlake.crystalPath(center: CGPoint(x: side / 2, y: side / 2), radius: size / 2)
                context.setLineCap(.round)
                if !dark {
                    context.addPath(path)
                    context.setStrokeColor(rim.cgColor)
                    context.setLineWidth(1.7)
                    context.strokePath()
                }
                context.addPath(path)
                context.setStrokeColor(UIColor.white.cgColor)
                context.setLineWidth(0.8)
                context.strokePath()
            }
            context.endTransparencyLayer()
        }
    }

    /// Six arms, each with a pair of short branches.
    static func crystalPath(center: CGPoint, radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        for arm in 0..<6 {
            let angle = CGFloat(arm) * .pi / 3
            func point(_ from: CGPoint, _ length: CGFloat, _ turn: CGFloat) -> CGPoint {
                CGPoint(x: from.x + cos(angle + turn) * length, y: from.y + sin(angle + turn) * length)
            }
            path.move(to: center)
            path.addLine(to: point(center, radius, 0))
            let joint = point(center, radius * 0.55, 0)
            for turn in [CGFloat.pi / 4, -.pi / 4] {
                path.move(to: joint)
                path.addLine(to: point(joint, radius * 0.32, turn))
            }
        }
        return path
    }
}
