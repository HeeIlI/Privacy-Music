import Foundation

/// Where the beats are: a tempo from the onsets' autocorrelation, then dynamic programming (Ellis 2007).
enum BeatTracker {
    struct Result: Equatable, Sendable {
        var beats: [Double]
        var bpm: Double
        var confidence: Float
        static let none = Result(beats: [], bpm: 0, confidence: 0)
    }

    static func track(_ features: AudioFeatures) -> Result {
        let fps = AudioFeatures.framesPerSecond
        let count = features.flux.count
        guard count > Int(fps * 8), spread(features.flux) > 0.01 else { return .none }
        // Rises of the whole spectrum alone follow the off-beat hats (noise fills hundreds of bins, a kick a few):
        // the rises under 150 Hz count as much, and those are on the beat.
        let low = features.low
        let rises = (0..<count).map { $0 > 0 && $0 < low.count ? max(0, low[$0] - low[$0 - 1]) : 0 }
        let onset = normalised(zip(normalised(features.flux), normalised(rises)).map(+))

        let shortest = Int(fps * 60 / 200), longest = Int((fps * 60 / 60).rounded(.up))
        var correlation = [Float](repeating: 0, count: 2 * longest + 2)
        for lag in max(1, shortest / 2)..<correlation.count where lag < count {
            var sum: Float = 0
            for i in lag..<count { sum += onset[i] * onset[i - lag] }
            correlation[lag] = sum / Float(count - lag)
        }
        var best = 0
        var bestScore = -Float.infinity
        for lag in shortest...longest {
            // Leaning towards 120 beats a minute, so that half and double speed lose.
            let octaves = log2(fps * 60 / Double(lag) / 120) / 0.9
            let score = correlation[lag] * Float(exp(-0.5 * octaves * octaves))
            if score > bestScore { bestScore = score; best = lag }
        }
        guard best > 1 else { return .none }
        var period = refined(correlation, at: best)
        var bpm = fps * 60 / period
        if bpm < 75, correlation[max(1, Int((period / 2).rounded()))] > 0.1 { period /= 2; bpm *= 2 }
        else if bpm > 165, Int((period * 2).rounded()) < correlation.count { period *= 2; bpm /= 2 }

        let beats = path(onset, period: period)
        guard beats.count >= 8 else { return .none }
        var times = beats.map { attack(features, near: AudioFeatures.time(ofFrame: $0)) }
        times = times.enumerated().filter { $0.offset == 0 || $0.element > times[$0.offset - 1] + 0.1 }.map(\.element)
        times = withOpening(times)

        let intervals = zip(times.dropFirst(), times).map { $0 - $1 }
        guard !intervals.isEmpty else { return .none }
        let median = intervals.sorted()[intervals.count / 2]
        guard median > 0 else { return .none }
        let steady = Float(intervals.filter { abs($0 - median) < 0.05 * median }.count) / Float(intervals.count)
        let lag = min(correlation.count - 1, max(1, Int(period.rounded())))
        let contrast = max(0, min(1, correlation[lag] / 0.3))
        // The median of the intervals is one of the analysis steps, up to 0.3 % off; a line through all the beats
        // is not.
        let seconds = Self.period(of: times[...], median: median)
        return Result(beats: times, bpm: 60 / seconds, confidence: steady * contrast)
    }

    /// Seconds of a beat: the slope of the least-squares line of time over beat number. A gap in the chain counts
    /// as the beats it spans; a time that fits no whole beat is left out. `median` is the answer for too few beats.
    static func period(of times: ArraySlice<Double>, median: Double) -> Double {
        guard times.count >= 8, median > 0, var last = times.first else { return median }
        var number = 0.0
        var points: [(x: Double, y: Double)] = [(0, last)]
        for time in times.dropFirst() {
            let steps = (time - last) / median
            let whole = steps.rounded()
            guard whole >= 1, abs(steps - whole) <= 0.1 * whole else { continue }
            number += whole
            points.append((number, time))
            last = time
        }
        guard points.count >= 8 else { return median }
        let count = Double(points.count)
        let meanX = points.reduce(0) { $0 + $1.x } / count, meanY = points.reduce(0) { $0 + $1.y } / count
        var over = 0.0, under = 0.0
        for point in points {
            over += (point.x - meanX) * (point.y - meanY)
            under += (point.x - meanX) * (point.x - meanX)
        }
        return under > 0 && over > 0 ? over / under : median
    }

    private static func spread(_ values: [Float]) -> Float {
        let mean = values.reduce(0, +) / Float(max(1, values.count))
        return (values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(max(1, values.count))).squareRoot()
    }

    /// Mean 0, deviation 1; all zero where nothing moves.
    private static func normalised(_ values: [Float]) -> [Float] {
        let mean = values.reduce(0, +) / Float(max(1, values.count))
        let deviation = spread(values)
        guard deviation > 1e-9 else { return values.map { _ in 0 } }
        return values.map { ($0 - mean) / deviation }
    }

    /// The first frames stand for 70 ms and later, so an attack right at the start of a song is read late or
    /// missed: it is placed one beat before the second.
    private static func withOpening(_ times: [Double]) -> [Double] {
        guard times.count > 2 else { return times }
        var result = times
        let intervals = zip(times.dropFirst(), times).map { $0 - $1 }.sorted()
        let median = intervals[intervals.count / 2]
        if result[0] < median + 0.15, result[0] - median > -0.1, result[0] - median < 0.15 {
            result.insert(max(0, result[0] - median), at: 0)
        }
        if result[0] < 0.15, result[1] - median > -0.05, abs(result[0] - (result[1] - median)) > 0.01 {
            result[0] = max(0, result[1] - median)
        }
        return result
    }

    /// A parabola through the peak and its neighbours.
    private static func refined(_ values: [Float], at i: Int) -> Double {
        guard i > 0, i + 1 < values.count else { return Double(i) }
        let a = values[i - 1], b = values[i], c = values[i + 1]
        let bend = a - 2 * b + c
        guard bend < 0 else { return Double(i) }
        return Double(i) + Double(max(-0.5, min(0.5, 0.5 * (a - c) / bend)))
    }

    /// The chain of frames that collects the most onset while keeping the period.
    private static func path(_ onset: [Float], period: Double) -> [Int] {
        let tightness: Float = 100
        let from = max(1, Int((period * 0.5).rounded())), to = max(from + 1, Int((period * 2).rounded()))
        let penalty = (from...to).map { lag -> Float in
            let ratio = Float(log(Double(lag) / period))
            return tightness * ratio * ratio
        }
        var score = [Float](repeating: 0, count: onset.count)
        var back = [Int](repeating: -1, count: onset.count)
        for t in onset.indices {
            var bestValue: Float = 0
            var bestFrom = -1
            if t >= from {
                for lag in from...min(to, t) {
                    let value = score[t - lag] - penalty[lag - from]
                    if value > bestValue { bestValue = value; bestFrom = t - lag }
                }
            }
            score[t] = onset[t] + bestValue
            back[t] = bestFrom
        }
        let tail = max(0, onset.count - to)
        guard var at = (tail..<onset.count).max(by: { score[$0] < score[$1] }) else { return [] }
        var result = [at]
        while back[at] >= 0 {
            at = back[at]
            result.append(at)
        }
        return result.reversed()
    }

    /// The steepest rise of the fine loudness within 25 ms of `time`; `time` itself where nothing rises.
    static func attack(_ features: AudioFeatures, near time: Double) -> Double {
        let step = Double(AudioFeatures.fineHop) / AudioFeatures.rate
        let fine = features.fine
        let centre = Int(time / step)
        let reach = Int(0.025 / step)
        var best = 0
        var rise: Float = 0.02
        for i in max(2, centre - reach)..<max(2, min(fine.count - 1, centre + reach + 1)) {
            let value = max(fine[i], fine[i + 1]) - max(fine[i - 1], fine[i - 2])
            if value > rise { rise = value; best = i }
        }
        return best > 0 ? Double(best) * step : time
    }
}
