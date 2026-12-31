import AVFoundation

/// Plays an `AlbumTimeline`: one renderer on one clock, fed from its own queue, so the songs of a run meet with no
/// gap whatever the main thread is doing. Every callback comes on the main thread.
final class AlbumRenderer: @unchecked Sendable {
    /// How far ahead of the sound the renderer is fed: the equalizer's sliders are heard after this, and a phone
    /// that leaves the feeding queue without a turn for less than this is not heard.
    static let ahead = 2.0

    /// The song of the run that has begun to sound.
    var onAdvance: ((Int) -> Void)?
    var onTime: ((Double) -> Void)?
    var onEnd: (() -> Void)?
    /// The renderer or a file gave up: the song goes on the ordinary way. Once.
    var onFail: ((String) -> Void)?

    private let audio = AVSampleBufferAudioRenderer()
    private let clock = AVSampleBufferRenderSynchronizer()
    private let queue = DispatchQueue(label: "album.feed", qos: .userInteractive)
    private let timeline: AlbumTimeline
    /// Where in its file the first song was begun.
    private let offset: Double
    // Of the queue.
    private var timer: DispatchSourceTimer?
    private var announced = 0
    private var endSet = false
    private var failed = false
    // Of the main thread.
    private var observers: [Any] = []
    private var periodic: Any?
    private var flushed: NSObjectProtocol?
    private var song = 0
    private var startFrame = 0

    var volume: Float {
        get { audio.volume }
        set { audio.volume = newValue }
    }

    init(first: AlbumReader, from: Double, processor: EqualizerAudioTap?) {
        offset = from
        timeline = AlbumTimeline(first: first, process: processor.map { tap in
            { (samples: inout [Float]) in AlbumRenderer.run(tap, on: &samples) }
        })
        clock.addRenderer(audio)
    }

    private static func run(_ tap: EqualizerAudioTap, on samples: inout [Float]) {
        let channels = AlbumReader.channels, frames = samples.count / channels
        samples.withUnsafeMutableBytes { bytes in
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: UInt32(channels), mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress))
            withUnsafeMutablePointer(to: &list) {
                tap.process(UnsafeMutableAudioBufferListPointer($0), frames: frames)
            }
        }
    }

    /// Begins to sound at `hostTime`, or as soon as it can.
    @MainActor func start(at hostTime: CMTime? = nil, playing: Bool = true) {
        flushed = NotificationCenter.default.addObserver(
            forName: .AVSampleBufferAudioRendererWasFlushedAutomatically, object: audio, queue: .main) { [weak self] _ in
                self?.fail("flushed")
            }
        periodic = clock.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
                                                 queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.onTime?(self.position)
            }
        }
        queue.sync { feed() }
        if let hostTime {
            clock.setRate(playing ? 1 : 0, time: .zero, atHostTime: hostTime)
        } else {
            clock.setRate(playing ? 1 : 0, time: .zero)
        }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(100), repeating: .milliseconds(100))
        timer.setEventHandler { [weak self] in self?.feed() }
        timer.resume()
        self.timer = timer
    }

    /// Where the sounding song is, in seconds of its file.
    @MainActor var position: Double {
        let since = clock.currentTime().seconds - Double(startFrame) / timeline.rate
        return max(0, since) + (song == 0 ? offset : 0)
    }

    /// The song of the run that sounds now.
    @MainActor var index: Int { song }

    /// false: another rate; the run ends before this song.
    func append(_ reader: AlbumReader) -> Bool {
        queue.sync {
            guard !failed, timeline.append(reader) else { return false }
            return true
        }
    }

    var songs: Int { queue.sync { timeline.count } }

    func pause() { clock.rate = 0 }

    func resume() { clock.setRate(1, time: clock.currentTime()) }

    /// Silences it and lets everything go. Gives the position it was at.
    @MainActor @discardableResult
    func stop() -> Double {
        let reached = position
        clock.rate = 0
        queue.sync {
            failed = true
            timer?.cancel()
            timer = nil
        }
        audio.flush()
        observers.forEach { clock.removeTimeObserver($0) }
        observers = []
        if let periodic { clock.removeTimeObserver(periodic) }
        periodic = nil
        if let flushed { NotificationCenter.default.removeObserver(flushed) }
        flushed = nil
        return reached
    }

    /// Of the queue: tops the renderer up and tells the main thread about new songs.
    private func feed() {
        guard !failed else { return }
        if audio.status == .failed { return fail(audio.error.map { "\(($0 as NSError).code)" } ?? "failed") }
        let now = clock.currentTime().seconds
        do {
            while audio.isReadyForMoreMediaData, !timeline.ended,
                  Double(timeline.frames) / timeline.rate - now < AlbumRenderer.ahead,
                  let buffer = try timeline.nextBuffer() {
                audio.enqueue(buffer)
                #if DEBUG
                trace(buffer)
                #endif
                endSet = false
            }
        } catch {
            return fail("read")
        }
        while announced < timeline.marks.count {
            let mark = timeline.marks[announced]
            announced += 1
            if announced > 1 {
                watch(mark)
                #if DEBUG
                if SoundTrace.shared.enabled {
                    SoundTrace.shared.joint(album: clock.timebase, at: timeline.time(mark.frame).seconds)
                }
                #endif
            }
        }
        if timeline.ended && !endSet {
            endSet = true
            watchEnd(timeline.frames)
        }
    }

    #if DEBUG
    /// For the sound tests: the level of every 10 ms handed over, and where the clock stood then.
    private func trace(_ buffer: CMSampleBuffer) {
        guard SoundTrace.shared.enabled, let block = CMSampleBufferGetDataBuffer(buffer) else { return }
        var samples = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
        samples.withUnsafeMutableBytes { bytes in
            if let base = bytes.baseAddress {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes.count, destination: base)
            }
        }
        let start = CMSampleBufferGetPresentationTimeStamp(buffer).seconds, fed = clock.currentTime().seconds
        let channels = AlbumReader.channels, size = Int(timeline.rate / 100) * channels
        for from in stride(from: 0, to: samples.count, by: size) {
            let part = samples[from..<min(samples.count, from + size)]
            let rms = (part.reduce(0) { $0 + $1 * $1 } / Float(part.count)).squareRoot()
            SoundTrace.shared.add(album: clock.timebase, block: SoundTrace.Fed(
                at: start + Double(from / channels) / timeline.rate,
                seconds: Double(part.count / channels) / timeline.rate,
                db: 20 * log10(max(rms, 1e-9)), fed: fed))
        }
    }
    #endif

    private func watch(_ mark: AlbumTimeline.Mark) {
        let time = NSValue(time: timeline.time(mark.frame))
        DispatchQueue.main.async { [weak self] in
            guard let self, self.flushed != nil else { return }
            self.observers.append(self.clock.addBoundaryTimeObserver(forTimes: [time], queue: .main) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.song < mark.song else { return }
                    self.song = mark.song
                    self.startFrame = mark.frame
                    Diag.log("joint", ["by": "album", "path": "renderer", "src": mark.trim.source,
                                       "basis": "pcm", "silentMs": "\(mark.silentMs)",
                                       "lowerBound": mark.measuringHead ? "1" : "0",
                                       "extraMs": mark.extraMs.map { String($0) } ?? "unknown",
                                       "trim": "\(mark.trim.skip)", "step": String(format: "%.4f", mark.step)])
                    self.onAdvance?(mark.song)
                }
            })
        }
    }

    private func watchEnd(_ frame: Int) {
        let time = NSValue(time: timeline.time(frame))
        DispatchQueue.main.async { [weak self] in
            guard let self, self.flushed != nil else { return }
            self.observers.append(self.clock.addBoundaryTimeObserver(forTimes: [time], queue: .main) { [weak self] in
                guard let self else { return }
                // A song appended since makes this an ordinary place in the stream.
                let over = self.queue.sync { self.timeline.ended && self.timeline.frames == frame }
                if over { MainActor.assumeIsolated { self.onEnd?() } }
            })
        }
    }

    private func fail(_ why: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let told = self.onFail else { return }
            self.onFail = nil
            Diag.log("album", ["fail": why])
            told(why)
        }
    }
}
