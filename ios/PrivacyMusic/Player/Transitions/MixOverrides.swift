import Foundation

/// What the person changed about one pair of songs in the editor. Nothing set = the automatic mix.
struct MixOverride: Codable, Equatable, Sendable {
    enum Lane: String, Codable, Sendable { case a, b }
    enum Kind: String, Codable, Sendable, CaseIterable { case volume, bass, mid, high, effect }
    enum Effect: String, Codable, Sendable, CaseIterable { case none, rise, fall, echo }
    /// Whose voice sounds over whose beat: the split voice of one song over the music of the other.
    enum Voice: String, Codable, Sendable, CaseIterable { case bOnA, aOnB }
    /// x: 0…1 across the transition. y: 0…1 (volume: silent…full; bass, mid, high: cut…full; effect: off…full).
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

    /// «Авто» picked for one pair while a preferred transition is set: that pair stays automatic.
    static let auto = "auto"

    /// A preferred transition as it is kept in the settings: a style's name, or «voice.» and a voice's.
    static func preferred(_ name: String) -> MixOverride {
        if name.hasPrefix("voice.") { return MixOverride(voice: Voice(rawValue: String(name.dropFirst(6)))) }
        return MixOverride(style: MixStyle(rawValue: name)?.rawValue)
    }

    /// The name the queue shows for a pair set by hand; nil where only the plan can tell.
    var chipTitle: String? {
        switch voice {
        case .bOnA?: return T("Мешап")
        case .aOnB?: return MixStyle4.voiceOverBeat.title
        case nil: return style.flatMap(MixStyle.init(rawValue:))?.title
        }
    }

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

/// The leaving song's own bars and beats. A real song drifts, a grid of 240/bpm does not.
enum MixGrid {
    /// The middle length of the last sixteen bars; nil with fewer than eight.
    static func bar(_ a: TrackMap) -> Double? {
        guard a.bars.count >= 8 else { return nil }
        let starts = a.bars.suffix(17).map(\.start)
        let lengths = zip(starts.dropFirst(), starts).map { $0 - $1 }.sorted()
        let middle = lengths[lengths.count / 2]
        return middle > 0 ? middle : nil
    }

    /// `time` moved by `count` of the song's bars; past the grid, or far from it, by plain lengths.
    static func moved(_ time: Double, by count: Int, a: TrackMap, bar: Double) -> Double {
        let starts = a.bars.map(\.start)
        if let i = starts.indices.min(by: { abs(starts[$0] - time) < abs(starts[$1] - time) }),
           abs(starts[i] - time) < bar / 2, starts.indices.contains(i + count) {
            return time + starts[i + count] - starts[i]
        }
        return time + Double(count) * bar
    }

    /// The beats and the bar lines to show and to snap to; nil where the beat is not sure enough.
    static func marks(_ a: TrackMap) -> (beats: [Double], bars: [Double])? {
        a.beatConfidence >= 0.3 && !a.beats.isEmpty && a.bpm > 0 ? (a.beats, a.bars.map(\.start)) : nil
    }

    /// A moment of the transition's clock for a moment of the leaving song, which plays at `aRate` inside it.
    static func clock(_ time: Double, _ plan: MixPlan2) -> Double {
        plan.aStart + (time - plan.aStart) / (plan.aRate > 0 ? plan.aRate : 1)
    }

    /// `clock` pulled onto the leaving song's nearest beat, if one is within half a beat.
    static func snapped(_ clock: Double, a: TrackMap, plan: MixPlan2) -> Double {
        guard let marks = marks(a) else { return clock }
        let time = plan.aStart + (clock - plan.aStart) * (plan.aRate > 0 ? plan.aRate : 1)
        guard let beat = marks.beats.min(by: { abs($0 - time) < abs($1 - time) }),
              abs(beat - time) <= 30 / a.bpm else { return clock }
        return self.clock(beat, plan)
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
        case .mid: return max(0, min(1, 1 + params.mid / 24))
        case .high: return max(0, min(1, 1 + params.high / 24))
        case .effect:
            var amount: Float = params.echo
            if params.highPass > 20 { amount = max(amount, log(params.highPass / 20) / log(40)) }
            if params.lowPass > 0, params.lowPass < 18000 { amount = max(amount, log(18000 / params.lowPass) / log(60)) }
            return max(0, min(1, amount))
        }
    }

    /// What a row's menu can set. The names say what the curves then do.
    enum Choice: Equatable { case overlap, hardCut, bassSwap, bassKept, asIs, dip }

    /// `change` with one row's choice put over it. A split voice is a transition of its own, so it goes.
    static func choosing(_ choice: Choice, _ kind: MixOverride.Kind, in change: MixOverride,
                         style: MixStyle) -> MixOverride {
        var result = change
        result.voice = nil
        let a = MixOverride.key(.a, kind), b = MixOverride.key(.b, kind)
        func line(_ values: [(Double, Float)]) -> [MixOverride.Point] { values.map { .init(x: $0.0, y: $0.1) } }
        switch choice {
        case .overlap:
            // A cut has no overlap of its own to go back to: one is drawn.
            result.curves[a] = style == .cut ? line([(0, 1), (0.5, 0.71), (1, 0)]) : nil
            result.curves[b] = style == .cut ? line([(0, 0), (0.5, 0.71), (1, 1)]) : nil
        case .hardCut:
            result.curves[a] = line([(0, 1), (0.48, 1), (0.52, 0), (1, 0)])
            result.curves[b] = line([(0, 0), (0.48, 0), (0.52, 1), (1, 1)])
        case .bassSwap:
            result.curves[a] = line([(0, 1), (0.5, 1), (0.52, 0), (1, 0)])
            result.curves[b] = line([(0, 0), (0.5, 0), (0.52, 1), (1, 1)])
        case .bassKept:
            result.curves[a] = line([(0, 1), (1, 1)])
            result.curves[b] = line([(0, 1), (1, 1)])
        case .asIs:
            result.curves[a] = nil
            result.curves[b] = nil
        case .dip:
            result.curves[a] = line([(0, 1), (0.5, 1), (0.75, 0), (1, 0)])
            result.curves[b] = nil
        }
        return result
    }

    enum Volume: Equatable { case overlap, hardCut, custom }

    static func volume(_ change: MixOverride, style: MixStyle) -> Volume {
        let keys = [MixOverride.key(.a, .volume), MixOverride.key(.b, .volume)]
        guard keys.contains(where: { change.curves[$0] != nil }) else { return style == .cut ? .hardCut : .overlap }
        for (choice, name) in [(Choice.hardCut, Volume.hardCut), (.overlap, .overlap)] {
            let drawn = choosing(choice, .volume, in: MixOverride(), style: .cut)
            if keys.allSatisfy({ change.curves[$0] == drawn.curves[$0] }) { return name }
        }
        return .custom
    }

    /// What the two bass curves do: traded, only one song held back, or both left alone.
    enum Bass: Equatable { case swap, comingWaits, leavingCut, kept }

    static func bass(_ plan: MixPlan2, _ change: MixOverride) -> Bass {
        func moves(_ lane: MixOverride.Lane) -> Bool {
            (change.curves[MixOverride.key(lane, .bass)] ?? points(plan, lane, .bass)).contains { $0.y < 0.9 }
        }
        switch (moves(.a), moves(.b)) {
        case (true, true): return .swap
        case (false, true): return .comingWaits
        case (true, false): return .leavingCut
        case (false, false): return .kept
        }
    }

    /// The effect that is heard: the chosen one, else the preset's own.
    static func effect(_ plan: MixPlan2, _ change: MixOverride) -> MixOverride.Effect {
        if change.effect != .none || change.curves.keys.contains(where: { $0.hasSuffix(".effect") }) {
            return change.effect
        }
        let span = Self.span(plan)
        var found = MixOverride.Effect.none
        for step in 1..<16 {
            let x = Double(step) / 16
            let a = plan.a.params(at: plan.aStart + x * span)
            let b = plan.b.params(at: itemTime(plan, .b, x: x))
            if a.echo > 0.01 || b.echo > 0.01 { return .echo }
            if a.lowPass > 0 && a.lowPass < 16000 { found = .fall }
            if a.highPass > 30 || b.highPass > 30 { found = .rise }
        }
        return found
    }

    /// What a band's two curves do, in the words of its row.
    enum Band: Equatable { case asIs, dip(Int), custom }

    /// One song's curve going down once is a dip; its bar is counted from 1 at the frame's left edge.
    static func band(_ change: MixOverride, _ kind: MixOverride.Kind, span: Double, bar: Double) -> Band {
        let touched = [MixOverride.Lane.a, .b].compactMap { change.curves[MixOverride.key($0, kind)] }
            .filter { $0.contains { $0.y < 0.99 } }
        guard let points = touched.first else { return .asIs }
        guard touched.count == 1, bar > 0 else { return .custom }
        let steps = zip(points, points.dropFirst()).map { $1.y - $0.y }
        let falling = steps.indices.filter { steps[$0] < -0.01 }
        guard let first = falling.first, let last = falling.last, last - first == falling.count - 1,
              !steps.contains(where: { $0 > 0.01 }), points[0].y >= 0.99 else { return .custom }
        return .dip(Int(points[first].x * span / bar + 0.001) + 1)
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

    /// Why a choice cannot be had for a pair.
    enum Refusal: Equatable { case tempo, unfit }

    /// The planner swaps a style it cannot lay over the pair for another; a choice must not be swapped unsaid.
    static func refusal(_ style: MixStyle, a: TrackMap, b: TrackMap) -> Refusal? {
        guard style != .soft, MixPlanner.plan(a: a, b: b, style: style)?.style != style else { return nil }
        let beats = style == .beatMix || style == .rise
        return beats && MixPlanner.tempoDifference(a, b) > 0.10 ? .tempo : .unfit
    }

    static func refusal(_ voice: MixOverride.Voice, a: TrackMap, b: TrackMap) -> Refusal? {
        MixPlanner4.plan(a: a, b: b, voice: voice) == nil ? .unfit : nil
    }

    /// The change without what this pair cannot carry.
    static func usable(_ change: MixOverride, a: TrackMap, b: TrackMap) -> MixOverride {
        var result = change
        if let style = change.style.flatMap(MixStyle.init(rawValue:)), refusal(style, a: a, b: b) != nil {
            result.style = nil
        }
        if let voice = change.voice, refusal(voice, a: a, b: b) != nil { result.voice = nil }
        return result
    }

    /// What holds for a pair: what was set for it by hand, else the preferred transition if the pair can carry
    /// it, else nothing (the automatic mix).
    static func effective(saved: MixOverride, preferred: MixOverride, a: TrackMap, b: TrackMap) -> MixOverride {
        let own = usable(saved, a: a, b: b)
        if own == MixOverride(style: MixOverride.auto) { return MixOverride() }
        return own.isEmpty ? usable(preferred, a: a, b: b) : own
    }

    static func apply(_ change: MixOverride, to base: MixPlan2, a: TrackMap, b: TrackMap) -> MixPlan2 {
        var plan = base
        if let name = change.style, let style = MixStyle(rawValue: name), style != base.style,
           let other = MixPlanner.plan(a: a, b: b, style: style), other.style == style {
            plan = other
        }
        let overlapping = plan.style != .echo && plan.style != .cut
        if overlapping, change.bars != nil || change.shift != 0, a.bpm > 0 {
            let bar = MixGrid.bar(a) ?? 4 * 60 / a.bpm
            let target = min(a.lastSound, MixGrid.moved(plan.aEnd, by: change.shift, a: a, bar: bar))
            let length = change.bars.map { target - MixGrid.moved(target, by: -$0, a: a, bar: bar) } ?? span(plan)
            let end = max(length, target)
            let start = max(0, end - length)
            let swap = start + (end - start) / 2
            let shape = MixShape(style: plan.style, aStart: start, aEnd: end, bEntry: plan.bEntry, aRate: plan.aRate,
                                 bRate: plan.bRate, beat: plan.beat, swap: swap, bGainDb: plan.bGainDb,
                                 hold: plan.hold.map { min($0, end - min(MixPlanner.release, (end - start) / 2)) })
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
        let mid = change.curves[MixOverride.key(lane, .mid)]
        let high = change.curves[MixOverride.key(lane, .high)]
        let effect = change.curves[MixOverride.key(lane, .effect)]
        guard volume != nil || bass != nil || mid != nil || high != nil || effect != nil else { return base }
        let level = lane == .a ? 1 : Self.level(plan)
        let first = itemTime(plan, lane, x: 0), last = itemTime(plan, lane, x: 1)
        var points = base.points.filter { $0.time < first - 0.001 || $0.time > last + 0.001 }
        for step in 0...64 {
            let x = Double(step) / 64
            let time = itemTime(plan, lane, x: x)
            var params = base.params(at: time)
            if let volume { params.gain = MixOverride.value(volume, at: x) * level }
            if let bass { params.bass = -24 * (1 - MixOverride.value(bass, at: x)) }
            if let mid { params.mid = -24 * (1 - MixOverride.value(mid, at: x)) }
            if let high { params.high = -24 * (1 - MixOverride.value(high, at: x)) }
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

    /// A pair heard from a playlist can be set for that playlist alone; what it has not set, the pair's own
    /// change (made anywhere else) still says. «Авто» chosen in a playlist over such a change is kept there as an
    /// empty one; otherwise an empty change removes only the key it is written to.
    subscript(pair: String, in playlist: String?) -> MixOverride {
        get {
            if let playlist, let own = stored("pl:\(playlist)|" + pair) { return own }
            return self[pair]
        }
        set {
            guard let playlist else {
                self[pair] = newValue
                return
            }
            write(newValue.isEmpty && self[pair].isEmpty ? nil : newValue, key: "pl:\(playlist)|" + pair)
        }
    }

    private func stored(_ key: String) -> MixOverride? {
        lock.lock()
        defer { lock.unlock() }
        return all[key]
    }

    /// Changes the edits under `lock` and writes them on `saves`, where an older snapshot never replaces a newer.
    private func write(_ value: MixOverride?, key: String) {
        lock.lock()
        all[key] = value
        revision += 1
        let number = revision, snapshot = all
        lock.unlock()
        saves.async { [self] in
            guard number > saved else { return }
            saved = number
            persist(snapshot)
        }
    }

    subscript(pair: String) -> MixOverride {
        get {
            lock.lock()
            defer { lock.unlock() }
            return all[pair] ?? MixOverride()
        }
        set { write(newValue.isEmpty ? nil : newValue, key: pair) }
    }

    /// For tests: the edits made so far are in the file.
    func flush() { saves.sync {} }

    private func persist(_ edits: [String: MixOverride]) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var target = file
        try? JSONEncoder().encode(edits).write(to: target, options: .atomic)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? target.setResourceValues(values)
    }
}
