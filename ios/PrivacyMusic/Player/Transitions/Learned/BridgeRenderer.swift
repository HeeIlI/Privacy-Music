import AVFoundation
import Foundation

/// The rendered transition: a short file heard between A and B.
struct Bridge: Sendable {
    var file: URL
    /// A's time the bridge starts from.
    var aFrom: Double
    /// B's time from which B plays on by itself.
    var bTo: Double
    /// The second of the bridge at which the title and the cover change to B.
    var handOver: Double
    /// The bridge's own length in seconds.
    var seconds: Double
    var plan: MixPlan4
}

/// PLAN-ios-mix4 step 10 (ports of `render_after` in plans/mix4-sim/mix.py and of `render_mashup` and `render_soft`
/// in mash.py). Every sound is interleaved stereo at 44 100 Hz.
enum BridgeRenderer {
    static let rate = 44100.0
    /// The bridge begins with exactly A's samples and ends with exactly B's for this long, so the joints are silent.
    static let joint = 882

    struct Output {
        var samples: [Float]
        /// The voices as they are heard, for the tests.
        var aVoice: [Float]
        var bVoice: [Float]
        var aFrom: Double
        var bTo: Double
        var handOver: Double
    }

    // MARK: rendering to a file

    /// The voice splitter runs only when the analysis may: a cool phone outside Low Power Mode.
    static func maySplit(_ plan: MixPlan4, _ state: WorkState) -> Bool {
        plan.style == .soft || WorkBudget.allowed(.analysis, state)
    }

    static func mayRender(_ plan: MixPlan4, _ state: WorkState) -> Bool {
        MixPreparationBudget(state).canAnalyse && maySplit(plan, state)
    }

    /// The most the sound of one bridge may take, in MB.
    static let memoryLimit = 90.0

    /// What rendering the plan would take, in MB: by the length of the two parts, split into voices or plain.
    static func memoryEstimate(_ plan: MixPlan4) -> Double {
        let span = spans(plan)
        let a = span.a.upperBound - span.a.lowerBound, b = span.b.upperBound - span.b.lowerBound
        // Moved words take one more copy of the voice, about 0.5 MB a second of the window.
        let moved = plan.shift == 0 ? 0 : 0.5 * max(0, plan.aEnd - plan.aStart)
        return plan.style == .soft ? 0.353 * (a + b) + 10 : 0.706 * a + 1.235 * b + 30 + moved
    }

    static func render(plan: MixPlan4, a: TrackMap, b: TrackMap, aFile: URL, bFile: URL) async -> Bridge? {
        // A seek or a change in the queue plans the same pair again: its bridge is already there.
        if let made = saved(plan, aFile, bFile) {
            mark("saved")
            return made
        }
        let window = times(plan)
        guard window.start.isFinite, window.end.isFinite, window.bTo.isFinite else { return nil }
        let span = spans(plan)
        let needsStems = plan.style != .soft
        // A warm phone keeps the plain overlap: the splitter is the dearest thing here.
        guard !Task.isCancelled, mayRender(plan, .now) else { return nil }
        // A long pair keeps the plain overlap too: its bridge would not fit in the mix's memory.
        let estimate = memoryEstimate(plan)
        guard estimate <= memoryLimit else {
            Diag.log("mixBridge", ["skip": "memory", "est": "\(Int(estimate))"])
            return nil
        }
        func part(_ url: URL, _ from: Double, _ to: Double) async -> Stems? {
            if needsStems {
                await ModelGate.shared.enter()
                let stems: Stems? = !Task.isCancelled && mayRender(plan, .now)
                    ? await VocalSplitter.split(url, from: from, length: to - from, forBridge: true) : nil
                await ModelGate.shared.leave()
                return stems
            }
            let start = max(0, from)
            guard let pcm = await MixSound.read(url, from: start, length: to - start, rate: rate, channels: 2) else { return nil }
            return Stems(voice: [Float](repeating: 0, count: pcm.count), music: pcm, start: start)
        }
        let began = Date()
        mark("begin")
        let made: Bridge? = await MixMemory.track(.bridge) {
            guard let first = await part(aFile, span.a.lowerBound, span.a.upperBound),
                  !Task.isCancelled, mayRender(plan, .now),
                  let second = await part(bFile, span.b.lowerBound, span.b.upperBound),
                  !Task.isCancelled, mayRender(plan, .now) else { return nil }
            mark("parts")
            guard let output = mix(plan: plan, a: first, b: second),
                  !Task.isCancelled, mayRender(plan, .now),
                  let file = write(faded(output.samples)) else { return nil }
            return Bridge(file: file, aFrom: output.aFrom, bTo: output.bTo, handOver: output.handOver,
                          seconds: Double(output.samples.count / 2) / rate, plan: plan)
        }
        mark(made == nil ? "none" : "made")
        guard let bridge = made else { return nil }
        Diag.log("mixBridge", ["ms": "\(Int(Date().timeIntervalSince(began) * 1000))", "style": plan.style.rawValue,
                               "reason": plan.reason, "shift": "\(plan.shift)",
                               "thermal": "\(ProcessInfo.processInfo.thermalState.rawValue)"])
        keep(bridge, aFile, bFile)
        return bridge
    }

    /// The file's own ends: it rises over A's curve falling and falls over B's rising (`BridgeTiming`), so that
    /// each pair adds up to the song itself.
    static func faded(_ samples: [Float]) -> [Float] {
        var result = samples
        let frames = samples.count / 2
        let length = min(Int((BridgeTiming.fade * rate).rounded()), frames / 2)
        for i in 0..<length {
            let gain = Float(i) / Float(length)
            for c in 0..<2 {
                result[i * 2 + c] *= gain
                result[(frames - length + i) * 2 + c] *= 1 - gain
            }
        }
        return result
    }

    /// A sound test's path: how far the render got.
    private static func mark(_ name: String) {
        #if DEBUG
        SoundTrace.shared.mark("bridge." + name)
        #endif
    }

    // MARK: the one bridge waiting to be heard

    private static let lock = NSLock()
    nonisolated(unsafe) private static var waiting: (bridge: Bridge, a: URL, b: URL)?

    static func saved(_ plan: MixPlan4, _ a: URL, _ b: URL) -> Bridge? {
        lock.lock()
        defer { lock.unlock() }
        guard let made = waiting, made.bridge.plan == plan, made.a == a, made.b == b,
              FileManager.default.fileExists(atPath: made.bridge.file.path) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: made.bridge.file.path)
        return made.bridge
    }

    /// A newer bridge takes the place of one that was never played, whose file goes.
    static func keep(_ bridge: Bridge, _ a: URL, _ b: URL) {
        lock.lock()
        defer { lock.unlock() }
        if let old = waiting, old.bridge.file != bridge.file { try? FileManager.default.removeItem(at: old.bridge.file) }
        waiting = (bridge, a, b)
    }

    /// The file is being played: whoever plays it removes it.
    static func taken(_ file: URL) {
        lock.lock()
        defer { lock.unlock() }
        if waiting?.bridge.file == file { waiting = nil }
    }

    /// The parts of the two files a plan needs.
    static func spans(_ plan: MixPlan4) -> (a: ClosedRange<Double>, b: ClosedRange<Double>) {
        let window = times(plan)
        let lastBeatA = max(plan.aEnd, window.start)
        var aFrom = window.start - 1
        // The mashup over B's music measures A's last eight seconds before the window.
        if plan.style == .mashupMusic { aFrom = min(aFrom, plan.aStart - 9) }
        let bFrom = min(plan.bFrom, plan.bEntry) - 1
        return (max(0, aFrom)...(lastBeatA + 1), max(0, bFrom)...(window.bTo + 1))
    }

    /// The bridge's clock: its start and end in A's seconds, the B time it hands over to, and when the names change.
    static func times(_ plan: MixPlan4) -> (start: Double, end: Double, bTo: Double, handOver: Double) {
        let beat = plan.bar / 4
        let loud = abs(plan.gainDb) > 1
        let start = plan.aStart - beat
        let end: Double, bTo: Double, change: Double
        switch plan.style {
        case .beatMix, .voiceOverBeat:
            end = (plan.mapOut.last ?? plan.aEnd) + 4 * plan.bar
            bTo = easing(plan, until: end).into.last ?? plan.bEntry
            change = plan.aEnd
        case .acapella:
            let voiceEnd = plan.aStart + ((plan.mapOut.last ?? plan.bEntry) - plan.bEntry)
            end = voiceEnd + 2 * plan.barB
            bTo = plan.bEntry + (end - plan.aStart)
            change = plan.aStart
        case .mashupWords, .mashupMusic:
            let drop = plan.style == .mashupWords ? plan.aEnd : plan.aStart + (plan.bDrop - plan.bFrom)
            // With a level to come back from, B takes two of its bars to do it.
            let after = loud ? max(0.5, 2 * plan.barB) : 0.5
            end = drop + after
            bTo = plan.bDrop + after
            change = drop
        case .soft:
            end = plan.aEnd + (loud ? max(0.5, 2 * plan.barB) : 0.5)
            bTo = plan.bEntry + (end - plan.aStart)
            change = (plan.aStart + plan.aEnd) / 2
        }
        return (start, end, bTo, change - start)
    }

    /// B's clock against A's for the beat mixes: through A's beats in the window, then easing back to B's own tempo
    /// over four bars.
    static func easing(_ plan: MixPlan4, until end: Double) -> (out: [Double], into: [Double]) {
        let out = plan.mapOut, into = plan.mapIn
        guard out.count >= 2, into.count == out.count else { return ([plan.aStart, end], [plan.bEntry, plan.bEntry + end - plan.aStart]) }
        func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
        let lastOut = Array(out.suffix(9)), lastIn = Array(into.suffix(9))
        let before = (into[1] - into[0]) / (out[1] - out[0])
        let rateEnd = median(zip(lastIn.dropFirst(), lastIn).map { $0 - $1 })
            / median(zip(lastOut.dropFirst(), lastOut).map { $0 - $1 })
        // Two beats at one moment would divide by zero: B then runs at its own speed.
        guard rateEnd.isFinite, rateEnd > 0, before.isFinite else {
            return ([plan.aStart, end], [plan.bEntry, plan.bEntry + end - plan.aStart])
        }
        var resultOut = out, resultIn = into
        var time = out[out.count - 1], place = into[into.count - 1]
        let steps = 64
        for k in 1...steps {
            let step = 4 * plan.bar / Double(steps)
            let speed = rateEnd + (1 - rateEnd) * Double(k) / Double(steps)
            time += step
            place += step * speed
            resultOut.append(time)
            resultIn.append(place)
        }
        resultOut.insert(out[0] - 2, at: 0)
        resultIn.insert(into[0] - 2 * before, at: 0)
        return (resultOut, resultIn)
    }

    // MARK: the mix itself

    /// nil when the plan has no length.
    static func mix(plan: MixPlan4, a: Stems, b: Stems) -> Output? {
        let window = times(plan)
        guard window.start.isFinite, window.end.isFinite, window.bTo.isFinite else { return nil }
        let count = Int(((window.end - window.start) * rate).rounded())
        guard count > 4 * joint else { return nil }
        let clock = Clock(start: window.start, count: count)
        var aVoice: [Float] = [], bVoice: [Float] = [], out: [Float]
        switch plan.style {
        case .soft: (out, aVoice, bVoice) = soft(plan, a, b, clock)
        case .mashupWords: (out, aVoice, bVoice) = words(plan, a, b, clock)
        case .mashupMusic: (out, aVoice, bVoice) = music(plan, a, b, clock)
        case .acapella: (out, aVoice, bVoice) = acapella(plan, a, b, clock)
        case .beatMix, .voiceOverBeat: (out, aVoice, bVoice) = beatLaid(plan, a, b, clock)
        }
        limit(&out)
        // The joints: A's own samples at the start, B's own at the end, each blended into the mix over 20 ms.
        let first = sum(taken(a.voice, a, from: window.start, frames: 2 * joint), taken(a.music, a, from: window.start, frames: 2 * joint))
        let tailStart = window.bTo - Double(2 * joint) / rate
        let last = sum(taken(b.voice, b, from: tailStart, frames: 2 * joint), taken(b.music, b, from: tailStart, frames: 2 * joint))
        for i in 0..<2 * joint {
            let into = i < joint ? Float(1) : 1 - Float(i - joint) / Float(joint)
            let from = i >= joint ? Float(1) : Float(i) / Float(joint)
            let end = count - 2 * joint + i
            for c in 0..<2 {
                out[i * 2 + c] = out[i * 2 + c] * (1 - into) + first[i * 2 + c] * into
                out[end * 2 + c] = out[end * 2 + c] * (1 - from) + last[i * 2 + c] * from
            }
        }
        return Output(samples: out, aVoice: aVoice, bVoice: bVoice, aFrom: window.start, bTo: window.bTo,
                      handOver: window.handOver)
    }

    /// The output's clock in A's seconds.
    private struct Clock {
        var start: Double
        var count: Int
        func time(_ n: Int) -> Double { start + Double(n) / BridgeRenderer.rate }
        func index(_ time: Double) -> Int { max(0, min(count, Int(((time - start) * BridgeRenderer.rate).rounded()))) }
    }

    /// `frames` of a stem from a time of its file; silence outside it.
    private static func taken(_ values: [Float], _ stems: Stems, from: Double, frames: Int) -> [Float] {
        var result = [Float](repeating: 0, count: max(0, frames) * 2)
        let offset = Int(((from - stems.start) * rate).rounded())
        let have = values.count / 2
        for i in 0..<max(0, frames) where offset + i >= 0 && offset + i < have {
            result[i * 2] = values[(offset + i) * 2]
            result[i * 2 + 1] = values[(offset + i) * 2 + 1]
        }
        return result
    }

    private static func sum(_ a: [Float], _ b: [Float]) -> [Float] {
        var result = a
        for i in 0..<min(a.count, b.count) { result[i] += b[i] }
        return result
    }

    private static func add(_ source: [Float], to target: inout [Float], gain: (Int) -> Float) {
        for i in 0..<min(source.count, target.count) / 2 {
            let g = gain(i)
            target[i * 2] += source[i * 2] * g
            target[i * 2 + 1] += source[i * 2 + 1] * g
        }
    }

    private static func scaled(_ source: [Float], _ gain: (Int) -> Float) -> [Float] {
        var result = [Float](repeating: 0, count: source.count)
        add(source, to: &result, gain: gain)
        return result
    }

    /// Piecewise-linear through (times[i], values[i]), held outside.
    private static func ramp(_ time: Double, _ times: [Double], _ values: [Float]) -> Float {
        guard let first = times.first, time > first else { return values[0] }
        for i in 1..<times.count where time <= times[i] {
            let span = times[i] - times[i - 1]
            let f = span > 0 ? Float((time - times[i - 1]) / span) : 1
            return values[i - 1] + (values[i] - values[i - 1]) * f
        }
        return values[values.count - 1]
    }

    /// Linear interpolation of a map, running on at the rate of one outside it.
    static func mapped(_ time: Double, _ out: [Double], _ into: [Double]) -> Double {
        guard let first = out.first, let last = out.last, out.count == into.count else { return time }
        if time <= first { return into[0] - (first - time) }
        if time >= last { return into[into.count - 1] + (time - last) }
        var low = 0, high = out.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if out[middle] <= time { low = middle } else { high = middle }
        }
        let span = out[high] - out[low]
        return into[low] + (into[high] - into[low]) * (span > 0 ? (time - out[low]) / span : 0)
    }

    /// Linkwitz-Riley at 150 Hz, run forward: what is below and what is above.
    static func bands(_ input: [Float]) -> (low: [Float], high: [Float]) {
        func filtered(_ highPass: Bool) -> [Float] {
            let w = 2 * Double.pi * 150 / rate, c = cos(w), alpha = sin(w) / (2 * 0.7071)
            let a0 = 1 + alpha
            let b0 = (highPass ? (1 + c) / 2 : (1 - c) / 2) / a0
            let b1 = (highPass ? -(1 + c) : 1 - c) / a0
            let a1 = -2 * c / a0, a2 = (1 - alpha) / a0
            var result = input
            for channel in 0..<2 {
                for _ in 0..<2 {
                    var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
                    var i = channel
                    while i < result.count {
                        let x = Double(result[i])
                        let y = b0 * x + b1 * x1 + b0 * x2 - a1 * y1 - a2 * y2
                        x2 = x1; x1 = x; y2 = y1; y1 = y
                        result[i] = Float(y)
                        i += 2
                    }
                }
            }
            return result
        }
        return (filtered(false), filtered(true))
    }

    /// Repeats of `tail`, each `delay` frames after the one before and `decay` as loud.
    private static func echo(_ tail: [Float], delay: Int, decay: Float, repeats: Int, into out: inout [Float]) {
        guard delay > 0 else { return }
        var level: Float = 1
        for k in 1...repeats {
            let shift = k * delay * 2
            if shift < out.count {
                for i in shift..<out.count where i - shift < tail.count { out[i] += tail[i - shift] * level }
            }
            level *= decay
        }
    }

    /// Blocks of 10 ms held under −1 dBFS: the gain falls at once, one block ahead, and comes back over 200 ms.
    static func limit(_ samples: inout [Float], ceiling: Float = 0.89) {
        let block = Int(rate / 100)
        let frames = samples.count / 2
        guard frames > 0 else { return }
        let blocks = (frames + block - 1) / block
        var want = (0..<blocks).map { b -> Float in
            var peak: Float = 0
            for i in (b * block * 2)..<min(samples.count, (b + 1) * block * 2) { peak = max(peak, abs(samples[i])) }
            return min(1, ceiling / max(peak, 1e-9))
        }
        for b in 0..<max(0, blocks - 1) { want[b] = min(want[b], want[b + 1]) }
        let release = Float(exp(-1.0 / 20))
        var current: Float = 1
        let gains = want.map { target -> Float in
            current = target < current ? target : target + (current - target) * release
            return current
        }
        for i in 0..<frames {
            let at = (Float(i) - Float(block) / 2) / Float(block)
            let low = max(0, min(blocks - 1, Int(at.rounded(.down))))
            let high = min(blocks - 1, low + 1)
            let f = max(0, min(1, at - Float(low)))
            let gain = gains[low] + (gains[high] - gains[low]) * f
            // Between two blocks' gains the peak of either could slip through: held at the ceiling.
            for c in 0..<2 { samples[i * 2 + c] = max(-ceiling, min(ceiling, samples[i * 2 + c] * gain)) }
        }
    }

    private static func decibels(_ value: Float) -> Float { pow(10, value / 20) }

    /// The gain on B at `time`: its own matched level, and back to 1 by the end of the bridge when there is time.
    private static func levelled(_ time: Double, from: Double, end: Double, gain: Float) -> Float {
        ramp(time, [from, end - Double(2 * joint) / rate], [gain, end - from > 1 ? 1 : gain])
    }

    // MARK: the styles

    private static func soft(_ plan: MixPlan4, _ a: Stems, _ b: Stems, _ clock: Clock) -> ([Float], [Float], [Float]) {
        let n = clock.count, s = plan.aStart, e = plan.aEnd
        let end = clock.time(n)
        let leaving = sum(taken(a.voice, a, from: clock.start, frames: n), taken(a.music, a, from: clock.start, frames: n))
        let k = clock.index(s)
        var coming = [Float](repeating: 0, count: n * 2)
        let part = sum(taken(b.voice, b, from: plan.bEntry, frames: n - k), taken(b.music, b, from: plan.bEntry, frames: n - k))
        coming.replaceSubrange(k * 2..<n * 2, with: part)
        let low = bands(leaving), high = bands(coming)
        let gain = decibels(plan.gainDb)
        func progress(_ i: Int) -> Float { max(0, min(1, Float((clock.time(i) - s) / (e - s)))) }
        let hold = plan.hold.map { progress(clock.index($0)) } ?? 0
        func level(_ i: Int, rising: Bool) -> Float {
            if hold > 0.05 { return MixCurves.level(progress(i), rising: rising, hold: hold) }
            return rising ? sin(progress(i) * .pi / 2) : cos(progress(i) * .pi / 2)
        }
        // One bass at a time: A's lows leave and B's come in over half a second in the middle, or after A's words.
        let middle = plan.hold ?? (s + e) / 2
        func swap(_ i: Int) -> Float { max(0, min(1, Float((clock.time(i) - middle) / 0.5 + 0.5))) }
        var out = [Float](repeating: 0, count: n * 2)
        add(low.high, to: &out) { level($0, rising: false) }
        add(low.low, to: &out) { 1 - swap($0) }
        func own(_ i: Int) -> Float { levelled(clock.time(i), from: e, end: end, gain: gain) }
        add(high.high, to: &out) { level($0, rising: true) * own($0) }
        add(high.low, to: &out) { i in clock.time(i) >= s ? swap(i) * own(i) : 0 }
        let silent = [Float](repeating: 0, count: n * 2)
        return (out, silent, silent)
    }

    /// B's words over A's music; A's music falls away over the last beat and B comes in whole on the drop.
    private static func words(_ plan: MixPlan4, _ a: Stems, _ b: Stems, _ clock: Clock) -> ([Float], [Float], [Float]) {
        let n = clock.count, s = plan.aStart, e = plan.aEnd, beat = plan.bar / 4, end = clock.time(n)
        let voiceA = bands(taken(a.voice, a, from: clock.start, frames: n))
        let rest = sum(taken(a.music, a, from: clock.start, frames: n), voiceA.low)
        let split = bands(rest)
        var bed = split.high
        // A's bass leaves in the last two bars so that the drop lands; on a chorus there is no drop to land, it stays
        // and leaves with the rest.
        add(split.low, to: &bed) {
            plan.reason == "chorus" ? 1 : ramp(clock.time($0), [e - 2 * plan.bar, e - beat], [1, 0])
        }
        var out = [Float](repeating: 0, count: n * 2)
        let ke = clock.index(e)
        func music(_ i: Int) -> Float { i < ke ? ramp(clock.time(i), [e - beat, e], [1, 0]) : 0 }
        add(bed, to: &out, gain: music)
        let aVoice = scaled(voiceA.high) { i in i < ke ? ramp(clock.time(i), [s - beat, s], [1, 0]) : 0 }
        add(aVoice, to: &out) { _ in 1 }

        // B's words, pulled onto A's beats.
        let k0 = clock.index(s), m = ke - k0
        let gain = decibels(plan.gainDb)
        let high = bands(b.voice).high
        var words = Wsola.pitched(high, channels: 2, outputFrames: m, semitones: plan.shift) { u in
            mapped(s + u, plan.mapOut, plan.mapIn) - b.start
        }
        let fade = Int(0.02 * rate)
        for i in 0..<min(fade, words.count / 2) {
            let f = Float(i) / Float(fade)
            words[i * 2] *= f
            words[i * 2 + 1] *= f
        }
        var bVoice = [Float](repeating: 0, count: n * 2)
        for i in 0..<words.count where k0 * 2 + i < bVoice.count { bVoice[k0 * 2 + i] = words[i] * gain }
        add(bVoice, to: &out) { _ in 1 }

        // B whole, from its drop.
        let full = sum(taken(b.voice, b, from: plan.bDrop, frames: n - ke), taken(b.music, b, from: plan.bDrop, frames: n - ke))
        for i in 0..<full.count / 2 {
            let level = levelled(clock.time(ke + i), from: e, end: end, gain: gain)
            for c in 0..<2 { out[(ke + i) * 2 + c] += full[i * 2 + c] * level }
        }
        return (out, aVoice, bVoice)
    }

    /// A's words over B's music before its drop.
    private static func music(_ plan: MixPlan4, _ a: Stems, _ b: Stems, _ clock: Clock) -> ([Float], [Float], [Float]) {
        let n = clock.count, s = plan.aStart, beat = plan.bar / 4, end = clock.time(n)
        let length = plan.bDrop - plan.bFrom, drop = s + length
        var out = sum(taken(a.voice, a, from: clock.start, frames: n), taken(a.music, a, from: clock.start, frames: n))
        out = scaled(out) { ramp(clock.time($0), [s - beat, s], [1, 0]) }
        let gain = decibels(plan.gainDb)
        let k0 = clock.index(s), ke = clock.index(drop)
        let below = bands(taken(b.voice, b, from: plan.bFrom, frames: ke - k0)).low
        var intro = sum(taken(b.music, b, from: plan.bFrom, frames: ke - k0), below)
        for i in intro.indices { intro[i] *= gain }
        // B's intro is often quiet: brought up to 3 dB under what A was just at, by 6 dB at most.
        let before = sum(taken(a.voice, a, from: s - 8, frames: Int(8 * rate)), taken(a.music, a, from: s - 8, frames: Int(8 * rate)))
        let lift = min(6, max(0, VocalSplitter.level(before[...]) - 3 - VocalSplitter.level(intro[...])))
        for i in 0..<intro.count where k0 * 2 + i < out.count { out[k0 * 2 + i] += intro[i] * decibels(lift) }
        let full = sum(taken(b.voice, b, from: plan.bDrop, frames: n - ke), taken(b.music, b, from: plan.bDrop, frames: n - ke))
        var bVoice = [Float](repeating: 0, count: n * 2)
        let after = taken(b.voice, b, from: plan.bDrop, frames: n - ke)
        for i in 0..<full.count / 2 {
            let level = levelled(clock.time(ke + i), from: drop, end: end, gain: gain)
            for c in 0..<2 {
                out[(ke + i) * 2 + c] += full[i * 2 + c] * level
                bVoice[(ke + i) * 2 + c] = after[i * 2 + c] * level
            }
        }
        // A's words, pulled onto B's beats.
        let m = ke - k0
        let high = bands(a.voice).high
        var words = Wsola.pitched(high, channels: 2, outputFrames: m, semitones: plan.shift) { u in
            mapped(plan.bFrom + u, plan.mapOut, plan.mapIn) - a.start
        }
        let fade = Int(0.03 * rate)
        for i in 0..<min(fade, words.count / 2) {
            let at = words.count / 2 - 1 - i
            let f = Float(i) / Float(fade)
            words[at * 2] *= f
            words[at * 2 + 1] *= f
        }
        var aVoice = [Float](repeating: 0, count: n * 2)
        for i in 0..<words.count where k0 * 2 + i < aVoice.count { aVoice[k0 * 2 + i] = words[i] }
        add(aVoice, to: &out) { _ in 1 }
        return (out, aVoice, bVoice)
    }

    /// A's last sung phrase, stretched onto B's beat, over B's music; B plays at its own tempo.
    private static func acapella(_ plan: MixPlan4, _ a: Stems, _ b: Stems, _ clock: Clock) -> ([Float], [Float], [Float]) {
        let n = clock.count, s = plan.aStart, beat = plan.bar / 4, end = clock.time(n)
        let split = bands(taken(a.voice, a, from: clock.start, frames: n))
        let rest = sum(taken(a.music, a, from: clock.start, frames: n), split.low)
        var out = scaled(rest) { ramp(clock.time($0), [s - beat, s], [1, 0]) }
        // A's music leaves with a short echo.
        let tail = scaled(rest) { i in clock.time(i) >= s - beat && clock.time(i) < s ? 0.5 : 0 }
        echo(tail, delay: Int(beat * rate), decay: 0.45, repeats: 4, into: &out)
        let lead = scaled(split.high) { clock.time($0) < s ? 1 : 0 }
        add(lead, to: &out) { _ in 1 }

        let k0 = clock.index(s)
        let voiceEnd = s + ((plan.mapOut.last ?? plan.bEntry) - plan.bEntry)
        let kv = clock.index(voiceEnd)
        let gain = decibels(plan.gainDb)
        let music = taken(b.music, b, from: plan.bEntry, frames: n - k0)
        let sung = taken(b.voice, b, from: plan.bEntry, frames: n - k0)
        var bVoice = [Float](repeating: 0, count: n * 2)
        for i in 0..<music.count / 2 {
            let at = k0 + i
            let level = levelled(clock.time(at), from: voiceEnd, end: end, gain: gain)
            for c in 0..<2 {
                out[at * 2 + c] += music[i * 2 + c] * level
                if at >= kv { bVoice[at * 2 + c] = sung[i * 2 + c] * level }
            }
        }
        add(bVoice, to: &out) { _ in 1 }

        // A's voice: B's clock to A's time through the beat maps.
        let m = kv - k0 + Int(0.05 * rate)
        let high = bands(a.voice).high
        var phrase = Wsola.stretch(high, channels: 2, outputFrames: m) { u in
            mapped(plan.bEntry + u, plan.mapOut, plan.mapIn) - a.start
        }
        let fade = Int(0.03 * rate)
        for i in 0..<min(fade, phrase.count / 2) {
            let at = phrase.count / 2 - 1 - i
            let f = Float(i) / Float(fade)
            phrase[at * 2] *= f
            phrase[at * 2 + 1] *= f
        }
        var carried = [Float](repeating: 0, count: n * 2)
        for i in 0..<phrase.count where k0 * 2 + i < carried.count { carried[k0 * 2 + i] = phrase[i] }
        add(carried, to: &out) { _ in 1 }
        let lastBeat = plan.barB / 4
        let echoed = scaled(carried) { i in clock.time(i) >= voiceEnd - lastBeat && clock.time(i) < voiceEnd ? 0.5 : 0 }
        echo(echoed, delay: Int(lastBeat * rate), decay: 0.45, repeats: 6, into: &out)
        return (out, sum(lead, carried), bVoice)
    }

    /// Eight bars of A over B's beat, B's beats pulled onto A's, then B eases back to its own tempo.
    private static func beatLaid(_ plan: MixPlan4, _ a: Stems, _ b: Stems, _ clock: Clock) -> ([Float], [Float], [Float]) {
        let n = clock.count, s = plan.aStart, e = plan.aEnd, beat = plan.bar / 4, end = clock.time(n)
        let over = plan.style == .voiceOverBeat
        var aVoice = taken(a.voice, a, from: clock.start, frames: n)
        var aRest = taken(a.music, a, from: clock.start, frames: n)
        if over {
            let split = bands(aVoice)
            aRest = sum(aRest, split.low)
            aVoice = split.high
        }
        let map = easing(plan, until: end)
        let k0 = clock.index(s)
        let full = sum(b.voice, b.music)
        let stretched = Wsola.stretch([full, b.voice, b.music], channels: 2, outputFrames: n - k0) { u in
            mapped(s + u, map.out, map.into) - b.start
        }
        func placed(_ values: [Float]) -> [Float] {
            var result = [Float](repeating: 0, count: n * 2)
            for i in 0..<values.count where k0 * 2 + i < result.count { result[k0 * 2 + i] = values[i] }
            return result
        }
        let bFull = placed(stretched[0]), bSung = placed(stretched[1]), bRest = placed(stretched[2])

        let fifth = s + 4 * plan.bar
        let gain = decibels(plan.gainDb)
        func coming(_ i: Int) -> Float {
            let time = clock.time(i)
            if time < s { return 0 }
            let own = levelled(time, from: e, end: end, gain: gain)
            return time < fifth ? ramp(time, [s, s + 2 * plan.bar, fifth], [0, 0.6, 1]) * own : own
        }
        let musicOut: (Int) -> Float, voiceOut: (Int) -> Float
        let restOnly: Bool
        if over {
            musicOut = { Self.ramp(clock.time($0), [fifth - beat, fifth], [1, 0]) }
            voiceOut = { Self.ramp(clock.time($0), [e - 0.03, e], [1, 0]) }
            restOnly = true
        } else {
            musicOut = { Self.ramp(clock.time($0), [fifth, e], [1, 0]) }
            voiceOut = plan.voiceA < 1 ? { Self.ramp(clock.time($0), [fifth, e], [1, 0]) }
                : { Self.ramp(clock.time($0), [s, fifth], [1, 0]) }
            restOnly = plan.voiceB > 0
        }
        // B's voice: at the window's end; where A's voice is gone by bar 5 and B plays without its own, from bar 5.
        let back = !over && plan.voiceA >= 1 ? fifth : e
        func sungGain(_ i: Int) -> Float {
            if !restOnly { return coming(i) }
            return clock.time(i) >= back ? levelled(clock.time(i), from: e, end: end, gain: gain) : 0
        }
        let low = bands(aRest), comingBands = bands(restOnly ? bRest : bFull)
        func swapped(_ i: Int) -> Float { max(0, min(1, Float((clock.time(i) - fifth) / beat))) }
        var out = [Float](repeating: 0, count: n * 2)
        add(low.low, to: &out) { musicOut($0) * (1 - swapped($0)) }
        add(low.high, to: &out, gain: musicOut)
        let heardA = scaled(aVoice, voiceOut)
        add(heardA, to: &out) { _ in 1 }
        add(comingBands.low, to: &out) { coming($0) * swapped($0) }
        add(comingBands.high, to: &out, gain: coming)
        var heardB = scaled(bSung, sungGain)
        if restOnly { add(heardB, to: &out) { _ in 1 } }
        if over {
            let tail = scaled(aVoice) { i in clock.time(i) >= e - beat && clock.time(i) < e ? 0.5 : 0 }
            echo(tail, delay: Int(beat * rate), decay: 0.45, repeats: 6, into: &out)
        }
        if !restOnly { heardB = scaled(bSung, coming) }
        return (out, heardA, heardB)
    }

    // MARK: the file

    private static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("MixBridges", isDirectory: true)
    }

    /// Bridges older than ten minutes go.
    private static func sweep() {
        let manager = FileManager.default
        let files = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files {
            let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if date < Date(timeIntervalSinceNow: -600) { try? manager.removeItem(at: file) }
        }
    }

    static func write(_ samples: [Float]) -> URL? {
        sweep()
        let frames = samples.count / 2
        guard frames > 0, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let data = buffer.floatChannelData else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        for i in 0..<frames {
            data[0][i] = samples[i * 2]
            data[1][i] = samples[i * 2 + 1]
        }
        let url = folder.appendingPathComponent(UUID().uuidString + ".caf")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            try file.write(from: buffer)
        } catch { return nil }
        return url
    }
}
