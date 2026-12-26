import Foundation

/// What the person changed about one pair of songs in the editor. Nothing set = the automatic mix.
struct MixOverride: Codable, Equatable, Sendable {
    enum Lane: String, Codable, Sendable { case a, b }
    enum Kind: String, Codable, Sendable, CaseIterable { case volume, bass, effect }
    enum Effect: String, Codable, Sendable, CaseIterable { case none, rise, fall, echo }
    /// Whose voice sounds over whose beat: the split voice of one song over the music of the other.
    enum Voice: String, Codable, Sendable, CaseIterable { case bOnA, aOnB }
    /// x: 0…1 across the transition. y: 0…1 (volume: silent…full; bass: cut…full; effect: off…full).
    struct Point: Codable, Equatable, Sendable {
        var x: Double
        var y: Float
    }

    var style: String?
    var bars: Int?
    /// Bars later (+) or earlier (−) than the automatic place.
    var shift = 0
    var effect = Effect.none
    var voice: Voice?
    var curves: [String: [Point]] = [:]

    static func key(_ lane: Lane, _ kind: Kind) -> String { "\(lane.rawValue).\(kind.rawValue)" }
    var isEmpty: Bool { self == MixOverride() }

    /// Smooth between neighbours, held before the first and after the last.
    static func value(_ points: [Point], at x: Double) -> Float {
        guard let first = points.first, let last = points.last else { return 0 }
        if x <= first.x { return first.y }
        if x >= last.x { return last.y }
        let i = points.firstIndex { $0.x >= x } ?? points.count - 1
        let a = points[max(0, i - 1)], b = points[i]
        let t = b.x > a.x ? Float((x - a.x) / (b.x - a.x)) : 1
        return a.y + (b.y - a.y) * t * t * (3 - 2 * t)
    }
}

/// The plan of a pair with the person's changes, and the moments both songs' curves are read at.
enum MixEdit {
    static func span(_ plan: MixPlan2) -> Double { max(0.02, plan.aEnd - plan.aStart) }

    /// Seconds of the song itself at `x` of the transition.
    static func itemTime(_ plan: MixPlan2, _ lane: MixOverride.Lane, x: Double) -> Double {
        let clock = plan.aStart + x * span(plan)
        return lane == .a ? clock : plan.bEntry + (clock - plan.bStart) * plan.bRate / plan.aRate
    }

    static func level(_ plan: MixPlan2) -> Float { pow(10, plan.bGainDb / 20) }

    /// What the curve of one kind shows for given parameters.
    static func shown(_ kind: MixOverride.Kind, _ params: MixParams, level: Float) -> Float {
        switch kind {
        case .volume: return max(0, min(1, params.gain / max(level, 0.01)))
        case .bass: return max(0, min(1, 1 + params.bass / 24))
        case .effect:
            var amount: Float = params.echo
            if params.highPass > 20 { amount = max(amount, log(params.highPass / 20) / log(40)) }
            if params.lowPass > 0, params.lowPass < 18000 { amount = max(amount, log(18000 / params.lowPass) / log(60)) }
            return max(0, min(1, amount))
        }
    }

    /// The automatic curve as points that can be dragged.
    static func points(_ plan: MixPlan2, _ lane: MixOverride.Lane, _ kind: MixOverride.Kind) -> [MixOverride.Point] {
        // Where the automatic curves turn: A holds and then falls, B rises and then holds.
        var places = lane == .a ? [0, 0.5, 0.75, 1.0] : [0, 0.25, 0.5, 1.0]
        if span(plan) < 1.5 * 4 * plan.beat { places = [0, 1] }
        if kind == .bass, let swap = plan.bassSwapAt {
            let x = (swap - plan.aStart) / span(plan)
            places = [0, x, min(1, x + plan.beat / span(plan)), 1].filter { $0 >= 0 && $0 <= 1 }
        }
        let automation = lane == .a ? plan.a : plan.b
        let level = lane == .a ? 1 : Self.level(plan)
        return places.map { x in
            // Just inside the ends: the very last moment may already be the next state.
            let inside = min(max(x, 0.001), 0.999)
            return .init(x: x, y: shown(kind, automation.params(at: itemTime(plan, lane, x: inside)), level: level))
        }
    }

    static func apply(_ change: MixOverride, to base: MixPlan2, a: TrackMap, b: TrackMap) -> MixPlan2 {
        var plan = base
        if let name = change.style, let style = MixStyle(rawValue: name), style != base.style,
           let other = MixPlanner.plan(a: a, b: b, style: style) {
            plan = other
        }
        let overlapping = plan.style != .echo && plan.style != .cut
        if overlapping, change.bars != nil || change.shift != 0, a.bpm > 0 {
            let bar = 4 * 60 / a.bpm
            let length = change.bars.map { Double($0) * bar } ?? span(plan)
            let end = max(length, min(a.lastSound, plan.aEnd + Double(change.shift) * bar))
            let start = max(0, end - length)
            let swap = start + (end - start) / 2
            let shape = MixShape(style: plan.style, aStart: start, aEnd: end, bEntry: plan.bEntry, aRate: plan.aRate,
                                 bRate: plan.bRate, beat: plan.beat, swap: swap, bGainDb: plan.bGainDb)
            let curves = MixCurves2.make(shape)
            plan.aStart = start
            plan.aEnd = end
            plan.bStart = start
            plan.bassSwapAt = swap
            plan.bars = change.bars ?? plan.bars
            plan.a = curves.a
            plan.b = curves.b
        }
        let drawn = plan
        plan.a = redraw(drawn, .a, change)
        plan.b = redraw(drawn, .b, change)
        return plan
    }

    /// The lane's automation with the dragged curves put over the transition.
    private static func redraw(_ plan: MixPlan2, _ lane: MixOverride.Lane, _ change: MixOverride) -> MixAutomation {
        let base = lane == .a ? plan.a : plan.b
        let volume = change.curves[MixOverride.key(lane, .volume)]
        let bass = change.curves[MixOverride.key(lane, .bass)]
        let effect = change.curves[MixOverride.key(lane, .effect)]
        guard volume != nil || bass != nil || effect != nil else { return base }
        let level = lane == .a ? 1 : Self.level(plan)
        let first = itemTime(plan, lane, x: 0), last = itemTime(plan, lane, x: 1)
        var points = base.points.filter { $0.time < first - 0.001 || $0.time > last + 0.001 }
        for step in 0...64 {
            let x = Double(step) / 64
            let time = itemTime(plan, lane, x: x)
            var params = base.params(at: time)
            if let volume { params.gain = MixOverride.value(volume, at: x) * level }
            if let bass { params.bass = -24 * (1 - MixOverride.value(bass, at: x)) }
            if let effect {
                let amount = MixOverride.value(effect, at: x)
                params.highPass = change.effect == .rise && amount > 0.01 ? 20 * pow(40, amount) : 0
                params.lowPass = change.effect == .fall && amount > 0.01 ? 18000 * pow(1.0 / 60, amount) : 0
                params.echo = change.effect == .echo ? amount : 0
            }
            points.append(.init(time: time, params: params))
        }
        var result = MixAutomation(points: points.sorted { $0.time < $1.time })
        result.echoDelay = change.effect == .echo ? plan.beat : base.echoDelay
        return result
    }
}

/// Kept on this phone only, beside the song maps (excluded from backup).
final class MixOverrides: @unchecked Sendable {
    static let shared = MixOverrides()
    private let lock = NSLock()
    private let file: URL
    private var all: [String: MixOverride]
    /// The file is written here, not under `lock`: the player reads an override on the main thread.
    private let saves = DispatchQueue(label: "MixOverrides.saves", qos: .utility)
    private var revision = 0          // under `lock`
    private var saved = 0             // only on `saves`

    init(file: URL? = nil) {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MixMaps", isDirectory: true)
        self.file = file ?? folder.appendingPathComponent("edits.json")
        all = (try? JSONDecoder().decode([String: MixOverride].self, from: Data(contentsOf: self.file))) ?? [:]
    }

    static func pair(_ first: String, _ second: String) -> String { first + "\u{1F}" + second }

    subscript(pair: String) -> MixOverride {
        get {
            lock.lock()
            defer { lock.unlock() }
            return all[pair] ?? MixOverride()
        }
        set {
            lock.lock()
            all[pair] = newValue.isEmpty ? nil : newValue
            revision += 1
            let number = revision, snapshot = all
            lock.unlock()
            saves.async { [self] in
                guard number > saved else { return }
                saved = number
                write(snapshot)
            }
        }
    }

    /// For tests: the edits made so far are in the file.
    func flush() { saves.sync {} }

    private func write(_ edits: [String: MixOverride]) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var target = file
        try? JSONEncoder().encode(edits).write(to: target, options: .atomic)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? target.setResourceValues(values)
    }
}
