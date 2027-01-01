import AVFoundation
import Foundation
import MediaToolbox

/// Where the sound goes now, so that each output can keep its own equalizer setting.
enum RouteKey {
    static func current() -> (key: String, name: String) {
        let output = AVAudioSession.sharedInstance().currentRoute.outputs.first
        return from(output?.portType, name: output?.portName ?? "")
    }

    static func from(_ port: AVAudioSession.Port?, name: String) -> (key: String, name: String) {
        switch port {
        case .headphones?, .usbAudio?, .lineOut?: return ("wired", T("Навушники"))
        case .bluetoothA2DP?, .bluetoothLE?, .bluetoothHFP?: return ("bt:" + name, name)
        case .airPlay?: return ("airplay", "AirPlay")
        case .carAudio?: return ("car", T("Автомобіль"))
        default: return ("speaker", T("Динамік iPhone"))
        }
    }
}

/// The 10-band equalizer — the same bands, presets and rules as on the phone and the computer: one setting for all
/// songs, its own setting for single songs, and presets of one's own. It runs inside the player (an audio tap only
/// for non-flat curves), so changes are heard at once, for streamed and downloaded songs and files alike.
@MainActor
final class Equalizer: ObservableObject {
    static let shared = Equalizer()
    static let freqs = EqualizerFilter.frequencies
    static let flat = EqualizerFilter.flat
    /// Built-in presets; names are Ukrainian source strings shown through T(). Same values as the other apps.
    /// The screens show `T(name)`; scripts/sync_i18n.py copies only literals, so the names are listed here too.
    static var presetNames: [String] {
        [T("Рівно"), T("Більше басів"), T("Менше басів"), T("Вокал"), T("Високі"), T("Рок"), T("Поп"),
         T("Електронна"), T("Акустика"), T("Тихо вночі")]
    }

    static let presets: [(String, [Float])] = [
        ("Рівно", flat),
        ("Більше басів", [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]),
        ("Менше басів", [-6, -5, -4, -2, 0, 0, 0, 0, 0, 0]),
        ("Вокал", [-2, -2, -1, 0, 2, 3, 3, 2, 0, -1]),
        ("Високі", [0, 0, 0, 0, 0, 1, 2, 4, 5, 6]),
        ("Рок", [4, 3, 2, 0, -1, -1, 1, 2, 3, 4]),
        ("Поп", [-1, 0, 2, 3, 3, 2, 0, -1, -1, -1]),
        ("Електронна", [5, 4, 2, 0, -1, 1, 0, 1, 3, 4]),
        ("Акустика", [3, 2, 1, 1, 2, 2, 3, 2, 2, 1]),
        ("Тихо вночі", [4, 3, 1, 0, 0, 0, 0, 1, 3, 4]),
    ]

    struct RouteSetting: Codable, Equatable { var on: Bool; var gains: [Float] }
    struct State: Codable, Equatable {
        var on = false
        var gains = EqualizerFilter.flat
        var songs: [String: [Float]] = [:]
        var presets: [Preset] = []
        // New fields must stay optional: settings saved by earlier versions have none of them.
        var perRoute: Bool?                     // nil/false = one setting everywhere
        var routes: [String: RouteSetting]?     // "speaker", "wired", "bt:<name>", "airplay", "car"
        var routeNames: [String: String]?
    }
    struct Preset: Codable, Equatable, Hashable { var name: String; var gains: [Float] }

    @Published private(set) var state = State()
    @Published private(set) var route: (key: String, name: String)
    private(set) var songID: String?
    private static let key = "eq"
    private let defaults: UserDefaults
    private let currentRoute: () -> (key: String, name: String)
    private var routeObserver: NSObjectProtocol?

    /// The transition mixer works inside the same tap. An item gets one for it only around a transition: a tap
    /// that does nothing still keeps the processor busy for every block of the song.
    private let mixItems = NSHashTable<AVPlayerItem>.weakObjects()

    private let taps = NSMapTable<AVPlayerItem, EqualizerAudioTap>.weakToWeakObjects()

    /// The processor installed (or being installed) on an item.
    func tap(for item: AVPlayerItem) -> EqualizerAudioTap? { taps.object(forKey: item) }

    init(defaults: UserDefaults = .standard, currentRoute: @escaping () -> (key: String, name: String) = RouteKey.current) {
        self.defaults = defaults
        self.currentRoute = currentRoute
        route = currentRoute()
        if let data = defaults.data(forKey: Self.key), let s = try? JSONDecoder().decode(State.self, from: data) { state = s }
        apply()
        routeObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification,
                                                               object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.routeChanged() }
        }
    }

    deinit {
        if let routeObserver { NotificationCenter.default.removeObserver(routeObserver) }
    }

    func routeChanged() {
        let new = currentRoute()
        guard new.key != route.key || new.name != route.name else { return }
        route = new
        apply()
    }

    var perRoute: Bool { state.perRoute == true }
    /// The switch and curve of "all songs": the current output's own ones when each output has its own.
    var generalOn: Bool { perRoute ? state.routes?[route.key]?.on ?? false : state.on }
    var generalGains: [Float] { perRoute ? state.routes?[route.key]?.gains ?? Self.flat : state.gains }
    /// What sounds now: the song's own curve, else the general one. Nil = no equalizer.
    var effectiveGains: [Float]? {
        songID.flatMap { state.songs[$0] } ?? (generalOn ? generalGains : nil)
    }

    private func update(_ change: (inout State) -> Void) {
        change(&state)
        apply()
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
            self?.flush()
        }
    }

    private var pendingSave: Task<Void, Never>?
    func flush() {
        guard let pendingSave else { return }
        pendingSave.cancel()
        self.pendingSave = nil
        if let data = try? JSONEncoder().encode(state) { defaults.set(data, forKey: Self.key) }
        MusicLibrary.shared.touch()
    }

    private weak var processor: EqualizerAudioTap?
    private weak var boundItem: AVPlayerItem?
    private var install: Task<Void, Never>?

    /// The tap of the next song, installed while it waits, so that it starts without waiting for the equalizer.
    private var waiting: (item: ObjectIdentifier, tap: EqualizerAudioTap, install: Task<Void, Never>)?

    /// The processor of the album renderer, which has no item and no tap: it hears the sliders through this.
    private weak var album: EqualizerAudioTap?

    /// A processor for a run of the album renderer, at `rate`, with what sounds now.
    func albumProcessor(rate: Double) -> EqualizerAudioTap {
        let processor = EqualizerAudioTap()
        processor.set(effectiveGains)
        processor.prepare(.album(rate))
        album = processor
        return processor
    }

    /// Whether every song gets a tap: for the mix, and where a sound test listens through it (on a hot phone there
    /// is no mix, and the test measured nothing).
    private static var everyItem: Bool {
        #if DEBUG
        if SoundTrace.shared.enabled { return true }
        #endif
        return MixSettings.working
    }

    /// The task that puts the tap on the item, nil when it gets none.
    @discardableResult
    func prepare(_ item: AVPlayerItem, song: String) -> Task<Void, Never>? {
        waiting?.install.cancel()
        waiting = nil
        let gains = state.songs[song] ?? (generalOn ? generalGains : nil)
        // The coming song of a possible mix gets its tap while it waits.
        if Self.everyItem { mixItems.add(item) }
        guard Self.audible(gains) || mixItems.contains(item) else { return nil }
        let tap = EqualizerAudioTap()
        tap.set(gains)
        taps.setObject(tap, forKey: item)
        let task = Task { await Self.attach(to: item, processor: tap) }
        waiting = (ObjectIdentifier(item), tap, task)
        return task
    }

    /// Whether this waiting item can sound now: its tap is on, or it needs none.
    func settled(on item: AVPlayerItem, song: String) -> Bool {
        if item.audioMix != nil { return true }
        return !Self.everyItem && !Self.audible(state.songs[song] ?? (generalOn ? generalGains : nil))
    }

    /// Nil when there is nothing to wait for: no equalizer, or it is already installed on this item.
    @discardableResult
    func bind(_ item: AVPlayerItem?, song: String? = nil, sounding: Bool = false) -> Task<Void, Never>? {
        processor = nil
        songID = song
        // With the mix on the tap is there from the song's start: put on a song that is already playing it
        // holds the sound for up to 0.3 s (TapSwitchTests). Untouched sound costs 0.02 s of work a minute.
        if Self.everyItem, let item { mixItems.add(item) }
        install?.cancel()
        install = nil
        boundItem = item
        preserveMix = sounding
        if sounding, let item {
            if waiting?.item == ObjectIdentifier(item) {
                waiting?.install.cancel()
                waiting = nil
            }
            processor = taps.object(forKey: item)
            if processor == nil || item.audioMix == nil {
                Diag.log("touch", ["what": "eqSkipped", "tag": Diag.tag(song)])
            }
            apply(writeMix: false)
            return nil
        }
        var ready = false
        if let item, let next = waiting, next.item == ObjectIdentifier(item) {
            waiting = nil
            processor = next.tap
            ready = item.audioMix != nil
            if !ready { install = next.install }
        }
        apply()
        // A tap that is only there for the mixer changes nothing yet: the song does not wait for it.
        return ready || !Self.audible(effectiveGains) ? nil : install
    }

    private static func audible(_ gains: [Float]?) -> Bool { gains?.contains { abs($0) > 0.05 } ?? false }

    /// The mixer was switched. A tap already on the playing song stays until the next one: taking it off
    /// would be heard.
    func refresh() {
        if !MixSettings.active {
            // Songs still waiting lose their tap; only the playing one keeps it.
            let playing = boundItem.flatMap { mixItems.contains($0) ? $0 : nil }
            mixItems.removeAllObjects()
            if let playing { mixItems.add(playing) }
        }
        apply()
    }

    private var preserveMix = false

    private func apply(writeMix: Bool = true) {
        let g = effectiveGains
        processor?.set(g)
        album?.set(g)
        guard writeMix, let item = boundItem else { return }
        // A sounding song keeps its audio mix while its tap takes the gains. Without a tap, the user's own change
        // still installs one.
        if preserveMix, processor != nil { return }
        guard Self.audible(g) || mixItems.contains(item) else {
            install?.cancel()
            install = nil
            if item.audioMix != nil { item.audioMix = nil }
            return
        }
        guard item.audioMix == nil, install == nil else { return }
        let tap = EqualizerAudioTap()
        tap.set(g)
        processor = tap
        taps.setObject(tap, forKey: item)
        install = Task { [weak self] in
            await Self.attach(to: item, processor: tap)
            if !Task.isCancelled { self?.install = nil }
        }
    }

    func setOn(_ on: Bool) {
        if perRoute { setRouteOn(on) } else { update { $0.on = on } }
    }
    func setGains(_ g: [Float]) {
        if perRoute { setRouteGains(g) } else { update { $0.gains = g; $0.on = true } }
    }

    /// Turning it on keeps the sound as it is: the current output starts from the general setting, unless it
    /// already has its own. Every other output is off until it is set.
    func setPerRoute(_ on: Bool) {
        let key = route.key, name = route.name
        update { s in
            s.perRoute = on
            guard on else { return }
            var routes = s.routes ?? [:]
            if routes[key] == nil { routes[key] = RouteSetting(on: s.on, gains: s.gains) }
            s.routes = routes
            var names = s.routeNames ?? [:]
            names[key] = name
            s.routeNames = names
        }
    }

    func setRouteOn(_ on: Bool) { changeRoute { $0.on = on } }
    func setRouteGains(_ g: [Float]) { changeRoute { $0.gains = g; $0.on = true } }

    private func changeRoute(_ change: (inout RouteSetting) -> Void) {
        let key = route.key, name = route.name
        update { s in
            var routes = s.routes ?? [:]
            var setting = routes[key] ?? RouteSetting(on: false, gains: Equalizer.flat)
            change(&setting)
            routes[key] = setting
            s.routes = routes
            var names = s.routeNames ?? [:]
            names[key] = name
            s.routeNames = names
        }
    }
    func setSong(_ id: String, _ g: [Float]) { update { $0.songs[id] = g } }
    func clearSong(_ id: String) { update { $0.songs[id] = nil } }
    func savePreset(_ name: String, _ g: [Float]) { update { s in s.presets.removeAll { $0.name == name }; s.presets.append(Preset(name: name, gains: g)) } }
    func deletePreset(_ name: String) { update { s in s.presets.removeAll { $0.name == name } } }

    /// Presets and per-song settings from another device (link sync): only what is missing here is added.
    func merge(presets: [Preset], songs: [String: [Float]]) {
        let newPresets = presets.filter { p in !state.presets.contains { $0.name == p.name } && p.gains.count == 10 }
        let newSongs = songs.filter { state.songs[$0.key] == nil && $0.value.count == 10 }
        guard !newPresets.isEmpty || !newSongs.isEmpty else { return }
        update { s in s.presets += newPresets; s.songs.merge(newSongs) { a, _ in a } }
    }

    // MARK: the audio tap

    /// An audio mix that runs the equalizer on this item's sound.
    static func attach(to item: AVPlayerItem, processor: EqualizerAudioTap) async {
        guard let track = try? await item.asset.loadTracks(withMediaType: .audio).first else { return }
        guard !Task.isCancelled, let tap = makeTap(processor) else { return }
        let params = AVMutableAudioMixInputParameters(track: track)
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        item.audioMix = mix
    }

    // Callback functions execute on audio threads and must never inherit main-actor isolation.
    nonisolated private static func makeTap(_ processor: EqualizerAudioTap) -> MTAudioProcessingTap? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passUnretained(processor).toOpaque(),
            init: { _, clientInfo, storage in
                storage.pointee = clientInfo
                if let clientInfo { _ = Unmanaged<EqualizerAudioTap>.fromOpaque(clientInfo).retain() }
            },
            finalize: { tap in EqualizerAudioTap.storage(in: tap)?.release() },
            prepare: { tap, _, format in EqualizerAudioTap.storage(in: tap)?.takeUnretainedValue().prepare(format.pointee) },
            unprepare: { tap in EqualizerAudioTap.storage(in: tap)?.takeUnretainedValue().unprepare() },
            process: { tap, frames, _, buffers, framesOut, flagsOut in
                var range = CMTimeRange.invalid
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, &range, framesOut) == noErr else {
                    framesOut.pointee = 0
                    return
                }
                guard framesOut.pointee > 0, framesOut.pointee <= frames else { framesOut.pointee = 0; return }
                let restart = flagsOut.pointee & kMTAudioProcessingTapFlag_StartOfStream != 0
                EqualizerAudioTap.storage(in: tap)?.takeUnretainedValue().process(
                    UnsafeMutableAudioBufferListPointer(buffers), frames: Int(framesOut.pointee), restart: restart,
                    itemTime: range.start.isNumeric ? range.start.seconds : nil)
            })
        var tapOut: MTAudioProcessingTap?
        let status = withExtendedLifetime(processor) {
            MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tapOut)
        }
        guard status == noErr else { return nil }
        return tapOut
    }
}

/// One processor per item. Only the current item receives slider updates.
final class EqualizerAudioTap: @unchecked Sendable {
    private let filter = EqualizerFilter()
    /// The transition curves of this item.
    let mix = MixProcessor()
    private let mailbox = NSLock()
    private var gains: [Float]?
    private var sampleRate = 0.0
    private var pending: EqualizerFilter.Coefficients?
    private var hasUpdate = false

    // Written by prepare and used only by this tap's audio callbacks.
    private var channels = 0
    private var renderRate = 0.0
    private var interleaved = false

    static func storage(in tap: MTAudioProcessingTap) -> Unmanaged<EqualizerAudioTap>? {
        let pointer: UnsafeMutableRawPointer? = MTAudioProcessingTapGetStorage(tap)
        return pointer.map { Unmanaged<EqualizerAudioTap>.fromOpaque($0) }
    }

    func set(_ gains: [Float]?) {
        mailbox.lock()
        defer { mailbox.unlock() }
        self.gains = gains
        pending = .init(gains: gains, rate: sampleRate)
        hasUpdate = true
    }

    func prepare(_ format: AudioStreamBasicDescription) {
        filter.reset()
        let flags = format.mFormatFlags
        let count = Int(format.mChannelsPerFrame)
        interleaved = flags & kAudioFormatFlagIsNonInterleaved == 0
        let stride = MemoryLayout<Float>.size * (interleaved ? count : 1)
        let isFloat32PCM = format.mFormatID == kAudioFormatLinearPCM &&
            flags & kAudioFormatFlagIsFloat != 0 && flags & kAudioFormatFlagIsBigEndian == 0 &&
            format.mBitsPerChannel == 32 && format.mBytesPerFrame == stride &&
            format.mSampleRate.isFinite && format.mSampleRate > 0
        channels = isFloat32PCM && (1...EqualizerFilter.maxChannels).contains(count) ? count : 0
        renderRate = channels == 0 ? 0 : format.mSampleRate
        mix.prepare(rate: renderRate)

        mailbox.lock()
        defer { mailbox.unlock() }
        sampleRate = channels == 0 ? 0 : format.mSampleRate
        pending = .init(gains: gains, rate: sampleRate)
        // Apply the new format before the first render callback.
        filter.configure(pending)
        hasUpdate = false
    }

    func unprepare() { channels = 0; filter.reset() }

    func process(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int, restart: Bool = false,
                 itemTime: Double? = nil) {
        guard channels > 0, frames > 0 else { return }
        let width = interleaved ? channels : 1
        guard buffers.count == (interleaved ? 1 : channels) else { return }
        for buffer in buffers {
            guard Int(buffer.mNumberChannels) == width, let data = buffer.mData,
                  Int(bitPattern: data) % MemoryLayout<Float>.alignment == 0,
                  frames <= Int(buffer.mDataByteSize) / MemoryLayout<Float>.size / width else { return }
        }
        if mailbox.try() {
            if hasUpdate {
                filter.configure(pending)
                hasUpdate = false
            }
            mailbox.unlock()
        }
        if restart { filter.reset() }

        if interleaved {
            guard buffers.count == 1, let buffer = buffers.first, buffer.mNumberChannels == channels,
                  let data = buffer.mData else { return }
            filter.processInterleaved(samples(data, bytes: buffer.mDataByteSize), frames: frames, channels: channels)
        } else {
            guard buffers.count == channels else { return }
            for (channel, buffer) in buffers.enumerated() {
                guard buffer.mNumberChannels == 1, let data = buffer.mData else { continue }
                filter.processPlanar(samples(data, bytes: buffer.mDataByteSize), frames: frames, channel: channel)
            }
        }
        mix.process(buffers, frames: frames, rate: renderRate, itemTime: itemTime)
    }

    private func samples(_ data: UnsafeMutableRawPointer, bytes: UInt32) -> UnsafeMutableBufferPointer<Float> {
        UnsafeMutableBufferPointer(start: data.assumingMemoryBound(to: Float.self),
                                   count: Int(bytes) / MemoryLayout<Float>.size)
    }
}
