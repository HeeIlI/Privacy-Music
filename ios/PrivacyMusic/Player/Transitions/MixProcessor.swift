import AVFoundation
import QuartzCore

/// What a song's tap saw in the two seconds after it took over the queue: real silence, not the player's marks.
struct JointWatch: Sendable {
    static let length = 2.0
    /// The longest stretch of silent output where the curve meant the song to be heard.
    private(set) var silentMs = 0.0
    /// The most a block came late by the clock, its own length not counted.
    private(set) var gapMs = 0.0
    /// The longest block seen, so that a report says how often the tap is called.
    private(set) var blockMs = 0.0
    /// The song time went backwards: the sound was prepared anew.
    private(set) var rewound = false
    private(set) var blocks = 0
    private(set) var over = false
    private var run = 0.0
    private var began = 0.0
    private(set) var lastWall = 0.0
    private(set) var lastSeconds = 0.0
    private var lastItem = -1.0

    mutating func block(peak: Float, seconds: Double, wall: Double, itemTime: Double?, gain: Float) {
        // A hole is how late a block came, not the interval itself: blocks of ~4096 frames come every ~93 ms anyway.
        if blocks == 0 { began = wall } else { gapMs = max(gapMs, (wall - lastWall - lastSeconds) * 1000) }
        lastWall = wall
        lastSeconds = seconds
        guard wall - began <= Self.length else { over = true; return }
        blocks += 1
        blockMs = max(blockMs, seconds * 1000)
        if let itemTime {
            if lastItem >= 0 && itemTime < lastItem - 0.005 { rewound = true }
            lastItem = itemTime
        }
        // −80 dB; under a third of its volume the planned fade, not a break, is what makes it quiet.
        if peak < 1e-4 && gain > 0.3 {
            run += seconds
            silentMs = max(silentMs, run * 1000)
        } else {
            run = 0
        }
    }
}

/// Draws a transition's curves into one item's samples. Lives inside that item's audio tap, after the equalizer.
final class MixProcessor: @unchecked Sendable {
    private let mailbox = NSLock()
    private var pending: MixAutomation?
    /// The curves the audio thread let go of: freed by the next `arm`, never on the audio thread.
    private var retired: MixAutomation?
    private var hasUpdate = false
    private var renderedTime = -1.0
    private var watchAsked = false
    private var published = JointWatch()
    // Read and reset atomically with the report, using the existing mailbox.
    private var prepares = 0

    // Used only by the audio callbacks.
    private var automation: MixAutomation?
    private var current = MixParams.neutral
    private var watch: JointWatch?
    /// The filters' state: one block, 16 values each, taken once so that the audio thread never touches an array.
    private let states: UnsafeMutablePointer<Float>
    private var high: MixBiquad, low: MixBiquad, shelf: MixBiquad, mid: MixBiquad, top: MixBiquad
    private var echo: [Float] = []
    private var echoFrames = 0
    private var echoAt = 0
    private var echoLeft = 0
    private static let chunk = 64
    private static let channelLimit = 8

    init() {
        states = .allocate(capacity: 5 * MixBiquad.stateCount)
        states.initialize(repeating: 0, count: 5 * MixBiquad.stateCount)
        high = MixBiquad(z: states)
        low = MixBiquad(z: states + MixBiquad.stateCount)
        shelf = MixBiquad(z: states + 2 * MixBiquad.stateCount)
        mid = MixBiquad(z: states + 3 * MixBiquad.stateCount)
        top = MixBiquad(z: states + 4 * MixBiquad.stateCount)
    }

    deinit { states.deallocate() }

    /// nil returns to the untouched sound (within one block of audio).
    func arm(_ automation: MixAutomation?) {
        mailbox.lock()
        defer { mailbox.unlock() }
        pending = automation
        retired = nil
        hasUpdate = true
    }

    /// The song time of the last block that went through the tap; -1 before the first.
    var lastRenderedTime: Double {
        mailbox.lock()
        defer { mailbox.unlock() }
        return renderedTime
    }

    /// Starts a new count of silences and waits, from the next block on.
    func watchGap() {
        mailbox.lock()
        defer { mailbox.unlock() }
        watchAsked = true
        prepares = 0
        published = JointWatch()
    }

    /// What has been counted since `watchGap`; a wait still going on at `now` counts too.
    func gapReport(now: Double = CACurrentMediaTime())
        -> (silentMs: Double, gapMs: Double, rewound: Bool, blocks: Int, blockMs: Double, prepared: Int) {
        mailbox.lock()
        defer { mailbox.unlock() }
        let waiting = published.blocks > 0 && !published.over
            ? (now - published.lastWall - published.lastSeconds) * 1000 : 0
        return (published.silentMs, max(published.gapMs, waiting), published.rewound, published.blocks,
                published.blockMs, prepares)
    }

    /// Before the first block: the echo's memory (two seconds) is taken here, never on the audio thread.
    func prepare(rate: Double) {
        mailbox.lock()
        prepares &+= 1
        mailbox.unlock()
        echoFrames = rate > 0 ? Int(rate * 2) : 0
        echo = [Float](repeating: 0, count: echoFrames * Self.channelLimit)
        echoAt = 0
        echoLeft = 0
        high.reset(); low.reset(); shelf.reset(); mid.reset(); top.reset()
    }

    /// `itemTime` is nil when the system does not say where the block belongs; the sound is then left as it is.
    func process(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int, rate: Double, itemTime: Double?) {
        guard frames > 0, rate > 0 else { return }
        if mailbox.try() {
            if hasUpdate {
                retired = automation
                automation = pending
                pending = nil
                hasUpdate = false
                // New curves begin where they say, not with a ramp from the untouched sound.
                if let automation, let itemTime, current == .neutral { current = automation.params(at: itemTime) }
            }
            if let itemTime { renderedTime = itemTime }
            if watchAsked {
                watchAsked = false
                watch = JointWatch()
            }
            mailbox.unlock()
        }
        var start = 0
        while start < frames {
            let count = min(Self.chunk, frames - start)
            var target = MixParams.neutral
            var delay = 0.0
            if let automation, let itemTime {
                target = automation.params(at: itemTime + Double(start + count) / rate)
                delay = automation.echoDelay
            }
            apply(buffers, from: start, count: count, rate: rate, to: target, delay: delay)
            start += count
        }
        count(buffers, frames: frames, rate: rate, itemTime: itemTime)
        #if DEBUG
        if SoundTrace.shared.enabled, let itemTime { trace(buffers, frames: frames, rate: rate, at: itemTime) }
        #endif
    }

    /// The block as it leaves the tap, for `watchGap`. Audio thread: nothing is allocated here.
    private func count(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int, rate: Double, itemTime: Double?) {
        guard var counting = watch, !counting.over else { return }
        var peak: Float = 0
        for buffer in buffers {
            guard let data = buffer.mData else { continue }
            let n = min(Int(buffer.mDataByteSize) / MemoryLayout<Float>.size, frames * Int(buffer.mNumberChannels))
            let samples = data.assumingMemoryBound(to: Float.self)
            for i in 0..<n { peak = max(peak, abs(samples[i])) }
        }
        counting.block(peak: peak, seconds: Double(frames) / rate, wall: CACurrentMediaTime(), itemTime: itemTime,
                       gain: current.gain)
        watch = counting
        // Missed when the main thread holds the lock: the next block says it all again.
        if mailbox.try() {
            if !watchAsked { published = counting }
            mailbox.unlock()
        }
    }

    #if DEBUG
    /// The level of the block as it leaves the tap, curves included.
    private func trace(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int, rate: Double, at: Double) {
        var sum: Float = 0, count = 0
        for buffer in buffers {
            guard let data = buffer.mData else { continue }
            let n = min(Int(buffer.mDataByteSize) / MemoryLayout<Float>.size, frames * Int(buffer.mNumberChannels))
            let samples = data.assumingMemoryBound(to: Float.self)
            for i in 0..<n { sum += samples[i] * samples[i] }
            count += n
        }
        SoundTrace.shared.add(item: ObjectIdentifier(self), rms: count > 0 ? (sum / Float(count)).squareRoot() : 0,
                              at: at, seconds: Double(frames) / rate)
    }
    #endif

    private func apply(_ buffers: UnsafeMutableAudioBufferListPointer, from start: Int, count: Int, rate: Double,
                       to target: MixParams, delay: Double) {
        let previous = current
        current = target
        let delayFrames = echoFrames > 1 ? min(echoFrames - 1, Int(delay * rate)) : 0
        if delayFrames > 0 && (previous.echo > 0 || target.echo > 0) { echoLeft = delayFrames * 8 }
        let echoing = delayFrames > 0 && echoLeft > 0
        if previous == .neutral && target == .neutral && !echoing { return }

        high.set(.highPass, value: target.highPass, rate: rate)
        low.set(.lowPass, value: target.lowPass, rate: rate)
        shelf.set(.lowShelf, value: target.bass, rate: rate)
        mid.set(.peaking, value: target.mid, rate: rate)
        top.set(.highShelf, value: target.high, rate: rate)

        let gainStep = (target.gain - previous.gain) / Float(count)
        let dryStep = (target.dry - previous.dry) / Float(count)
        // Copies on the stack: reaching into the object for every sample costs more than the filtering.
        let high = self.high, low = self.low, shelf = self.shelf, mid = self.mid, top = self.top
        let highOn = high.on, lowOn = low.on, shelfOn = shelf.on, midOn = mid.on, topOn = top.on
        var channelBase = 0
        for buffer in buffers {
            let width = max(1, Int(buffer.mNumberChannels))
            guard let data = buffer.mData else { channelBase += width; continue }
            let available = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size / width
            let samples = data.assumingMemoryBound(to: Float.self)
            for offset in 0..<count where start + offset < available {
                let gain = previous.gain + gainStep * Float(offset)
                let dry = previous.dry + dryStep * Float(offset)
                for c in 0..<width {
                    let channel = channelBase + c
                    guard channel < Self.channelLimit else { continue }
                    let index = (start + offset) * width + c
                    var x = samples[index]
                    if highOn { x = high.process(x, channel: channel) }
                    if lowOn { x = low.process(x, channel: channel) }
                    if shelfOn { x = shelf.process(x, channel: channel) }
                    if midOn { x = mid.process(x, channel: channel) }
                    if topOn { x = top.process(x, channel: channel) }
                    var y = x * dry
                    if echoing {
                        let write = (echoAt + offset) % echoFrames
                        let read = (write - delayFrames + echoFrames) % echoFrames
                        let repeated = echo[read * Self.channelLimit + channel]
                        echo[write * Self.channelLimit + channel] = x * target.echo + repeated * 0.5
                        y += repeated
                    }
                    samples[index] = Self.limited(y * gain)
                }
            }
            channelBase += width
        }
        if echoing {
            echoAt = (echoAt + count) % echoFrames
            echoLeft = max(0, echoLeft - count)
        }
    }

    /// A soft knee above −1 dB that never passes −0.5 dB, so that filters, echoes and a boosted song never clip.
    private static func limited(_ x: Float) -> Float {
        let knee: Float = 0.891
        let size = abs(x)
        guard size > knee else { return x }
        let room: Float = 0.943 - knee
        let over = knee + room * tanh((size - knee) / room)
        return x < 0 ? -over : over
    }
}

/// One second-order filter (RBJ cookbook) with the state of up to eight channels.
struct MixBiquad {
    enum Kind { case highPass, lowPass, lowShelf, peaking, highShelf }
    private var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
    static let stateCount = 16
    /// Two values a channel, in the owner's block of memory: copies of the filter share them.
    private let z: UnsafeMutablePointer<Float>
    private(set) var on = false
    private var lastValue: Float = 0
    private var lastRate = 0.0

    init(z: UnsafeMutablePointer<Float>) { self.z = z }

    mutating func reset() {
        for i in 0..<Self.stateCount { z[i] = 0 }
        on = false
    }

    /// `value`: cutoff in hertz for the passes, gain in decibels for the shelves and the bell; 0 switches the filter off.
    mutating func set(_ kind: Kind, value: Float, rate: Double) {
        guard value != 0, value.isFinite else {
            if on { reset() }
            return
        }
        // Most blocks ask for what the filter already is.
        if on && value == lastValue && rate == lastRate { return }
        on = true
        lastValue = value
        lastRate = rate
        let frequency: Double
        switch kind {
        case .highPass, .lowPass: frequency = Double(value)
        case .lowShelf: frequency = 150
        case .peaking: frequency = 1000
        case .highShelf: frequency = 6000
        }
        let w = 2 * Double.pi * min(max(frequency, 10) / rate, 0.45)
        let cosine = cos(w), alpha = sin(w) / (2 * 0.7071)
        let n0, n1, n2, d0, d1, d2: Double
        switch kind {
        case .highPass:
            n0 = (1 + cosine) / 2; n1 = -(1 + cosine); n2 = n0
            d0 = 1 + alpha; d1 = -2 * cosine; d2 = 1 - alpha
        case .lowPass:
            n0 = (1 - cosine) / 2; n1 = 1 - cosine; n2 = n0
            d0 = 1 + alpha; d1 = -2 * cosine; d2 = 1 - alpha
        case .lowShelf:
            let a = pow(10, Double(value) / 40), root = 2 * a.squareRoot() * alpha
            n0 = a * ((a + 1) - (a - 1) * cosine + root)
            n1 = 2 * a * ((a - 1) - (a + 1) * cosine)
            n2 = a * ((a + 1) - (a - 1) * cosine - root)
            d0 = (a + 1) + (a - 1) * cosine + root
            d1 = -2 * ((a - 1) + (a + 1) * cosine)
            d2 = (a + 1) + (a - 1) * cosine - root
        case .peaking:
            let a = pow(10, Double(value) / 40)
            n0 = 1 + alpha * a; n1 = -2 * cosine; n2 = 1 - alpha * a
            d0 = 1 + alpha / a; d1 = -2 * cosine; d2 = 1 - alpha / a
        case .highShelf:
            let a = pow(10, Double(value) / 40), root = 2 * a.squareRoot() * alpha
            n0 = a * ((a + 1) + (a - 1) * cosine + root)
            n1 = -2 * a * ((a - 1) + (a + 1) * cosine)
            n2 = a * ((a + 1) + (a - 1) * cosine - root)
            d0 = (a + 1) - (a - 1) * cosine + root
            d1 = 2 * ((a - 1) - (a + 1) * cosine)
            d2 = (a + 1) - (a - 1) * cosine - root
        }
        b0 = Float(n0 / d0); b1 = Float(n1 / d0); b2 = Float(n2 / d0)
        a1 = Float(d1 / d0); a2 = Float(d2 / d0)
    }

    /// Only when `on`.
    @inline(__always) func process(_ x: Float, channel: Int) -> Float {
        let i = channel * 2
        let y = b0 * x + z[i]
        z[i] = b1 * x - a1 * y + z[i + 1]
        z[i + 1] = b2 * x - a2 * y
        return y
    }
}
