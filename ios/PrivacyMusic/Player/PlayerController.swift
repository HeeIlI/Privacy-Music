import AVFoundation
import Combine
import UIKit
import Foundation
import QuartzCore
import SwiftUI // IndexSet-based move/remove used by the queue list

/// The only two facts a song row shows about the player. Rows and menus watch this instead of the whole
/// controller, whose every publish (buffering, length, notices) redrew each row of all three tabs (P3).
@MainActor @Observable final class NowPlayingMark {
    static let shared = NowPlayingMark()
    var videoID: String?
    var trackID: String?
    var isPlaying = false

    func set(videoID: String?, isPlaying: Bool, trackID: String? = nil) {
        if self.trackID != trackID { self.trackID = trackID }
        if self.videoID != videoID { self.videoID = videoID }
        if self.isPlaying != isPlaying { self.isPlaying = isPlaying }
    }
}

@MainActor
final class PlaybackClock: ObservableObject {
    @Published var position = 0.0
    @Published var buffered = 0.0
}

/// One audible AVPlayer with a restorable queue. Standby players stay muted and paused.
///
/// Rules from the tester's report: background audio; pause when headphones are unplugged; interruptions (calls,
/// Siri) pause and never auto-resume; the queue and position come back after a relaunch but playback only starts
/// on a user action; a broken file shows an error with a Skip button; buffering is visible.
@MainActor
final class PlayerController: ObservableObject {
    struct Failure: Identifiable {
        let id: UUID
        let track: Track
        let message: String
        var needsLogin = false
    }

    private(set) var queueGeneration: UInt64 = 0
    private var queueMembership: Set<String>?
    var queuedVideoIDs: Set<String> {
        if let queueMembership { return queueMembership }
        let ids = Set(queue.lazy.compactMap(\.videoId))
        queueMembership = ids
        return ids
    }
    @Published private(set) var queue: [Track] = [] {
        didSet {
            queueMembership = nil
            queueGeneration &+= 1
            queueDirty = true
            syncMark()
        }
    }
    @Published private(set) var index = 0 {
        didSet {
            syncMark()
            let id = current?.videoId
            Task { await WordAlignQueue.shared.songChanged(to: id) }
        }
    }
    /// True while the user wants playback (playing or waiting for data).
    @Published private(set) var isPlaying = false { didSet { syncMark() } }
    @Published private(set) var isBuffering = false
    let clock = PlaybackClock()
    private(set) var position: Double {
        get { clock.position }
        set {
            if UIDevice.current.userInterfaceIdiom != .phone { objectWillChange.send() }
            clock.position = newValue
        }
    }
    @Published var officialTrack: Track?
    /// How late the sound is heard (headphones add to it). Read on route changes, not on every frame.
    private(set) var outputLatency = 0.0
    private func refreshLatency() {
        let session = AVAudioSession.sharedInstance()
        var value = session.outputLatency
        // AirPlay buffers on top of its reported latency.
        if session.currentRoute.outputs.first?.portType == .airPlay { value += session.ioBufferDuration }
        outputLatency = value.isFinite && value > 0 ? min(value, 1) : 0
    }

    private var lyricTime = LyricTime()
    /// What is heard now, smooth between the clock's ticks.
    func lyricPosition(host: Double = CACurrentMediaTime()) -> Double {
        lyricTime.anchor(position: preciseTime, host: host,
                         rate: player.timeControlStatus == .playing ? Double(player.rate) : 0)
        return lyricTime.time(at: host) - outputLatency
    }
    /// The player's own time, finer than the clock's ticks.
    var preciseTime: Double {
        guard !resolving, pendingSeek == nil, let time = player.currentItem?.currentTime().seconds, time.isFinite else {
            return clock.position
        }
        return time
    }
    private var transitionPoint: Any?
    private var fade: Task<Void, Never>?
    private var outgoing: AVPlayer?
    private var fadeIn: Double?
    private var mixTask: Task<Void, Never>?
    private var privateQueue = PhonePolicy.offline
    private var queueDirty = true
    private let writer = DispatchQueue(label: "music.queue", qos: .utility)
    @Published private(set) var duration: Double = 0
    @Published var failure: Failure?
    /// A short note for the user (for example, another version of the song is playing). Cleared after 3 s.
    @Published private(set) var notice: String?
    /// Songs for which an automatic alternative was already tried (at most three per session).
    /// Restricted songs skipped in a row, so a queue of them stops instead of spinning.
    private var restrictedSkips = 0
    /// Versions already tried for the song now in this place of the queue (the original and its replacements):
    /// a replacement that needs a sign-in too must never bring an earlier one back (A↔B loop, 24.12).
    private var triedVersions: Set<String> = []
    private var triedSlot: Int?
    /// Starts that hit a sign-in during the last minute, across the whole queue.
    private var restrictedStarts: [Date] = []
    /// At most this many replacements for one song.
    nonisolated static let replacementsPerSong = 2
    /// This many sign-in failures within a minute stop playback, whatever the queue holds.
    nonisolated static let restrictedStartsPerMinute = 6

    /// Whether another replacement may be looked for, given the versions already tried for one place.
    nonisolated static func mayReplace(tried: Int) -> Bool { tried <= replacementsPerSong }

    /// Keeps only the failures of the last minute, adds `now`, and says whether playback must stop.
    nonisolated static func tooManyRestricted(_ starts: inout [Date], now: Date) -> Bool {
        starts = starts.filter { now.timeIntervalSince($0) < 60 } + [now]
        return starts.count >= restrictedStartsPerMinute
    }

    /// Repeat: off → the whole queue → this track (same order as on Android and the computer).
    enum RepeatMode: Int { case off, all, one }
    @Published private(set) var repeatMode: RepeatMode = RepeatMode(rawValue: UserDefaults.standard.integer(forKey: "repeatMode")) ?? .off

    var current: Track? { queue.indices.contains(index) ? queue[index] : nil }
    /// Whether there is a current song, told only when that changes (and once to each new listener).
    var hasSongChanges: AnyPublisher<Bool, Never> {
        $queue.combineLatest($index).map { $0.indices.contains($1) }.removeDuplicates().eraseToAnyPublisher()
    }
    var hasNext: Bool { index + 1 < queue.count || (wraps && !queue.isEmpty) }
    /// Autoplay will bring more songs after the last one, so "next" stays active (BR3).
    var autoplayEligible: Bool {
        dependencies == nil && autoplayOn && repeatMode == .off && !PhonePolicy.offline && current?.videoId != nil
    }
    var canAdvance: Bool { hasNext || autoplayEligible || radioPending != nil }
    private var waitingForMore = false

    /// What happens after the last song of the queue (Settings → Sound and transitions). The repeat button wins.
    enum QueueEnd: String { case similar, restart, stop }
    var queueEnd: QueueEnd { QueueEnd(rawValue: UserDefaults.standard.string(forKey: "phone.queueEnd") ?? "") ?? .similar }
    var autoplayOn: Bool { queueEnd == .similar }
    /// The end of the queue leads back to its start (the covers beside the current one follow this, D1).
    var wraps: Bool { repeatMode == .all || queueEnd == .restart }

    func setQueueEnd(_ value: QueueEnd) {
        objectWillChange.send()
        UserDefaults.standard.set(value.rawValue, forKey: "phone.queueEnd")
        prepareNext()
        publishState()
    }

    /// Where the songs the app added by itself begin (nil = none). The queue panel shows them as "Autoplay".
    @Published private(set) var autoplayFrom: Int?
    /// The song the person started the queue with.
    private(set) var seedID: String?
    private var autoplayTask: Task<Void, Never>?
    private var autoplayRun = UUID()
    private var autoplayRounds = 0
    /// Songs of the leading artists, for a queue started on Home: autoplay takes turns with them too.
    private var tasteSeeds: [String] = []
    /// Set while a radio queue is still being loaded, so autoplay does not add songs before it.
    private var radioPending: UUID?

    /// The controller the Live Activity buttons drive (see PlaybackIntentHandler).
    private(set) static weak var shared: PlayerController?

    /// F30: a clip with a picture must not pause when the app leaves the screen.
    private static func makePlayer(_ factory: (() -> AVPlayer)? = nil) -> AVPlayer {
        let result = factory?() ?? AVPlayer.init()
        result.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        return result
    }
    private var player = PlayerController.makePlayer()
    private var startTask = UIBackgroundTaskIdentifier.invalid
    private let nowPlaying = NowPlaying()
    private let liveActivity = LiveActivity()
    private let library: LibraryStore
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var controlObservation: NSKeyValueObservation?
    private var itemObservers: [NSObjectProtocol] = []
    private var sessionObservers: [NSObjectProtocol] = []
    private var pendingSeek: Double?
    /// Waiting for a YouTube Music song's address (shown as buffering).
    private var resolving = false
    private var loadToken: UUID?
    private var loadTask: Task<Void, Never>?
    private var alternativeTask: Task<Void, Never>?
    private var startup: PlaybackDiagnostics?
    /// The song plays from a short prefix of its file while the rest arrives (InstantFetch).
    private struct InstantPending { let file: URL; let seconds: Double?; let whole: Bool }
    private struct InstantState {
        let id: String
        let dir: URL
        var playable: Double
        var whole = false
        var ranOut = false
        var failed = false
        var pending: InstantPending?
        var waitingForSeamWindow = false
        /// The load's bytes on disk: a longer prefix is made from them when the player asks.
        var store: InstantStore? = nil
        var askedAt = 0.0
        /// Uptime of the tap, for the "sound" line of the report; nil once written or when nothing was to play.
        var tappedAt: Double? = nil
        /// Times the player item was replaced after the head, for the report.
        var swaps = 0
        /// Bytes of sound per second of this file.
        var audio = 16_250.0
        /// Bytes of header and index, and the seconds of sound that have arrived: what the buffered bar shows.
        var header = 0
        var loaded = 0.0
        /// Uptime by which the whole file should be here, once the rest is asked in one go.
        var wholeBy: Double? = nil
        /// Stops at the end of a prefix, their length in all, and when the current one began (for the report).
        var stalls = 0
        var waited = 0.0
        var ranOutAt: Double? = nil
        /// The player client of the address the load uses, the one the media server refused (if it did), and the
        /// one search for another address after that.
        var client: String? = nil
        var refused: String? = nil
        var rescue: Task<Void, Never>? = nil
    }
    private var instant: InstantState?
    private var instantTask: Task<Void, Never>?
    private var instantPace: InstantFetch.Pace?
    private var instantWatch: Task<Void, Never>?
    /// Asks for a longer prefix while the song waits for bytes.
    private var instantAsk: Task<Void, Never>?
    /// The join of the prefix with a longer file on a second player, and what it is joining.
    private var seamTask: Task<Void, Never>?
    private var seamPlayer: AVPlayer?
    private var seamNext: InstantPending?
    /// Both players are scheduled on the host clock: the old one stopping is not buffering.
    private var seamHost: CMTime?
    private var seamEndNotification: CMTime?
    private var seaming: Bool { seamHost != nil }
    private var onPrefix: Bool { instant.map { !$0.whole } ?? false }
    /// The start that has not been heard yet (diagnostics).
    private(set) var trace: StartTrace?
    /// The last start was stopped before it was heard: going on with it is a start of its own.
    private var unheard = false
    /// When the current item was handed to the player (cold-start diagnostics only).
    private var attachedAt: Double?
    private var monitor: Task<Void, Never>?
    private var timing = PlaybackTiming()
    /// FIX-lengths: everything the player knows about the current song's length. `duration` is its `shown`.
    struct PlayerLength: Equatable {
        var truth: SongLength? = nil
        var container: Double? = nil
        var listed: Double? = nil
        var isYouTube: Bool
        /// The timeline, lock screen, Live Activity and lyrics use this.
        var shown: Double {
            if let truth { return container.map { min(truth.shown, $0) } ?? truth.shown }
            if !isYouTube { return container ?? listed ?? 0 }
            return listed ?? container ?? 0
        }
        /// True when the number came from YouTube (or the file is the user's own): safe to remember.
        var verified: Bool { truth.map { $0.origin >= .catalogue } ?? !isYouTube }
        /// Where the item must stop; nil = its natural end.
        var end: Double? {
            guard let real = truth?.shown, let container, container > real + 1 else { return nil }
            return real
        }
        func overran(_ position: Double) -> Bool {
            guard isYouTube, let real = truth?.shown, real >= 5 else { return false }
            return position > real + 2
        }
    }
    private var length = PlayerLength(isYouTube: false)
    /// The id whose audio plays (a clip's album audio differs from the id in the queue).
    private var playingID: String?
    /// Album songs that last played as their clip: their length and edges are not the album's.
    private var clipStandIns: Set<String> = []

    nonisolated static func wrongRecording(stated: Double?, listed: Double?) -> Bool {
        AudioVersion.lengthMatches(stated, listed) == false
    }
    /// Where the true audio ends (the item stops there), and where digital silence at the end of a file starts.
    private var hardEnd = CMTime.invalid
    /// The end of a song that took over while sounding: it is watched, never written into its item (R1).
    private var endBoundary: (player: AVPlayer, token: Any, time: CMTime)?

    private func clearEndBoundary() {
        if let endBoundary { endBoundary.player.removeTimeObserver(endBoundary.token) }
        endBoundary = nil
    }

    private func setEnd(_ time: CMTime, on item: AVPlayerItem) {
        clearEndBoundary()
        guard sounding?.item === item else {
            item.forwardPlaybackEndTime = time
            return
        }
        let difference = abs(item.forwardPlaybackEndTime.seconds - time.seconds)
        guard !difference.isFinite || difference > 0.01 else { return }
        touchSounding("endDeferred") {}
        let generation = loadGeneration
        let token = player.addBoundaryTimeObserver(forTimes: [NSValue(time: time)], queue: .main) { [weak self] in
            Task { @MainActor in
                guard let self, self.loadGeneration == generation, self.player.currentItem === item,
                      !self.stitching, self.isPlaying, self.pendingSeek == nil else { return }
                self.finishedCurrent()
            }
        }
        endBoundary = (player, token, time)
    }
    private var tailEnd: Double?
    /// Where this song gives way to the next one.
    private var joinLength: Double {
        min(tailEnd ?? duration, TransitionPlan.soundEnd(container: length.container, shown: duration))
    }
    /// How many times the safety net had to move on from a song that kept running past its end.
    private(set) var overruns = 0
    private var streaming = false
    private var recovery = StreamRecovery()
    /// The client whose address last failed: the later quiet attempts ask the other one first.
    private var failedClient: String?
    /// A quiet attempt is waiting for its moment or for the network (F36).
    private var recoveryTask: Task<Void, Never>?
    /// Any source (stream, saved file, prepared buffer): a song that is "playing" but has not started.
    private var startWatch: Task<Void, Never>?
    private var startRetried = false
    /// A slow start that is still receiving audio is given more time instead of being started over.
    private var startExtensions = 0
    /// A call holds the audio session: the tapped song waits for it instead of showing an error.
    private var waitingForSession = false
    /// A call stopped a song that was playing. Any other pause or a song choice takes this back.
    private var resumeAfterCall = false
    /// Since when, for which load: asking again stops after ten minutes, the end of the call still starts it.
    private var heldSince: (load: UUID, date: Date)?
    private var seekToken = UUID()
    // One muted, paused buffer shared by the queue and the visible suggestion.
    private struct Standby {
        /// The queue row's song.
        let id: String
        /// Whose audio is buffered: the row's own, or the album audio paired with a clip row.
        let playID: String
        let url: URL
        let duration: Double?
        let player: AVPlayer
    }
    /// The standby player whose preroll succeeded: only that one is started on the host clock by a plain stitch.
    private weak var primedStandby: AVPlayer?
    private var standby: Standby? {
        willSet {
            standbyItemObservation = nil
            standbyPlayerObservation = nil
            if let old = standby?.player, old.rate == 0 { old.cancelPendingPrerolls() }
        }
    }
    private var standbyItemObservation: NSKeyValueObservation?
    private var standbyPlayerObservation: NSKeyValueObservation?
    #if DEBUG
    private(set) var usedPreparedAudio = false
    func hasPreparedAudio(_ id: String) -> Bool {
        guard let entry = standby, entry.id == id, entry.player.rate == 0, entry.player.isMuted,
              let item = entry.player.currentItem, item.status == .readyToPlay else { return false }
        return item.loadedTimeRanges.contains { $0.timeRangeValue.duration.seconds > 0.1 }
    }
    #endif
    private var tailTask: Task<Void, Never>?
    /// The phone stopped allowing read-ahead while a file's end was being read: no quiet tail for this read.
    private var tailDropped = false
    /// The next song is scheduled on the host clock to start where this one ends.
    var stitching = false // set by tests only from outside
    private var ignoredEnd: Task<Void, Never>?
    /// A transition is being made or heard: no background work then.
    var mixBusy: Bool { stitching || bridgeSounding || mixing }
    private var stitchTask: Task<Void, Never>?
    /// Mixer: the taps of the pair whose curves are armed but not handed over yet, and of the song mixing in.
    private var armedMix: (leaving: EqualizerAudioTap, coming: EqualizerAudioTap)?
    private var mixedIn: EqualizerAudioTap?
    /// The coming song of the pair last read by the mixer.
    private var listenedPair: String?
    /// The coming song's map, asked for as soon as the song is known (M4).
    private var earlyMap: (id: String, task: Task<Void, Never>)?
    /// The leaving song's tempo while a mix is being started, and the current song's after one.
    private var armedRate = 1.0
    private var startRate: Float = 1
    /// The item that was given a tap for the transition ahead of it.
    private var rateTask: Task<Void, Never>?
    /// Ends a mix whose coming song never got going, so that the queue cannot stand still at a song's end.
    private var mixWatch: Task<Void, Never>?
    /// PLAN-ios-mix4: the rendered transition, while it is being started and heard.
    private var bridgePlayer: AVPlayer?
    /// The second player of a joint and the host time it was told to start at, for the sound guard.
    private var joint: (player: AVPlayer, host: CMTime)?
    private var soundGuard = SoundGuard()
    private var soundWatch: Task<Void, Never>?
    private var bridgeFile: URL?
    private var bridgeTask: Task<Void, Never>?
    /// While the bridge is heard, the queue's own player is silent under it.
    private var bridgeSounding = false
    /// The songs' own taps while they carry the bridge's joints; nil: the joints are made with volume.
    private var bridgeTaps: (leaving: EqualizerAudioTap, coming: EqualizerAudioTap)?
    /// The queue is moving to the song the bridge leads into: the bridge keeps playing through it.
    private var handingOver = false
    private var recentMixes: [MixStyle] = []
    private var prepareTask: Task<Void, Never>?
    private var preparingID: String?
    private var radioRequest = UUID()
    private var sleepTask: Task<Void, Never>?
    private var volumeReturn: Task<Void, Never>?
    private var order: [Int]?
    @Published private(set) var shuffled = false
    /// The mix planned for the end of this song, for the menu and the sheet; nil while there is none.
    @Published private(set) var mixNext: MixSummary?
    /// The next pair's plan is being worked out (or waits for the song's last 150 s): the menu says so.
    @Published private(set) var mixPending = false
    /// The last answer of the mixer for the coming pair, for the panel, the queue and the player's pill.
    @Published private(set) var mixWhy: MixWhy?
    /// A mix is being heard now: the pill says so and the play button glows.
    @Published private(set) var mixing = false
    /// The song being mixed in. Kept apart from the queue: half way through, the queue already stands on it.
    private(set) var mixingTitle = ""
    private var mixingGeneration = 0

    /// MixWhy's line for the diagnostics, and the same answer for the screens.
    private func noteWhy(_ why: MixWhy, tag: String, extra: [String: String] = [:]) {
        MixWhy.log(why, tag: tag, extra: extra)
        if mixWhy != why { mixWhy = why }
        #if DEBUG
        SoundTrace.shared.mark("why.\(why.rawValue)")
        #endif
    }

    private func markMixing(for seconds: Double, into title: String) {
        mixingGeneration += 1
        let generation = mixingGeneration
        mixingTitle = title
        mixing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + max(1, seconds)) { [weak self] in
            guard let self, self.mixingGeneration == generation else { return }
            self.mixing = false
        }
    }

    private func endMixing() {
        mixingGeneration += 1
        if mixing { mixing = false }
    }
    /// The mix menu or sheet is on screen: the plan is wanted now.
    private var mixWatchers = 0
    func mixWatched(_ on: Bool) { mixWatchers = max(0, mixWatchers + (on ? 1 : -1)) }
    @Published private(set) var sleepMinutes = 0
    /// The sleep timer's "until the end of the song": the next song is loaded and waits.
    @Published private(set) var sleepAfterSong = false
    private var lastSaved = Date.distantPast

    struct Dependencies {
        let resolve: @Sendable (String) async throws -> URL
        let prefetch: @Sendable (String) -> Void
        let downloadedFile: (String) -> URL?
        let stateFile: URL?
        let systemIntegration: Bool
        /// Another version of a restricted song; nil finds none.
        var alternative: (@Sendable (Track) async -> Song?)? = nil
        /// The album audio id behind a clip; nil keeps the clip.
        var audioVersion: (@Sendable (Track) async -> String?)? = nil
        /// Tests: the container length AVFoundation would claim, and the length the resolver states.
        var container: (@Sendable (AVPlayerItem) -> Double?)? = nil
        var resolvedLength: Double? = nil
        /// Tests: the item a URL becomes (one that never gets ready), and how long a start may take.
        var makeItem: ((URL) -> AVPlayerItem)? = nil
        var makePlayer: (() -> AVPlayer)? = nil
        var albumPlayback = false
        var startTimeout: Double? = nil
    }
    private let dependencies: Dependencies?
    private var integrated: Bool { dependencies?.systemIntegration ?? true }
    private var session = SessionGate()
    private var stateFile: URL? { if let dependencies { return dependencies.stateFile }; return Storage.playerStateFile }
    private var stateWritable = true
    private var recoveringFrom: URL?
    private var writeDestination: URL? {
        guard let file = stateFile else { return nil }
        return recoveringFrom == file ? file.appendingPathExtension("recovered") : file
    }
    private var waitingForEQ = false
    private var started = false
    /// How the song that is now loading came in; "" once it has started, or was paused or moved.
    private var lastLoadBy = ""
    /// When the last mix or join was, on the host clock.
    private var joinedAt = 0.0
    private struct SoundingTouch {
        let since: CFTimeInterval
        let tag: String
        weak var item: AVPlayerItem?
    }
    private var sounding: SoundingTouch?

    private func touchSounding(_ name: String, _ write: () -> Void) {
        if let sounding, let item = sounding.item, item === player.currentItem {
            let elapsed = CACurrentMediaTime() - sounding.since
            if elapsed < 2 {
                Diag.log("touch", ["what": name, "ms": "\(Int(elapsed * 1000))", "tag": sounding.tag])
            }
        }
        write()
    }
    /// The watch for silences in the middle of a song: the item whose tap is counting, and since when.
    private weak var dropoutItem: AVPlayerItem?
    private var dropoutAt = 0.0
    private var dropoutSeek = UUID()

    /// `gapMs` is how late a block came; a normal block's own interval is not in it.
    nonisolated static func shouldReportDropout(gapMs: Double, silentMs: Double) -> Bool {
        gapMs > 50 || silentMs > 30
    }

    /// Every 30 s of steady playing: was there a hole in the sound? Without the equalizer's tap nothing is counted.
    private func watchDropouts() {
        let now = CACurrentMediaTime()
        guard isPlaying, !seaming, pendingSeek == nil, now - joinedAt >= 5, now - dropoutAt >= 30,
              let item = player.currentItem, let tap = Equalizer.shared.tap(for: item) else { return }
        if dropoutItem === item, dropoutSeek == seekToken { // a seek is not a hole
            let heard = tap.mix.gapReport()
            if Self.shouldReportDropout(gapMs: heard.gapMs, silentMs: heard.silentMs) {
                Diag.log("dropout", ["tag": Diag.tag(current?.videoId), "gapMs": "\(Int(heard.gapMs.rounded()))",
                                     "silentMs": "\(Int(heard.silentMs.rounded()))", "at": "\(Int(position))",
                                     "blockMs": "\(Int(heard.blockMs.rounded()))",
                                     "onPrefix": "\(onPrefix)", "net": PhoneResources.shared.unmetered ? "wifi" : "cell",
                                     "thermal": "\(ProcessInfo.processInfo.thermalState.rawValue)"])
            }
        }
        tap.mix.watchGap()
        dropoutItem = item
        dropoutSeek = seekToken
        dropoutAt = now
    }
    private var radioTask: Task<Void, Never>?
    /// A song's radio is asked for only after the song has stayed this long: one tapped past asks nothing.
    var radioWait = 2.0
    /// "Next" was pressed before the radio was asked for: no more waiting.
    private var radioHurry = false
    /// The song whose radio is still waiting out `radioWait`; a pause or a reload of it must not lose the radio.
    private var radioWaitingFor: String?
    var fetchRadio: @MainActor (String) async throws -> [Song] = { try await YTMusic.shared.radio($0) }
    private(set) var loadGeneration = UUID()
    private(set) var collectionRequest: UUID?
    private var collectionFetch: Task<[Song], Never>?

    func beginCollection(_ fetch: Task<[Song], Never>) -> UUID {
        cancelCollection()
        let token = UUID()
        collectionRequest = token
        collectionFetch = fetch
        return token
    }

    func cancelCollection(_ token: UUID? = nil) {
        guard token == nil || token == collectionRequest else { return }
        collectionFetch?.cancel()
        collectionFetch = nil
        collectionRequest = nil
    }
    private(set) var staleResultsIgnored = 0
    var seekGeneration: UUID { seekToken }
    var loadedItemID: ObjectIdentifier? { player.currentItem.map { ObjectIdentifier($0) } }
    #if DEBUG
    enum Phase { case idle, resolving, preparing, ready, failed }
    var phase: Phase {
        if failure != nil { return .failed }
        if resolving { return .resolving }
        guard let item = player.currentItem else { return .idle }
        return item.status == .readyToPlay && (!isPlaying || started) && !waitingForEQ && pendingSeek == nil ? .ready : .preparing
    }
    var loadedItemURL: URL? { (player.currentItem?.asset as? AVURLAsset)?.url }
    var transportTime: Double { player.currentTime().seconds }
    var itemEndTime: Double? { player.currentItem.map { $0.forwardPlaybackEndTime.seconds } }
    var transportIsRunning: Bool { player.rate > 0 }
    var pendingSeekTarget: Double? { pendingSeek }
    func shutdown() {
        pause()
        clearEndBoundary()
        endAlbum()
        tailTask?.cancel()
        sleepTask?.cancel()
        statusObservation = nil
        controlObservation = nil
        if let timeObserver { player.removeTimeObserver(timeObserver); self.timeObserver = nil }
        for observer in itemObservers + sessionObservers { NotificationCenter.default.removeObserver(observer) }
        player.replaceCurrentItem(with: nil)
        writer.sync {}
    }
    #endif

    init(library: LibraryStore, dependencies: Dependencies? = nil) {
        self.dependencies = dependencies
        self.library = library
        player.allowsExternalPlayback = true
        if !integrated { repeatMode = .off; restoreState(); return }
        configureSession()
        observePlayer()
        sessionObservers.append(NotificationCenter.default.addObserver(forName: AheadCache.saved, object: nil,
                                                                       queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.bufferFromFile()
                self?.mixSourceArrived()
            }
        })
        sessionObservers.append(NotificationCenter.default.addObserver(forName: PhoneResources.networkChanged, object: nil,
                                                                       queue: .main) { [weak self] _ in
            Task { @MainActor in self?.networkChanged() }
        })
        // The mix panel says «телефон гарячий» from `PhonePolicy`, which nothing observes.
        for name in [ProcessInfo.thermalStateDidChangeNotification, Notification.Name.NSProcessInfoPowerStateDidChange] {
            sessionObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil,
                                                                           queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.powerChanged()
                    self?.objectWillChange.send()
                }
            })
        }
        restoreState()
        Self.shared = self
        syncMark()
        NowPlaying.registerCommands(for: self)
        publishState()
    }

    private func syncMark() {
        NowPlayingMark.shared.set(videoID: current?.videoId, isPlaying: isPlaying, trackID: current?.id)
    }

    // MARK: Audio session

    private func configureSession() {
        // Setting the category does not activate audio or ask for any permission; activation happens on Play.
        do { try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default) }
        catch { Diag.log("session", ["step": "category", "error": "\((error as NSError).code)"]) }
        let center = NotificationCenter.default
        sessionObservers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt else { return }
            Task { @MainActor in self?.refreshLatency() }
            guard AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else {
                Task { @MainActor in
                    self?.dropJointOnExternalRoute()
                    self?.refreshClock()
                    self?.publishState()
                }
                return
            }
            // Headphones (wired or Bluetooth) went away: never continue on the speaker.
            Task { @MainActor in self?.pause(reason: "route") }
        })
        sessionObservers.append(center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
            MixModels.unload()
            Task {
                await WordAlignQueue.shared.cancelAll()
                await WordAligner.shared.unload()
            }
        })
        sessionObservers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.dependencies == nil else { return }
                MixModels.prewarmIfIdle(playing: self.isPlaying)
            }
        })
        sessionObservers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in MixModels.enteredBackground() }
        })
        sessionObservers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            // The audio server started over: the session is no longer ours to assume.
            Task { @MainActor in
                self?.session.reset()
                self?.leaveAlbum("reset")
            }
        })
        sessionObservers.append(center.addObserver(forName: Downloads.removed, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.dropRemovedFiles() }
        })
        sessionObservers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
            if AVAudioSession.InterruptionType(rawValue: raw) == .ended {
                let may = PlayerController.mayResume(note.userInfo)
                // A song tapped during the call starts; one the call stopped goes on if iOS says it may.
                Task { @MainActor in self?.interruptionEnded(mayResume: may) }
                return
            }
            guard AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            Task { @MainActor in self?.session.reset() }
            // The system already paused us.
            guard PlayerController.shouldPause(forInterruption: note.userInfo) else { return }
            Task { @MainActor in self?.interruptionBegan() }
        })
    }

    /// A download was removed: the playing or the prepared song may stand on a file that is gone, and the player
    /// then called it damaged. The same song goes on from the network, at the same moment.
    private func dropRemovedFiles() {
        func gone(_ url: URL?) -> Bool { url.map { $0.isFileURL && !FileManager.default.fileExists(atPath: $0.path) } ?? false }
        if gone(standby?.url) {
            clearPreloading()
            prepareNext()
        }
        if current?.videoId != nil, gone((player.currentItem?.asset as? AVURLAsset)?.url) {
            loadCurrent(autoplay: isPlaying, startAt: position, retry: true, fresh: false)
        }
    }

    func interruptionBegan() {
        if isPlaying { resumeAfterCall = true }
        pause(reason: "interruption")
    }

    func interruptionEnded(mayResume: Bool) {
        sessionFreed()
        let was = resumeAfterCall
        resumeAfterCall = false
        if was, mayResume { resume() }
    }

    nonisolated static func mayResume(_ info: [AnyHashable: Any]?) -> Bool {
        guard let raw = info?[AVAudioSessionInterruptionOptionKey] as? UInt else { return false }
        return AVAudioSession.InterruptionOptions(rawValue: raw).contains(.shouldResume)
    }

    /// F30: "the app was suspended" arrives late and says nothing about the song now starting.
    nonisolated static func shouldPause(forInterruption info: [AnyHashable: Any]?) -> Bool {
        // 1 is AVAudioSession.InterruptionReason.appWasSuspended (the name is deprecated).
        (info?[AVAudioSessionInterruptionReasonKey] as? UInt) != 1
    }

    /// F30: the session is active and the app is kept awake from the tap on, not only once the sound is ready:
    /// locking the phone while the address is being looked up suspended the app and paused the song.
    private func holdAwake() {
        guard integrated else { return }
        activateSession()
        guard startTask == .invalid else { return }
        startTask = UIApplication.shared.beginBackgroundTask(withName: "start") { [weak self] in
            MainActor.assumeIsolated { self?.letSleep() }
        }
    }

    private static let sessionQueue = DispatchQueue(label: "audio-session", qos: .userInitiated)

    /// Off the main thread. `startIfReady` waits for it and reports a failure by asking once more itself.
    private func activateSession() {
        guard let token = session.begin() else { return }
        Self.sessionQueue.async { [weak self] in
            let succeeded = (try? AVAudioSession.sharedInstance().setActive(true)) != nil
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.session.finish(token, succeeded: succeeded)
                    self?.startIfReady()
                }
            }
        }
    }

    private func letSleep() {
        guard startTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(startTask)
        startTask = .invalid
    }

    private func afterHandover(_ work: @escaping @MainActor (PlayerController) -> Void) {
        guard let sounding, sounding.item === player.currentItem else { return work(self) }
        let remaining = 2 - (CACurrentMediaTime() - sounding.since)
        guard remaining > 0 else { return work(self) }
        let generation = loadGeneration
        Task { [weak self] in
            do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
            // A pause in these two seconds must not drop the work for the rest of the song.
            guard let self, self.loadGeneration == generation, self.player.currentItem === sounding.item,
                  self.started else { return }
            work(self)
        }
    }

    private func startIfReady() {
        guard !started, isPlaying, !resolving, !waitingForEQ, pendingSeek == nil, failure == nil,
              let track = current, player.currentItem?.status == .readyToPlay else { return }
        if integrated, session.activating { return }
        if integrated, !session.active {
            startup?.event("Session activation")
            let marked = Diag.now()
            defer { Diag.mark("start", since: marked) }
            do { try AVAudioSession.sharedInstance().setActive(true) }
            catch let error where Self.heldByCall(error) {
                // A call: wait for its end (the timeline shows loading), no error card.
                if heldSince?.load != loadGeneration {
                    heldSince = (loadGeneration, Date())
                    Diag.log("sessionBusy", ["code": "\((error as NSError).code)"])
                    #if PM_DIAGNOSTICS
                    DiagWatch.shared.held()
                    #endif
                }
                waitingForSession = true
                trace?.held = true
                refreshClock()
                if let since = heldSince?.date, Date().timeIntervalSince(since) > 600 { return }
                // A call that was already on when the song was tapped sends no "interruption ended": ask again.
                let generation = loadGeneration
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(2))
                    guard let self, self.waitingForSession, self.loadGeneration == generation else { return }
                    self.waitingForSession = false
                    self.startIfReady()
                }
                return
            }
            catch { report(track, T("Не вдалося відтворити")); return }
            session.confirm()
        }
        if integrated { heldSince = nil }
        if integrated { refreshLatency() }
        startup?.event("Play requested")
        started = true
        // A song that came in by a mix or a join is already sounding on its own clock: playing it again would set
        // that clock anew, and it would no longer meet the sound it was timed against.
        if Self.kickNeeded(by: lastLoadBy, rate: player.rate, status: player.timeControlStatus) {
            step("kick", "status=\(player.timeControlStatus.rawValue)")
            touchSounding("kick") { player.playImmediately(atRate: startRate) }
        }
        lastLoadBy = ""
        monitorProgress()
        afterHandover { $0.prepareNext() }
    }

    /// Whether a song that is ready has to be told to play. One that came in by a mix or a join has its clock
    /// already, even in the moment the player says it is waiting; so has any player whose rate is set.
    nonisolated static func kickNeeded(by: String, rate: Float, status: AVPlayer.TimeControlStatus) -> Bool {
        // Unless it never got going (the start set for a host time was not taken): a standing clock has nothing to lose.
        if by == "mix" || by == "mix4" || by == "gapless" { return rate == 0 }
        return rate == 0 && status != .playing
    }

    /// For «Діагностика», at a mix or a join: how far the coming song's clock is behind the host clock 250, 500
    /// and 1000 ms after it took over the queue. More than 15 ms is a break that can be heard.
    private func measureJoint(_ incoming: AVPlayer?, by: String) {
        guard let incoming, let item = incoming.currentItem else { return }
        joinedAt = CACurrentMediaTime()
        let clock = CMClockGetHostTimeClock()
        let began = CMClockGetTime(clock)
        let from = item.currentTime().seconds
        let rate = Double(incoming.rate)
        let tap = Equalizer.shared.tap(for: item)
        tap?.mix.watchGap()
        Task { [weak self] in
            var waited = 0
            for at in [250, 500, 1000] {
                try? await Task.sleep(nanoseconds: UInt64(at - waited) * 1_000_000)
                waited = at
                guard let self, self.isPlaying, self.pendingSeek == nil, self.player === incoming,
                      incoming.currentItem === item else { return }
                let elapsed = CMTimeGetSeconds(CMTimeSubtract(CMClockGetTime(clock), began))
                let lag = (from + elapsed * rate - item.currentTime().seconds) * 1000
                guard lag.isFinite else { return }
                Diag.log("joint", ["tag": Diag.tag(self.current?.videoId), "by": by, "atMs": "\(at)",
                                   "lagMs": "\(Int(lag.rounded()))", "rate": String(format: "%.3f", rate)])
            }
            // The tap counts for two seconds. No tap, no count.
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard let self, let tap, self.isPlaying, self.pendingSeek == nil, self.player === incoming,
                  incoming.currentItem === item else { return }
            let heard = tap.mix.gapReport()
            // Here too `gapMs` is how late a block came, not the time between two blocks.
            Diag.log("joint", ["tag": Diag.tag(self.current?.videoId), "by": by,
                               "silentMs": "\(Int(heard.silentMs.rounded()))", "gapMs": "\(Int(heard.gapMs.rounded()))",
                               "prepared": "\(heard.prepared)", "rewound": heard.rewound ? "1" : "0",
                               "blocks": "\(heard.blocks)", "blockMs": "\(Int(heard.blockMs.rounded()))"])
        }
    }

    /// A streamed song that came in by a mix or a join still has waiting off. If it stops well after the switch,
    /// that is a slow network: from here on it is to wait for its buffer like any stream.
    private func waitAgainIfStalled() {
        guard instant == nil, isPlaying, started, pendingSeek == nil, !player.automaticallyWaitsToMinimizeStalling,
              player.timeControlStatus != .playing, CACurrentMediaTime() - joinedAt > 2,
              (player.currentItem?.asset as? AVURLAsset)?.url.isFileURL == false else { return }
        player.automaticallyWaitsToMinimizeStalling = true
    }

    // MARK: Observing AVPlayer

    private var observedBudget = MixPreparationBudget(.now)
    private var limitedPower = false
    private var observedBackground = false
    private var lastStep = ""

    /// The way from one song to the next, step by step: in «Діагностика» (each line with its time), and in the
    /// sound tests' line. The same step said twice in a row is written once.
    private func step(_ name: String, _ detail: String = "") {
        let mark = detail.isEmpty ? name : "\(name)(\(detail))"
        guard mark != lastStep else { return }
        lastStep = mark
        Diag.log("path", ["step": mark])
        #if DEBUG
        debugStep?(mark)
        SoundTrace.shared.mark(mark)
        #endif
    }

    private func observePlayer() {
        limitedPower = PhonePolicy.energySaving
        observedBackground = PhoneResources.shared.inactive
        let interval = CMTime(seconds: observedBackground ? 1.0 : (limitedPower ? 0.75 : 0.25), preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, let item = self.player.currentItem else { return }
                // An already queued callback can outlive its item. Read the active item's clock.
                self.tick(item.currentTime().seconds)
            }
        }
        controlObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] observed, _ in
            let playing = observed.timeControlStatus == .playing
            Task { @MainActor in
                guard self?.player === observed, observed.currentItem != nil else { return }
                self?.step(playing ? "playing" : "notPlaying")
                self?.waitAgainIfStalled()
                self?.refreshClock()
            }
        }
    }

    private func refreshClock() {
        if seaming || albumRun != nil || holding === player { return }
        let waiting = isPlaying && (resolving || pendingSeek != nil || player.timeControlStatus != .playing)
        if isPlaying && !waiting { startup?.playing() }
        guard waiting != isBuffering else { return }
        isBuffering = waiting
        if pendingSeek == nil, let now = player.currentItem?.currentTime().seconds, now.isFinite {
            if !waiting && now > position { noteFirstProgress(); noteSound(now) }
            position = max(0, now)
        }
        publishState()
    }

    /// Once a second while music should be heard, whatever its source.
    private func watchSound() {
        soundWatch?.cancel()
        soundGuard.rest()
        guard integrated, dependencies == nil, isPlaying else { return }
        soundWatch = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
                guard !Task.isCancelled, let self, self.isPlaying else { return }
                self.guardSound()
            }
        }
    }

    private func guardSound() {
        guard started, !resolving, !seaming, pendingSeek == nil, !waitingForSession, failure == nil,
              recoveryTask == nil, !onPrefix, let track = current, let item = player.currentItem,
              item.status == .readyToPlay else { return soundGuard.rest() }
        let time = item.currentTime().seconds
        let end = joinLength
        guard time.isFinite else { return soundGuard.rest() }
        if stitching {
            // A joint whose second player never started: the leaving song goes on at full volume.
            guard let joint, joint.player.timeControlStatus != .playing,
                  CMTimeGetSeconds(CMTimeSubtract(CMClockGetTime(CMClockGetHostTimeClock()), joint.host)) > 1.5
            else { return soundGuard.rest() }
            Diag.log("soundGuard", ["tag": Diag.tag(track.videoId), "step": "joint", "at": "\(Int(time))"])
            cancelStitch()
            applyVolume(player, 1, track: track)
            if end > 0, time >= end - 2 { finishedCurrent() }
            return
        }
        let action = soundGuard.check(now: ProcessInfo.processInfo.systemUptime, item: ObjectIdentifier(item),
                                      song: track.id, time: time, end: end,
                                      playing: player.timeControlStatus == .playing,
                                      local: (item.asset as? AVURLAsset)?.url.isFileURL == true)
        guard action != .wait else { return }
        Diag.log("soundGuard", ["tag": Diag.tag(track.videoId), "step": "\(action)", "at": "\(Int(time))"])
        switch action {
        case .wait: break
        case .finish:
            cancelTransition()
            finishedCurrent()
        case .nudge: touchSounding("nudge") { player.playImmediately(atRate: startRate) }
        case .reload: loadCurrent(autoplay: true, startAt: position, retry: true)
        }
    }

    private func monitorProgress() {
        watchSound()
        monitor?.cancel()
        timing.reset(now: ProcessInfo.processInfo.systemUptime, position: position)
        guard integrated, isPlaying, streaming else { return }
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
                guard !Task.isCancelled, let self, self.isPlaying, let track = self.current else { return }
                let seconds = self.player.currentItem?.currentTime().seconds ?? self.position
                if self.waitingForSession || self.session.activating {
                    self.timing.reset(now: ProcessInfo.processInfo.systemUptime,
                                      position: seconds.isFinite ? seconds : self.position)
                    continue
                }
                let action = self.timing.check(now: ProcessInfo.processInfo.systemUptime, position: seconds,
                                               resolving: self.resolving, retried: self.recovery.exhausted)
                switch action {
                case .play:
                    self.recovery.progressed(seconds)
                    self.refreshClock()
                case .buffer:
                    if !self.isBuffering { self.isBuffering = true; self.publishState() }
                case .retry, .fail:
                    self.streamFailure(track, allowRetry: action == .retry)
                    return
                }
            }
        }
    }

    /// `started` only says that play was asked for. The song has really started when the player plays or its
    /// time has moved on: a ready item can stand at 0:00 for ever.
    nonisolated static func startConfirmed(playing: Bool, time: Double, from: Double) -> Bool {
        playing || time > from + 0.5
    }

    /// The progress monitor only watches streams. A saved file, a prepared buffer or an equalizer that never
    /// gets ready would otherwise leave the pause button at 0:00 with no sound until the app restarts:
    /// load the song once more quietly, then show the error card.
    private func watchStart(_ track: Track) {
        startWatch?.cancel()
        let generation = loadGeneration
        let from = position
        let loaded = loadedAhead()
        // Streams have their own monitor (retry after 15 s): this one only catches what it misses.
        let wait = dependencies?.startTimeout ?? (streaming ? 30 : 10)
        startWatch = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(wait * 1e9)) } catch { return }
            guard let self, !Task.isCancelled, self.loadGeneration == generation, self.isPlaying,
                  self.failure == nil, self.recoveryTask == nil, !self.resolving, !self.waitingForSession,
                  !Self.startConfirmed(playing: self.player.timeControlStatus == .playing,
                                       time: self.player.currentTime().seconds, from: from) else { return }
            // Audio still arrives (a slow network): starting over would only make the wait longer.
            if Self.stillLoading(before: loaded, now: self.loadedAhead()), self.startExtensions < 3 {
                self.startExtensions += 1
                Diag.log("slowStart", ["tag": Diag.tag(track.videoId), "loaded": "\(self.loadedAhead())"])
                self.watchStart(track)
                return
            }
            Diag.log("stuckStart", ["tag": Diag.tag(track.videoId), "streaming": "\(self.streaming)",
                                    "eq": "\(self.waitingForEQ)", "seek": "\(self.pendingSeek != nil)",
                                    "item": "\(self.player.currentItem?.status.rawValue ?? -1)",
                                    "retried": "\(self.startRetried)"])
            if self.startRetried {
                self.report(track, T("Не вдалося відтворити"))
            } else {
                self.startRetried = true
                self.clearPreloading()
                self.loadCurrent(autoplay: true, startAt: self.position, retry: true)
            }
        }
    }

    /// Seconds of audio the current item holds.
    private func loadedAhead() -> Double {
        let end = player.currentItem?.loadedTimeRanges.last?.timeRangeValue.end.seconds ?? 0
        return end.isFinite ? end : 0
    }

    nonisolated static func stillLoading(before: Double, now: Double) -> Bool { now - before >= 0.5 }

    /// The session refuses to start while a call holds it (insufficient priority): not a broken song.
    nonisolated static func heldByCall(_ error: Error) -> Bool {
        let code = (error as NSError).code
        return code == AVAudioSession.ErrorCode.insufficientPriority.rawValue
            || code == AVAudioSession.ErrorCode.cannotInterruptOthers.rawValue
    }

    /// The call is over (the interruption ended): a song the person tapped during it starts now.
    private func sessionFreed() {
        guard waitingForSession, isPlaying else { return }
        waitingForSession = false
        startIfReady()
    }

    private func streamFailure(_ track: Track, allowRetry: Bool = false) {
        guard isPlaying, failure == nil, recoveryTask == nil else { return }
        if onPrefix { abandonInstant("item"); return }
        // AVPlayer's error log is filled for HLS only: for a plain file the status sits inside the item's error.
        let error = player.currentItem?.error as NSError?
        let status = player.currentItem?.errorLog()?.events.last?.errorStatusCode ?? Self.httpStatus(of: error)
        if let url = (player.currentItem?.asset as? AVURLAsset)?.url, !url.isFileURL {
            failedClient = StreamResolver.issuer(of: url)
            if status == 403 {
                Diag.log("media403", StreamResolver.mediaReport(url, lane: "play", refreshed: recovery.attempts > 0))
            }
        }
        if streaming && allowRetry && !PhonePolicy.offline,
           let attempt = recovery.next(now: ProcessInfo.processInfo.systemUptime, position: position) {
            recover(attempt, status: status, error: error, id: playingID ?? track.videoId)
            return
        }
        // Not recovering this one: the refusal is remembered all the same.
        if StreamRecovery.cause(online: true, status: status) == .refused, let id = playingID ?? track.videoId,
           let client = failedClient {
            Task { [weak self] in await self?.noteRefused(id, client: client) }
        }
        guard streaming else {
            report(track, T("Файл пошкоджено або цей формат не підтримується."))
            return
        }
        let cause = StreamRecovery.cause(online: dependencies != nil || PhoneResources.shared.online, status: status)
        switch cause {
        case .offline: report(track, T("Немає інтернету."))
        case .refused: report(track, T("YouTube не віддав цю пісню."))
        case .other: report(track, T("Зв'язок із YouTube перервався."))
        }
        // The queue goes on by itself; without a network every next song would fail the same way.
        guard cause != .offline, hasNext, let shown = failure?.id else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard let self, self.failure?.id == shown else { return }
            self.skipFailed()
        }
    }

    /// The HTTP status behind a player item's error: CoreMedia's own code, somewhere down the chain of causes.
    nonisolated static func httpStatus(of error: Error?) -> Int? {
        var next = error as NSError?
        for _ in 0..<4 {
            guard let current = next else { return nil }
            if current.domain == "CoreMediaErrorDomain" {
                if current.code == -12660 { return 403 }
                if current.code == -12938 { return 404 }
            }
            next = current.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return nil
    }

    private func recover(_ attempt: Int, status: Int?, error: NSError?, id: String?) {
        let refused = StreamRecovery.cause(online: true, status: status) == .refused
        let client = failedClient
        if integrated { PlaybackDiagnostics.shared.stallRetry() }
        Diag.log("recover", ["attempt": "\(attempt)", "status": "\(status ?? 0)",
                             "online": "\(PhoneResources.shared.online)",
                             "domain": error?.domain ?? "-", "code": "\(error?.code ?? 0)"])
        isBuffering = true
        publishState()
        let generation = loadGeneration
        let test = dependencies != nil
        recoveryTask = Task { [weak self] in
            if refused, let id { await self?.noteRefused(id, client: client) }
            let delay = test ? 0 : StreamRecovery.delay(attempt)
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            // Waiting for the network is not an attempt.
            var waited = 0.0
            while !test, !PhoneResources.shared.online, waited < 10, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                waited += 0.5
            }
            guard let self, !Task.isCancelled else { return }
            self.recoveryTask = nil
            guard self.isPlaying, self.loadGeneration == generation else { return }
            self.loadCurrent(autoplay: true, startAt: self.position, retry: true,
                             fresh: StreamRecovery.fresh(attempt, refused: refused),
                             avoiding: StreamRecovery.otherClient(attempt, refused: refused) ? self.failedClient : nil)
        }
    }

    private var short = ShortListens()
    /// Long enough for a mix or a quick step back to be done with the file.
    private static let dropAfter: UInt64 = 30_000_000_000

    private func followListen() {
        guard let left = short.follow(current?.videoId) else { return }
        let files = left.files.compactMap { AheadCache.local($0) }
        guard !left.heardEnough else { files.forEach { AheadCache.keep($0) }; return }
        guard !files.isEmpty else { return }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.dropAfter)
            self?.drop(files, of: left)
        }
    }

    /// Skipped before ten seconds: the saved file goes, unless the song is liked, still ahead in the queue or
    /// playing again. Offline nothing goes (it could not be fetched back). Downloads are not in this folder.
    private func drop(_ files: [URL], of left: ShortListens.Left) {
        let ids = left.files
        guard !PhonePolicy.offline, short.id != left.id, ids.isDisjoint(with: short.files),
              !ids.contains(where: { MusicLibrary.shared.isLiked($0) }),
              !queue.dropFirst(index + 1).contains(where: { $0.videoId.map { ids.contains($0) } ?? false }) else { return }
        for file in files where !AheadCache.kept(file) {
            guard (try? FileManager.default.removeItem(at: file)) != nil else { continue }
            Diag.count("cache.dropped")
        }
    }

    // Count media progress, never a seek jump or time spent waiting for the server.
    /// Only counted in memory while the song plays. The statistics get it once, when the song ends or is left
    /// (`saveListen`), so no screen and no file works on them during playback.
    private var listen: (videoId: String, record: Int?, heard: Int64, song: Song?, at: Int64, mark: String)? {
        // Published only when the song changes, not on every tick of the counter.
        didSet { if PlayLog.shared.current?.id != listen?.song?.id { PlayLog.shared.current = listen?.song } }
    }

    private func countListening(delta: Double) {
        guard isPlaying, !isBuffering, let track = current, !track.isBundled,
              !PhonePolicy.offline, !PrivateSession.isOn(), MusicLibrary.shared.statsOn, delta > 0, delta < 3 else { return }
        let id = track.videoId ?? "local:" + track.id
        if let record = listen?.record, record != MusicLibrary.shared.activePlay { listen = nil }
        if let old = listen, old.mark != MusicLibrary.shared.historyMark(old.videoId) { listen = nil }
        if listen?.videoId != id {
            finishListening()
            listen = (id, nil, 0, nil, 0, MusicLibrary.shared.historyMark(id))
        }
        listen!.heard += Int64((delta * 1000).rounded())
        if listen!.song == nil, listen!.heard >= 1000 {
            var song = MusicLibrary.song(from: track) ?? Song(id: id, title: track.title,
                artists: [NameRef(name: track.displayArtist, id: nil)], album: track.album.map { NameRef(name: $0, id: nil) })
            // Statistics and taste keep only a length YouTube confirmed, never the player's guess of the moment.
            song.duration = length.verified && duration > 0 && duration < 604800 ? Int(duration.rounded()) : nil // length-ok: verified only
            listen!.song = song
            listen!.at = Int64(Date().timeIntervalSince1970 * 1000)
        }
    }

    /// Writes what was heard of the current song into the statistics and into the local taste log, which also works
    /// while the statistics are locked. One record per listen: a later call only makes it longer.
    private func saveListen() {
        guard let entry = listen, let song = entry.song else { return }
        let music = MusicLibrary.shared
        // Cleared, taken out of the history or statistics switched off meanwhile: this listen is not written.
        guard entry.mark == music.historyMark(entry.videoId), music.statsOn else { listen = nil; return }
        music.tasteLog.record(song, at: entry.at, ms: entry.heard)
        if entry.record == nil { listen?.record = music.startPlay(song, at: entry.at) }
        if let record = listen?.record { music.updatePlay(record, ms: entry.heard, final: true) }
    }

    private func finishListening() {
        saveListen()
        listen = nil
    }

    /// Called when the app leaves the screen or ends: the open play is written without waiting for the song's end.
    func flushListening() { saveListen() }

    private func noteFirstProgress() {
        guard let startup, isPlaying, player.currentItem?.status == .readyToPlay else { return }
        startup.ready()
        startup.progress()
        self.startup = nil
    }

    /// Tap to first sound of an instant start: now, less what has already played.
    private func noteInstantSound(played: Double) {
        guard let tappedAt = instant?.tappedAt else { return }
        instant?.tappedAt = nil
        let ms = (ProcessInfo.processInfo.systemUptime - tappedAt - played) * 1000
        Diag.log("instant", ["tag": Diag.tag(current?.videoId), "step": "sound", "ms": "\(Int(max(0, ms)))"])
    }

    private func tick(_ seconds: Double) {
        guard pendingSeek == nil, seconds.isFinite, !resolving, albumRun == nil, holding !== player else { return }
        if seconds > position && player.timeControlStatus == .playing {
            // Small buffer for a fast start, then a larger one: fewer radio wake-ups and fewer stalls.
            if let item = player.currentItem, sounding?.item !== item, item.preferredForwardBufferDuration < 30 {
                item.preferredForwardBufferDuration = 30
            }
            if startup != nil { noteFirstProgress() }
            noteInstantSound(played: seconds)
            followListen()
            short.add(seconds - position)
            noteSound(seconds)
            countListening(delta: seconds - position)
            letSleep()
        }
        position = seconds
        // Near the end the coming song of a mix is fetched whole: once a song.
        if !askedWhole, !onPrefix, dependencies == nil, isPlaying, duration > 0, seconds >= 30,
           mixFetchesEarly || (tailEnd ?? duration) - seconds <= MixSource.fetchNextWithin {
            let album = comingAlbum() != nil
            if !(MixSettings.active || album) || album && PhoneResources.shared.unmetered
                || MixSource.mayFetchNext(allowed: MixSettings.nextOnMobile, state: .now,
                                          canBuffer: PhonePolicy.canBufferAhead, heard: seconds,
                                          left: (tailEnd ?? duration) - seconds, eager: mixFetchesEarly) {
                askedWhole = true
                if MixSettings.active || album { prefetchAhead() }
            }
        }
        askOrderAgain(left: (tailEnd ?? duration) - seconds)
        analyseAhead()
        // A song still on its first part this late cannot be joined: the report says so.
        if onPrefix, duration > 0, duration - seconds <= 30, index + 1 < queue.count, let current,
           albumJoin(current, queue[index + 1]) {
            noteJoin(current, queue[index + 1], path: "plain", ready: false, left: duration - seconds)
        }
        if onPrefix, let playable = instant?.playable {
            instantPace?.setPosition(seconds)
            MediaFirst.playing(prefixWithAhead: playable - seconds)
            if isPlaying {
                let left = playable - seconds
                if instant?.waitingForSeamWindow == true, left < InstantPolicy.seamPrepare { advanceInstant() }
                else if left < InstantPolicy.seamPrepare + 1 { askLonger(left: left) }
            }
        }
        if sleepAfterSong, duration > 0, SleepFade.enabled {
            setSleepScale(SleepFade.scale(remaining: duration - seconds, window: SleepFade.song))
        }
        if endBoundary != nil, isPlaying, !stitching, seconds >= (tailEnd ?? hardEnd.seconds) {
            finishedCurrent()
            return
        }
        if isPlaying, length.overran(seconds) {
            overruns += 1
            Diag.log("overrun", ["tag": Diag.tag(current?.videoId), "position": "\(Int(seconds))",
                                 "expected": "\(Int(length.truth?.shown ?? 0))"])
            finishedCurrent()
            return
        }
        if isPlaying, Date().timeIntervalSince(lastSaved) > 15 { saveState() }
        watchDropouts()
        if let range = player.currentItem?.loadedTimeRanges.last?.timeRangeValue {
            // A prefix item is all loaded: the bar shows what of the song has really arrived.
            let end = onPrefix && instant != nil ? max(instant?.loaded ?? 0, instant?.playable ?? 0) : range.end.seconds
            if end.isFinite, abs(end - clock.buffered) > 1 { clock.buffered = end }
        }
    }

    // MARK: Song starts (diagnostics)

    private func beginTrace(_ by: String) {
        unheard = false
        trace = StartTrace(by: by, began: Diag.now(), tag: Diag.tag(current?.videoId), from: position)
        Diag.startBegan()
    }

    private func endTrace(_ result: StartTrace.Result, played: Double = 0, _ extra: [String: String] = [:]) {
        guard let done = trace else { return }
        trace = nil
        Diag.log("song", done.fields(result, at: Diag.now(), played: played).merging(extra) { old, _ in old })
        Diag.startEnded()
    }

    /// The song's clock stands at `seconds` while it plays: past the starting place, the start has been heard.
    func noteSound(_ seconds: Double) {
        guard let trace, isPlaying, seconds > trace.from + 0.01 else { return }
        endTrace(.ok, played: (seconds - trace.from) / Double(max(startRate, 0.5)))
    }

    // MARK: Loading items

    private func loadCurrent(autoplay: Bool, startAt: Double = 0, retry: Bool = false, fresh: Bool = true,
                             avoiding: String? = nil, by: String = "tap") {
        alternativeTask?.cancel()
        alternativeTask = nil
        if !retry { endTrace(.skipped); unheard = false }
        if autoplay { MixModels.prewarmIfIdle(playing: true) }
        ignoredEnd?.cancel()
        ignoredEnd = nil
        step("load", by)
        endAlbum()
        // A song picked by hand ends the mix that was being heard; a mix moving the queue on does not.
        if by != "mix" && by != "mix4" { endMixing() }
        let marked = Diag.now()
        defer { Diag.mark("load", since: marked) }
        cancelCollection()
        selectionID = nil
        loadGeneration = UUID()
        clearEndBoundary()
        sounding = nil
        noteFetchedNext()
        askedWhole = false
        askedOrderAgain = false
        startRate = 1
        rateTask?.cancel()
        started = false
        waitingForEQ = false
        endInstant()
        replaced = player.currentItem == nil ? "none" : player.timeControlStatus == .paused ? "paused" : "playing"
        let teardown = Diag.now()
        // Muted, it runs until the coming song is heard (`hold`), if that is the song being loaded.
        if early == nil || early !== standby?.player || !autoplay { endHold() }
        if holding !== player { player.pause() }
        // Left off after a mix or a join: put back while this player is silent, never while one is sounding.
        player.automaticallyWaitsToMinimizeStalling = true
        lastLoadBy = by
        if integrated { Equalizer.shared.bind(nil, song: nil) }
        Diag.mark("teardown", since: teardown)
        cancelRadio()
        monitor?.cancel()
        startup?.cancel()
        startup = nil
        loadTask?.cancel()
        loadTask = nil
        stopFade(keepCurve: by == "mix" || by == "mix4" || by == "gapless")
        cancelTransition()
        tailTask?.cancel()
        recoveryTask?.cancel()
        recoveryTask = nil
        startWatch?.cancel()
        startWatch = nil
        if !retry { recovery = StreamRecovery(); startRetried = false; startExtensions = 0 }
        waitingForSession = false
        streaming = false
        playingID = nil
        length = PlayerLength(isYouTube: false)
        hardEnd = .invalid
        tailEnd = nil
        loadToken = nil
        seekToken = UUID()
        pendingSeek = nil
        resolving = false
        isPlaying = autoplay && current != nil
        isBuffering = isPlaying
        if !retry { finishListening() }
        followListen()
        if !autoplay || current?.videoId != preparingID { cancelPreparation() }
        if !autoplay || current?.videoId != standby?.id {
            dropEarly()
            standby = nil
        }
        statusObservation = nil
        for observer in itemObservers { NotificationCenter.default.removeObserver(observer) }
        itemObservers = []
        failure = nil
        position = startAt
        clock.buffered = 0
        length = lengthOfCurrent()
        duration = length.shown // length-apply
        guard autoplay, let track = current else {
            player.replaceCurrentItem(with: nil)
            saveState()
            publishState()
            return
        }
        if !retry {
            // A mix and a gapless join are already sounding when the queue moves on: nothing to time.
            if by == "mix" || by == "mix4" || by == "gapless" {
                Diag.log("song", ["by": by, "src": "ready", "result": "ok", "tag": Diag.tag(track.videoId)])
            } else {
                beginTrace(by)
            }
        }
        // Lock screen and Dynamic Island name the new song at once, not after its address is found.
        publishState()
        if autoplay { holdAwake() }
        // Never start a second copy of B when a mix A -> B meets an album pair B -> C.
        if (standby?.player.rate ?? 0) == 0, enterAlbum(startAt: startAt) { return }
        if integrated, autoplay, !retry, startAt == 0, !PhonePolicy.offline, PlaybackDiagnostics.shared.enabled {
            startup = .shared
            startup?.begin()
        }
        if dependencies == nil, startAt == 0, fastStart, !externalRoute, let id = track.videoId,
           let entry = standby, entry.id == id {
            // The next song is already buffered (from the network or from a saved file): use exactly that buffer.
            streaming = !entry.url.isFileURL
            LengthBook.shared.note(entry.playID, entry.duration, .stated) // length-ok: YouTube states it
            if entry.playID != id {
                clipStandIns.remove(id)
                LengthBook.shared.note(id, entry.duration, .stated) // length-ok: the row plays its pair
            }
            playingID = entry.playID
            length.truth = LengthBook.shared.trusted(entry.playID)
            applyLength()
            attach(entry.url, track: track, autoplay: autoplay, startAt: startAt)
            return
        }
        dropEarly()
        if let dependencies, let id = track.videoId, let file = dependencies.downloadedFile(id) {
            attach(file, track: track, autoplay: autoplay, startAt: startAt)
            return
        }
        // An album clip whose audio is saved plays that, whatever is saved under the clip's own id.
        if dependencies == nil, track.needsAudioVersion, let videoId = track.videoId,
           let pair = AudioVersions.shared.known(videoId), let file = OfflineAudio.file(pair) {
            if file.path.hasPrefix(AheadCache.directory.path) { AheadCache.touch(file) }
            clipStandIns.remove(videoId)
            playingID = pair
            length.truth = LengthBook.shared.trusted(pair)
            applyLength()
            attach(file, track: track, autoplay: autoplay, startAt: startAt)
            return
        }
        // A saved clip under an album song: played only when there turns out to be no audio for it.
        var savedClip: URL?
        if dependencies == nil, let videoId = track.videoId, let file = OfflineAudio.file(videoId) {
            if autoplay, !PhonePolicy.offline, track.needsAudioVersion, !AudioVersions.shared.hasNone(videoId),
               !UserDefaults.standard.bool(forKey: "phone.official"),
               OfflineAudio.isClipStandIn(file: file, videoId: videoId) {
                savedClip = file
            } else {
                if file.path.hasPrefix(AheadCache.directory.path) { AheadCache.touch(file) }
                attach(file, track: track, autoplay: autoplay, startAt: startAt)
                return
            }
        }
        if let videoId = track.videoId {
            // A YouTube Music song: find its audio address first (a few seconds; the next one is prepared ahead).
            player.replaceCurrentItem(with: nil)
            if PhonePolicy.offline || !autoplay {
                isBuffering = false
                isPlaying = false
                if autoplay { report(track, T("У приватному режимі доступні тільки збережені пісні.")) }
                publishState()
                return
            }
            if UserDefaults.standard.bool(forKey: "phone.official"), PlaylistShare.isID(videoId) {
                isPlaying = false
                isBuffering = false
                startup?.cancel()
                startup = nil
                officialTrack = track
                publishState()
                return
            }
            resolving = true
            streaming = true
            monitorProgress()
            let token = UUID()
            loadToken = token
            let tappedAt = autoplay ? ProcessInfo.processInfo.systemUptime : nil
            loadTask = Task { [weak self, dependencies, savedClip] in
                do {
                    try Task.checkCancellation()
                    if retry && fresh { await StreamResolver.shared.forget(videoId) }
                    // An album row that is a music video plays the album's audio; the queue keeps its own id.
                    var playID = videoId
                    var albumLength: Double?
                    // While the pair is looked up, the clip's own address is fetched too: guests usually get no
                    // pair, and the tap must not wait for two requests one after the other.
                    var early: Task<StreamResolver.Resolved, Error>?
                    if track.needsAudioVersion {
                        if dependencies == nil, savedClip == nil, AudioVersions.shared.known(videoId) == nil {
                            early = Task { try await StreamResolver.shared.stream(for: videoId, urgent: true, avoiding: avoiding) }
                        }
                        var found: AudioVersions.Found?
                        if let dependencies {
                            playID = await dependencies.audioVersion?(track) ?? videoId
                        } else {
                            found = await AudioVersions.shared.find(for: track)
                            // «No pair» from memory is asked once more when the song is really wanted.
                            if found?.remembered == true, AudioVersions.shared.noneIsOld(videoId), savedClip == nil,
                               !Task.isCancelled {
                                found = await AudioVersions.shared.find(for: track, fresh: true)
                            }
                            playID = found?.id ?? videoId
                            albumLength = found?.albumLength
                        }
                        if Task.isCancelled { early?.cancel() }
                        try Task.checkCancellation()
                        Diag.log("version", ["tag": Diag.tag(videoId), "type": track.videoType ?? "unknown",
                                             "play": playID == videoId ? "-" : Diag.tag(playID),
                                             "action": playID == videoId ? "noPair" : "replaced",
                                             "src": found?.source ?? "-", "why": found?.why ?? "-",
                                             "seen": "\(found?.seen ?? 0)",
                                             "listed": "\(Int(albumLength ?? 0))"])
                    }
                    let standIn = playID == videoId && track.needsAudioVersion
                    if let self, self.loadToken == token {
                        if standIn { self.clipStandIns.insert(videoId) } else { self.clipStandIns.remove(videoId) }
                    }
                    if let savedClip {
                        if playID == videoId {
                            guard let self else { return }
                            guard self.loadToken == token else { self.staleResultsIgnored += 1; return }
                            self.playSavedClip(savedClip, track: track)
                            return
                        }
                        // The pair is known: the cached clip goes. A download is replaced by Downloads itself.
                        if savedClip.path.hasPrefix(AheadCache.directory.path)
                            || savedClip.path.hasPrefix(TripCache.directory.path) {
                            try? FileManager.default.removeItem(at: savedClip)
                            Diag.log("clipcache", ["tag": Diag.tag(videoId), "action": "dropped"])
                        }
                    }
                    // The album audio of a clip may be saved already (ColdFetch keeps it under its own id).
                    if dependencies == nil, playID != videoId, let saved = OfflineAudio.file(playID) {
                        early?.cancel()
                        guard let self else { return }
                        guard self.loadToken == token else { self.staleResultsIgnored += 1; return }
                        self.resolving = false
                        self.streaming = false
                        self.playingID = playID
                        self.length.truth = LengthBook.shared.trusted(playID)
                        self.applyLength()
                        if saved.path.hasPrefix(AheadCache.directory.path) { AheadCache.touch(saved) }
                        self.attach(saved, track: track, autoplay: self.isPlaying, startAt: self.position)
                        return
                    }
                    let source: StreamResolver.Resolved
                    if let early, playID == videoId {
                        source = try await withTaskCancellationHandler(operation: { try await early.value },
                                                                       onCancel: { early.cancel() })
                    } else if let dependencies {
                        early?.cancel()
                        source = .init(url: try await dependencies.resolve(playID), expires: .distantFuture,
                                       duration: dependencies.resolvedLength)
                    } else {
                        early?.cancel()
                        source = try await StreamResolver.shared.stream(for: playID, urgent: true, avoiding: avoiding)
                    }
                    guard let self else { return }
                    guard self.loadToken == token else { self.staleResultsIgnored += 1; return }
                    self.startup?.resolved(source)
                    if track.artist?.isEmpty != false, let artist = source.artist, !artist.isEmpty,
                       self.current?.id == track.id {
                        self.queue[self.index].artist = artist
                        if self.integrated { MusicLibrary.shared.fillArtist(id: videoId, name: artist) }
                    }
                    self.playingID = playID
                    if track.needsAudioVersion {
                        let wrong = Self.wrongRecording(stated: source.duration, listed: albumLength) // length-ok: diagnostics
                        Diag.log("recording", ["tag": Diag.tag(videoId), "play": Diag.tag(playID),
                                               "stated": "\(Int(source.duration ?? 0))", // length-ok: diagnostics
                                               "listed": "\(Int(albumLength ?? 0))",
                                               "wrong": "\(wrong)", "standIn": "\(standIn)"])
                    }
                    LengthBook.shared.note(playID, source.duration, .stated) // length-ok: YouTube states it
                    // The row's number is what plays for it: the pair's length, or the stand-in clip's own.
                    if playID != videoId, LengthBook.shared.trusted(videoId) == nil || track.needsAudioVersion {
                        LengthBook.shared.note(videoId, source.duration, .stated) // length-ok: YouTube states it
                    }
                    self.length.truth = LengthBook.shared.trusted(playID)
                    self.applyLength()
                    // The first seconds at once, the rest while they play. Anything wrong: the paths below.
                    if dependencies == nil, self.length.truth == nil || !self.instantAllowed(playID, retry: retry) {
                        Diag.log("instant", ["tag": Diag.tag(videoId), "step": "skip", "why": self.instantSkip(retry: retry)])
                    }
                    if self.length.truth != nil, self.instantAllowed(playID, retry: retry) {
                        self.startup?.event("Instant head")
                        var reason = ""
                        do {
                            var head = try await InstantFetch.head(source, id: playID)
                            guard self.loadToken == token else { self.staleResultsIgnored += 1; return }
                            Diag.log("instant", ["tag": Diag.tag(videoId), "step": "head", "ms": "\(head.ms)",
                                                 "bytes": "\(head.data.count)", "seconds": String(format: "%.1f", head.seconds),
                                                 "cached": "\(head.cached)",
                                                 "rate": "\(Int((NetPace.shared.rate ?? 0) / 1024))",
                                                 "rtt": "\(Int(NetPace.shared.rtt * 1000))",
                                                 "hs": String(format: "%.0f", InstantPolicy.headSeconds(rate: NetPace.shared.rate, audio: head.audio)),
                                                 "net": PhoneResources.shared.unmetered ? "wifi" : "cell"])
                            // On a slow link the first part comes before the first sound, or the song would stop at once.
                            let measured = NetPace.shared.rate
                            let rate = measured ?? Double(head.data.count) / max(0.05, Double(head.ms) / 1000)
                            let enough = InstantPolicy.mayStart(rate: rate, headLeft: head.seconds, rtt: NetPace.shared.rtt)
                            if Self.instantNeedsGate(cached: head.cached, measured: measured, mayStart: enough) {
                                Diag.log("instant", ["tag": Diag.tag(videoId), "step": "gate", "rate": "\(Int(rate / 1024))",
                                                     "cached": "\(head.cached)",
                                                     "head": String(format: "%.1f", head.seconds)])
                                head = try await InstantFetch.extended(head, url: source.url, rate: rate)
                                guard self.loadToken == token else { self.staleResultsIgnored += 1; return }
                            }
                            self.resolving = false
                            self.streaming = false
                            self.instant = InstantState(id: track.id, dir: head.dir, playable: head.seconds, tappedAt: tappedAt,
                                                        audio: head.audio)
                            self.instant?.client = StreamResolver.issuer(of: source.url)
                            self.instant?.header = head.data.count - Int(head.seconds * head.audio)
                            MediaFirst.playing(prefixWithAhead: head.seconds)
                            self.trace?.source = "instant"
                            self.attach(head.file, track: track, autoplay: self.isPlaying, startAt: self.position)
                            self.player.automaticallyWaitsToMinimizeStalling = false // the seam stops it on the host clock
                            self.followInstant(source.url, id: playID, head: head)
                            return
                        } catch {
                            reason = error is InstantFetch.Unusable ? "format" : error is ColdFetch.TooLarge ? "tooLarge"
                                : (error as? Net.HTTPError).map { "http\($0.code)" } ?? "\(StreamResolver.kind(of: error))"
                        }
                        guard self.loadToken == token else { self.staleResultsIgnored += 1; return }
                        Diag.log("instant", ["tag": Diag.tag(videoId), "result": "fallback", "reason": reason])
                    }
                    // `resolving` stays on while the file is fetched: the stall watchers wait as for an address.
                    if self.coldFetchAllowed(playID, retry: retry) {
                        self.startup?.event("Cold fetch")
                        var fetched: ColdFetch.Fetched?
                        var refusal = ""
                        do {
                            fetched = try await ColdFetch.fetch(source.url, id: playID, energySaving: PhonePolicy.energySaving)
                        } catch is ColdFetch.TooLarge {
                            refusal = "tooLarge"
                        } catch is ColdFetch.TooSlow {
                            refusal = "tooSlow"
                        } catch {
                            refusal = (error as? Net.HTTPError).map { "http\($0.code)" } ?? "\(StreamResolver.kind(of: error))"
                        }
                        // Another tap or a pause cancelled this load: nothing more to do.
                        guard self.loadToken == token else { self.staleResultsIgnored += 1; return }
                        if let fetched {
                            Diag.log("coldFetch", ["tag": Diag.tag(videoId), "ms": "\(fetched.ms)", "bytes": "\(fetched.bytes)",
                                                   "parts": "\(fetched.parts)",
                                                   "net": PhoneResources.shared.unmetered ? "wifi" : "cell"])
                            self.resolving = false
                            self.streaming = false
                            if self.trace?.source == "-" { self.trace?.source = "fetched" }
                            self.attach(fetched.file, track: track, autoplay: self.isPlaying, startAt: self.position)
                            return
                        }
                        // Anything wrong: the old streaming path, with its own recovery of a refused address.
                        Diag.log("coldFetch", ["tag": Diag.tag(videoId), "result": "fallback", "reason": refusal])
                    }
                    self.resolving = false
                    self.attach(source.url, track: track, autoplay: self.isPlaying, startAt: self.position)
                } catch {
                    guard let self else { return }
                    guard self.loadToken == token else { self.staleResultsIgnored += 1; return }
                    self.resolving = false
                    // A cancellation of ours changes the load token; this one is the system's: ask once more.
                    if StreamResolver.kind(of: error) == .cancelled {
                        if !retry, self.isPlaying { self.loadCurrent(autoplay: true, startAt: self.position, retry: true) }
                        else { self.pause(reason: "resolveCancelled") }
                        return
                    }
                    if let savedClip, FileManager.default.fileExists(atPath: savedClip.path) {
                        self.playSavedClip(savedClip, track: track)
                        return
                    }
                    let login = (error as? StreamResolver.Failure)?.needsLogin == true
                    // A lookup that fails while recovering counts as one of the quiet attempts.
                    if !login, self.recovery.attempts > 0, self.isPlaying {
                        self.streaming = true
                        self.streamFailure(track, allowRetry: true)
                        return
                    }
                    Diag.log("error", ["tag": Diag.tag(videoId), "kind": "\(StreamResolver.kind(of: error))", "retry": "\(retry)"])
                    // A song behind a sign-in is never an alert: another version of it plays, or it is skipped.
                    // A bot check is about the phone, not the song: it is shown once, without more requests.
                    if login { self.clearPreloading() }
                    if login, StreamResolver.kind(of: error) != .verificationRequired {
                        self.replaceRestricted(track)
                        return
                    }
                    self.report(track, error.localizedDescription, login: login)
                }
            }
            saveState()
            publishState()
            return
        }
        guard let url = track.fileURL, FileManager.default.fileExists(atPath: url.path) else {
            player.replaceCurrentItem(with: nil)
            report(track, T("Файл не знайдено. Можливо, його видалено."))
            saveState()
            publishState()
            return
        }
        attach(url, track: track, autoplay: autoplay, startAt: startAt)
    }

    /// Media requests carry the user agent of the player client that issued the address (visionOS addresses need it).
    private func makeItem(_ url: URL) -> AVPlayerItem {
        if let make = dependencies?.makeItem { return make(url) }
        let headers = StreamResolver.mediaHeaders(for: url)
        guard !headers.isEmpty else { return AVPlayerItem(url: url) }
        return AVPlayerItem(asset: AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers]))
    }

    /// Puts a ready item into the player (a local file, or a YouTube Music song once its address is known).
    private func attach(_ url: URL, track: Track, autoplay: Bool, startAt: Double) {
        Diag.count("attach")
        if url.path.hasPrefix(AheadCache.directory.path) { short.hold(url.deletingPathExtension().lastPathComponent) }
        if integrated {
            // The covers around this song are decoded ahead, off the main thread, so no view has to do it as
            // it appears.
            let near = [index - 1, index, index + 1].filter(queue.indices.contains)
                .map { YTParser.resize(queue[$0].thumbnail, 120) }
            Task { await CoverWarmup.ahead(near) }
        }
        let marked = Diag.now()
        defer { Diag.mark("attach", since: marked) }
        let item: AVPlayerItem
        let prepared = standby?.url == url ? standby : nil
        // Taken over here: below it is either promoted or paused.
        if let early, early === prepared?.player { self.early = nil }
        let primed = prepared.map { $0.player === primedStandby } ?? false
        let useBuffer = fastStart && !externalRoute && startAt == 0 && autoplay
        clearPreloading()
        if useBuffer, let standby = prepared?.player, let buffered = standby.currentItem,
           buffered.status != .failed, standby.status != .failed {
            // AVPlayerItem belongs to one player. Promote that player so its decoded buffer survives.
            controlObservation = nil
            if let timeObserver { player.removeTimeObserver(timeObserver) }
            if holding !== player {
                player.pause()
                player.replaceCurrentItem(with: nil)
            }
            player = standby
            step("promote", "status=\(player.timeControlStatus.rawValue),rate=\(player.rate),"
                + "waits=\(player.automaticallyWaitsToMinimizeStalling)")
            // Not on a player that is already sounding.
            if player.rate == 0 {
                player.cancelPendingPrerolls()
                player.allowsExternalPlayback = true
                player.isMuted = false
                // Its sound is here: weighing up the buffer first only delays it. `waitAgainIfStalled` puts the
                // wait back.
                if player.automaticallyWaitsToMinimizeStalling == primed {
                    player.automaticallyWaitsToMinimizeStalling = !primed
                }
                if primed { joinedAt = CACurrentMediaTime() }
            } else {
                assert(player.allowsExternalPlayback && !player.isMuted)
            }
            item = buffered
            observePlayer()
        } else {
            endHold()
            // A stitched song that could not be promoted must not keep playing next to the new item.
            prepared?.player.pause()
            item = makeItem(url)
        }
        let promoted = player.currentItem === item
        if promoted, player.rate != 0 {
            sounding = SoundingTouch(since: CACurrentMediaTime(), tag: Diag.tag(track.videoId), item: item)
        }
        step("attach", promoted ? "ready" : "new")
        if !promoted { lastLoadBy = "" } // a new item is not sounding yet, however its song was reached
        if trace?.source == "-" { trace?.source = promoted ? "ready" : url.isFileURL ? "file" : "stream" }
        attachedAt = promoted ? nil : CACurrentMediaTime()
        if !url.isFileURL { Diag.count("net.avplayer") }
        Diag.log("start", ["tag": Diag.tag(track.videoId), "source": promoted ? "standby" : url.isFileURL ? "file" : "network"]
            .merging(Diag.title(track.title)) { old, _ in old })
        if sounding?.item === item {
            fadeIn = nil
            if sleepScale != 1 { applyVolume(player, 1, track: track) }
        } else if fadeIn != nil && promoted {
            applyVolume(player, 0, track: track)
        } else {
            applyVolume(player, 1, track: track)
            fadeIn = nil
        }
        #if DEBUG
        usedPreparedAudio = promoted
        #endif
        if let startup {
            let ready = promoted && item.status == .readyToPlay &&
                item.loadedTimeRanges.contains { $0.timeRangeValue.duration.seconds > 0.1 }
            startup.attaching(prepared: ready)
            if item.status == .readyToPlay { startup.ready() }
        }
        if !promoted { item.preferredForwardBufferDuration = 1.5 }
        if onPrefix, let playable = instant?.playable { Self.stop(item, atEndOfPrefix: playable) }
        let generation = loadGeneration
        if integrated || dependencies?.makePlayer != nil,
           let setup = Equalizer.shared.bind(item, song: track.videoId ?? track.id, sounding: sounding?.item === item) {
            startup?.event("EQ installation")
            waitingForEQ = true
            step("eq.wait")
            Task { [weak self] in
                await setup.value
                guard let self, self.loadGeneration == generation, self.player.currentItem === item else { return }
                self.startup?.event("EQ installation finished")
                self.step("eq.done")
                self.waitingForEQ = false
                self.startIfReady()
            }
        }
        pendingSeek = startAt > 0 ? startAt : nil
        observeItem(item, track: track, promoted: promoted, generation: generation)
        if !promoted { player.replaceCurrentItem(with: item) }
        monitorProgress()
        watchStart(track)
        saveState()
        publishState()
        // A song already buffered starts in this turn of the run loop, after a skip and after the end of the one
        // before: the status observer's turn comes after the screens have been drawn for the new song, and the silence
        // lasts that long.
        if promoted, item.status == .readyToPlay, ["next", "tap", "auto"].contains(lastLoadBy) { startIfReady() }
    }

    /// Status, end and failure of the item that is now playing.
    private func observeItem(_ item: AVPlayerItem, track: Track, promoted: Bool, generation: UUID) {
        statusObservation = item.observe(\.status, options: promoted ? [.initial, .new] : [.new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.player.currentItem === item else { return }
                self.itemStatusChanged(item, track: track)
            }
        }
        let center = NotificationCenter.default
        itemObservers.append(center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            let notified = CMClockGetTime(CMClockGetHostTimeClock())
            Task { @MainActor in
                self?.step("item.end")
                guard let self else { return }
                // A stitch may still be cancelled after this end was ignored: the end is then delivered once.
                if self.stitching, self.player.currentItem === item, self.isPlaying {
                    self.deliverIgnoredEnd(item, generation: generation)
                }
                // A scheduled stitch moves the queue on itself: the old song's end must not move it a second time.
                guard self.player.currentItem === item, self.isPlaying, !self.stitching,
                      self.holding !== self.player else { return }
                // At a join the old item ends where the new one takes over: that is not the song's end.
                if self.seaming {
                    self.seamEndNotification = notified
                    return
                }
                if self.onPrefix { self.prefixRanOut(); return }
                self.finishedCurrent(ObjectIdentifier(item), generation: generation)
            }
        })
        itemObservers.append(center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.player.currentItem === item else { return }
                self.streamFailure(track, allowRetry: true)
            }
        })
    }

    /// The code switch and the person's own («Миттєвий старт»). Off: everything goes as before the instant start.
    static var instantOn: Bool {
        InstantFetch.enabled && UserDefaults.standard.object(forKey: instantKey) as? Bool != false
    }

    static let instantKey = "phone.instant"
    static let instantMovedKey = "phone.instant.on0731"
    /// Once: «Миттєвий старт» goes on again. It was switched off while its join to the whole file repeated a moment of
    /// the song; the owner asked for the start at once (31.12). Switched off after this, it stays off.
    static func moveInstantOn(_ defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: instantMovedKey) else { return }
        defaults.removeObject(forKey: instantKey)
        defaults.set(true, forKey: instantMovedKey)
    }

    /// The first thing that keeps a tapped song from starting from its head, for the report.
    nonisolated static func instantSkipReason(noLength: Bool, retry: Bool, position: Double, paused: Bool, airplay: Bool,
                                              saver: Bool, lowData: Bool, off: Bool, cacheLimit: Bool) -> String {
        if noLength { return "noLength" }
        if retry { return "retry" }
        if position != 0 { return "position" }
        if paused { return "paused" }
        if airplay { return "airplay" }
        if saver { return "saver" }
        if lowData { return "lowData" }
        if off { return "off" }
        return cacheLimit ? "cacheLimit" : "noCacheFile"
    }

    private func instantSkip(retry: Bool) -> String {
        Self.instantSkipReason(noLength: length.truth == nil, retry: retry, position: position, paused: !isPlaying,
                               airplay: externalRoute, saver: StreamQuality.saving,
                               lowData: PhoneResources.shared.constrainedNetwork,
                               off: !Self.instantOn || UserDefaults.standard.object(forKey: "phone.coldFetch") as? Bool == false,
                               cacheLimit: AheadCache.limit < ColdFetch.maxBytes + 20_000_000)
    }

    private func instantAllowed(_ id: String, retry: Bool) -> Bool {
        Self.instantOn && coldFetchAllowed(id, retry: retry)
    }

    /// The rest of the file has a task of its own: a pause cancels `loadTask`, and must not stop the download.
    private func followInstant(_ url: URL, id: String, head: InstantFetch.Head) {
        short.hold(id)
        let generation = loadGeneration
        let pace = InstantFetch.Pace()
        instantPace = pace
        let store: InstantStore
        do { store = try InstantStore(head: head) } catch { instantFailed(error, generation: generation); return }
        instant?.store = store
        runInstant(url, id: id, head: head, store: store, pace: pace, generation: generation)
    }

    private func runInstant(_ url: URL, id: String, head: InstantFetch.Head, store: InstantStore,
                            pace: InstantFetch.Pace, generation: UUID) {
        let saving = PhonePolicy.energySaving
        instantTask = Task(priority: .userInitiated) { [weak self] in
            do {
                try await InstantFetch.rest(url, id: id, head: head, store: store, energySaving: saving, pace: pace) { [weak self] event in
                    Task { @MainActor [weak self] in self?.instantEvent(event, generation: generation) }
                }
            } catch {
                guard !(error is CancellationError), !Task.isCancelled else { return }
                if StreamResolver.isForbidden(error) {
                    self?.rescueInstant(url, id: id, head: head, store: store, pace: pace, generation: generation, error: error)
                } else {
                    self?.instantFailed(error, generation: generation)
                }
            }
        }
    }

    /// The server refused the address while the song plays from its first part: another client's address for the same
    /// file goes on where the bytes stopped, and that client's ad window passes behind what is already here.
    private func rescueInstant(_ url: URL, id: String, head: InstantFetch.Head, store: InstantStore,
                               pace: InstantFetch.Pace, generation: UUID, error: Error) {
        guard loadGeneration == generation, onPrefix, let client = instant?.client else {
            instantFailed(error, generation: generation)
            return
        }
        instant?.refused = client
        // Once: a second refusal ends the load the ordinary way.
        guard instant?.rescue == nil else {
            Task { [weak self] in await self?.noteRefused(id, client: client) }
            instantFailed(error, generation: generation)
            return
        }
        let began = ProcessInfo.processInfo.systemUptime
        instant?.rescue = Task(priority: .userInitiated) { [weak self] in
            await self?.noteRefused(id, client: client)
            let other = try? await StreamResolver.shared.stream(for: id, urgent: true, avoiding: client)
            guard let self, !Task.isCancelled, self.loadGeneration == generation, self.onPrefix else { return }
            let issuer = other.flatMap { StreamResolver.issuer(of: $0.url) }
            let same = issuer != client
                && (other.map { InstantFetch.sameFile(head: head.total, headURL: url, other: $0) } ?? false)
            Diag.log("instant", ["tag": Diag.tag(self.current?.videoId), "step": "rescue", "client": issuer ?? "-",
                                 "same": "\(same)", "ms": "\(Int((ProcessInfo.processInfo.systemUptime - began) * 1000))"])
            guard let other, same else { self.instantFailed(error, generation: generation); return }
            self.instant?.client = issuer
            self.instant?.refused = nil
            self.runInstant(other.url, id: id, head: head, store: store, pace: pace, generation: generation)
        }
    }

    private func instantEvent(_ event: InstantFetch.Event, generation: UUID) {
        guard loadGeneration == generation, instant != nil else { return }
        switch event {
        case let .progress(bytes):
            if let state = instant {
                instant?.loaded = InstantFetch.loadedSeconds(bytes: bytes, header: state.header, audio: state.audio)
            }
            return
        case let .wholeComing(eta):
            instant?.wholeBy = ProcessInfo.processInfo.systemUptime + eta
            return
        case let .longer(file, seconds):
            Diag.log("instant", ["tag": Diag.tag(current?.videoId), "step": "longer", "seconds": String(format: "%.1f", seconds)])
            if instant?.pending?.whole != true { instant?.pending = InstantPending(file: file, seconds: seconds, whole: false) }
        case let .whole(file, bytes, ms):
            Diag.log("instant", ["tag": Diag.tag(current?.videoId), "step": "whole", "ms": "\(ms)", "bytes": "\(bytes)"])
            instant?.pending = InstantPending(file: file, seconds: nil, whole: true)
        }
        advanceInstant()
    }

    private func instantFailed(_ error: Error, generation: UUID) {
        guard loadGeneration == generation, onPrefix else { return }
        Diag.log("instant", ["tag": Diag.tag(current?.videoId), "result": "restFailed",
                             "reason": (error as? Net.HTTPError).map { "http\($0.code)" } ?? "\(StreamResolver.kind(of: error))"])
        instant?.failed = true
        // What is here keeps playing; at its end the song goes on the old way, from that place.
        if instant?.ranOut == true { abandonInstant("restFailed") }
    }

    /// Gives the instant start up: the song is loaded again the old way (a fresh address, the stream), where it is.
    private func abandonInstant(_ reason: String) {
        guard instant != nil else { return }
        let refused = instant?.refused
        Diag.log("instant", ["tag": Diag.tag(current?.videoId), "result": "abandoned", "reason": reason])
        endInstant()
        // After a refusal the resolver may already hold the other client's address: it is not thrown away.
        loadCurrent(autoplay: isPlaying, startAt: position, retry: true, fresh: refused == nil, avoiding: refused)
    }

    /// A fade or a transition (a mix or a gapless join, planned or running) owns the volume and the second player.
    nonisolated static func seamWaits(fading: Bool, fadingIn: Bool, stitching: Bool, planned: Bool) -> Bool {
        fading || fadingIn || stitching || planned
    }

    /// The host time at which the playing timeline reaches `target`.
    nonisolated static func seamHostTime(_ target: CMTime, from timebase: CMTimebase) -> CMTime {
        CMSyncConvertTime(target, from: timebase, to: CMClockGetHostTimeClock())
    }

    /// Keep the limit installed before playback. Both files use the same media timeline.
    nonisolated static func seamTarget(now: CMTime, end: CMTime, nextEnd: CMTime?) -> CMTime? {
        guard now.isNumeric, end.isNumeric, end > now else { return nil }
        if let nextEnd, !nextEnd.isNumeric || nextEnd <= end { return nil }
        return end
    }

    /// Only the incoming player needs a command. The prefix already ends at target.
    static func handOver(to incoming: AVPlayer, at target: CMTime, host: CMTime) {
        incoming.setRate(1, time: target, atHostTime: host)
    }

    /// Timeline estimate, not a measurement of rendered audio. `diff`: the new player ahead (+) of where it was told to be; `stop`: the old one
    /// stopped past (+) the join. The music jumped forward (a skip) or back (a repeat) by their difference.
    nonisolated static func seamJump(diff: Double, stop: Double) -> (ms: Int, kind: String) {
        let ms = Int((diff - stop).rounded())
        return (ms, ms > 5 ? "skip" : ms < -5 ? "repeat" : "clean")
    }

    /// YouTube's header states the whole song's length, so AVPlayer does not see where a prefix's data ends: it is
    /// told, a little early (AAC's own delay makes the sound some 50 ms shorter than its samples).
    nonisolated static func prefixEnd(_ seconds: Double) -> Double { max(0, seconds - 0.08) }
    nonisolated static func stop(_ item: AVPlayerItem, atEndOfPrefix seconds: Double) {
        item.forwardPlaybackEndTime = CMTime(seconds: prefixEnd(seconds), preferredTimescale: 48_000)
    }

    /// Takes the longer or the whole file, if one has arrived and this is a moment for it.
    private func advanceInstant() {
        guard let state = instant, !state.whole, let next = state.pending, seamTask == nil else { return }
        guard current?.id == state.id else { endInstant(); return }
        // A longer prefix that does not reach the place we wait at is no use: wait for the whole file.
        // After a stop the sound comes back only with a few seconds ahead, or it would stop again at once.
        if !next.whole, state.ranOut,
           (next.seconds ?? 0) < position + InstantPolicy.resumeAhead(rate: NetPace.shared.rate ?? state.audio,
                                                                      rtt: NetPace.shared.rtt) { return }
        let joining = isPlaying && started && !state.ranOut && pendingSeek == nil
        // A whole file can arrive many seconds early. The existing prefix tick revisits this window.
        if joining, let now = player.currentItem?.currentTime().seconds,
           state.playable - now >= InstantPolicy.seamPrepare {
            instant?.waitingForSeamWindow = true
            return
        }
        instant?.waitingForSeamWindow = false
        instant?.pending = nil
        if joining { seamInstant(to: next) } else { swapInstant(to: next) }
    }

    /// Bytes of sound a longer prefix has to reach to be worth asking for, with `left` seconds still to play of the
    /// one that is playing: nil, not yet; 0, any longer one. A seam takes `seamPrepare` to get ready, so it is asked
    /// early, but then only for a good step, to keep the seams few.
    nonisolated static func skipLonger(wholeEta: Double?, left: Double) -> Bool {
        guard let wholeEta else { return false }
        return wholeEta + 0.5 < left - InstantPolicy.seamPrepare
    }

    nonisolated static func longerWanted(left: Double, playable: Double, audio: Double) -> Int? {
        guard left < InstantPolicy.seamPrepare + 1 else { return nil }
        return left < InstantPolicy.seamAt ? 0 : Int((playable + 6) * audio)
    }

    /// A longer prefix from what is on disk by now, at most one ask in 0.4 s. While the song waits at the end of a
    /// prefix, a longer one that was still too short is asked again. `left`: seconds still to play of the prefix.
    private func askLonger(left: Double = 0) {
        guard let state = instant, !state.whole, let store = state.store, seamTask == nil,
              state.pending == nil || (state.ranOut && state.pending?.whole != true) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - state.askedAt >= 0.4 else { return }
        // The whole file will be here before a seam has to be prepared: one seam less, and none mid-song.
        if !state.ranOut, Self.skipLonger(wholeEta: state.wholeBy.map { max(0, $0 - now) }, left: left) { return }
        instant?.askedAt = now
        let generation = loadGeneration
        // While the song waits, a prefix short of what it resumes with is not even written.
        let wanted = state.ranOut
            ? position + InstantPolicy.resumeAhead(rate: NetPace.shared.rate ?? state.audio, rtt: NetPace.shared.rtt) : 0
        guard let worth = Self.longerWanted(left: left, playable: state.playable, audio: state.audio) else { return }
        let reaching = max(worth, Int(wanted * state.audio))
        Task { [weak self] in
            guard let made = try? await store.longest(reaching: reaching) else { return }
            self?.instantEvent(.longer(file: made.file, seconds: made.seconds), generation: generation)
        }
    }

    /// Paused, not started yet, or waiting at the end of a prefix: the new file simply takes the old one's place.
    private func swapInstant(to next: InstantPending) {
        guard let track = current else { return }
        instantWatch?.cancel()
        instantWatch = nil
        instantAsk?.cancel()
        instantAsk = nil
        if next.whole { instant?.whole = true } else { instant?.playable = next.seconds ?? 0 }
        instant?.ranOut = false
        instant?.swaps += 1
        if let since = instant?.ranOutAt {
            let waited = ProcessInfo.processInfo.systemUptime - since
            instant?.waited += waited
            instant?.ranOutAt = nil
            Diag.log("instant", ["tag": Diag.tag(track.videoId), "step": "resume", "waited": "\(Int(waited * 1000))",
                                 "ahead": next.whole ? "whole" : String(format: "%.1f", (next.seconds ?? 0) - position)])
        }
        resolving = false
        started = false // startIfReady plays again once the new item is ready (and the seek done)
        lastLoadBy = ""
        attach(next.file, track: track, autoplay: isPlaying, startAt: position)
        player.automaticallyWaitsToMinimizeStalling = false
        Diag.log("seam", ["tag": Diag.tag(track.videoId), "to": next.whole ? "whole" : "longer", "kind": "swap",
                          "at": String(format: "%.2f", position), "n": "\(instant?.swaps ?? 0)"])
        if next.whole { finishInstant() }
    }

    /// Joins without a gap: the longer file on a second player, both switched at the same host time.
    private func seamInstant(to next: InstantPending) {
        guard let track = current, let playing = player.currentItem else { return }
        let generation = loadGeneration
        seamNext = next
        // A fade or a transition owns the volume and the second player: join after it.
        guard !Self.seamWaits(fading: fade != nil, fadingIn: fadeIn != nil, stitching: stitching,
                             planned: transitionPoint != nil) else {
            seamTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self, !Task.isCancelled, self.loadGeneration == generation else { return }
                self.cancelSeam()
                self.advanceInstant()
            }
            return
        }
        let item = AVPlayerItem(url: next.file)
        if !next.whole { Self.stop(item, atEndOfPrefix: next.seconds ?? 0) }
        let incoming = Self.makePlayer()
        incoming.automaticallyWaitsToMinimizeStalling = false
        incoming.allowsExternalPlayback = false
        incoming.isMuted = true
        let tapped = integrated ? Equalizer.shared.prepare(item, song: track.videoId ?? track.id) : nil
        incoming.replaceCurrentItem(with: item)
        seamPlayer = incoming
        seamTask = Task { [weak self] in
            // The new file is open (up to 2 s) and its equalizer tap, if any, installed.
            let opened = await Self.opened(item, incoming)
            // An install that hangs is given up after 2 s; the check below then fails the join.
            let limit = Task {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if !Task.isCancelled { tapped?.cancel() }
            }
            await tapped?.value
            limit.cancel()
            guard !Task.isCancelled else { return }
            guard opened, Equalizer.shared.tap(for: item) == nil || item.audioMix != nil else {
                self?.seamFailed(generation: generation)
                return
            }
            for _ in 0..<3 {
                guard let self, !Task.isCancelled else { return }
                guard self.loadGeneration == generation, self.isPlaying, self.player.currentItem === playing else { break }
                guard let target = Self.seamTarget(now: playing.currentTime(), end: playing.forwardPlaybackEndTime,
                                                   nextEnd: next.whole ? nil : item.forwardPlaybackEndTime) else { break }
                guard await incoming.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero),
                      incoming.status == .readyToPlay, await incoming.preroll(atRate: 1) else { continue }
                guard !Task.isCancelled else { return }
                guard self.isPlaying, self.loadGeneration == generation, self.player.currentItem === playing,
                      playing.forwardPlaybackEndTime == target, self.seamPlayer === incoming else { break }
                let clock = CMClockGetHostTimeClock()
                guard let timebase = playing.timebase else {
                    self.instant?.waitingForSeamWindow = true
                    break
                }
                let host = Self.seamHostTime(target, from: timebase)
                let lead = CMTimeGetSeconds(CMTimeSubtract(host, CMClockGetTime(clock)))
                guard lead.isFinite, lead > 0.03 else {
                    // A just-started prefix may not have a running timebase yet. Retry from its next tick.
                    if !lead.isFinite { self.instant?.waitingForSeamWindow = true }
                    break
                }
                self.seamEndNotification = nil
                self.seamHost = host
                let latencyMS = Int((self.outputLatency * 1000).rounded())
                self.applyVolume(incoming, 1, track: track)
                incoming.isMuted = false
                self.player.automaticallyWaitsToMinimizeStalling = false
                Self.handOver(to: incoming, at: target, host: host)
                // Audio is scheduled by AVFoundation. Allow the end notification before moving observers.
                try? await Task.sleep(for: .seconds(lead + 0.03))
                guard !Task.isCancelled, self.loadGeneration == generation, self.isPlaying,
                      self.player.currentItem === playing, self.seamPlayer === incoming else { return }
                let endMS = self.seamEndNotification.map {
                    String(Int((CMTimeSubtract($0, host).seconds * 1000).rounded()))
                } ?? "-"
                self.seamHost = nil
                self.seamPlayer = nil
                self.seamNext = nil
                self.seamTask = nil
                // Sample the outgoing media clock before detaching its item.
                let stop = (playing.currentTime().seconds - target.seconds) * 1000
                // Before the promotion: the whole file's first status callback must see it as the whole file (lengths).
                if next.whole { self.instant?.whole = true } else { self.instant?.playable = next.seconds ?? 0 }
                self.instant?.swaps += 1
                let swaps = self.instant?.swaps ?? 0
                self.promoteSeam(incoming, item: item, track: track)
                if next.whole {
                    self.finishInstant()
                    if self.started { self.prepareNext() }
                }
                self.advanceInstant()
                let seek = self.seekToken
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard self.loadGeneration == generation, self.player.currentItem === item,
                      self.seekToken == seek, self.isPlaying else { return }
                let elapsed = CMTimeGetSeconds(CMTimeSubtract(CMClockGetTime(clock), host))
                let diff = (item.currentTime().seconds - target.seconds - elapsed) * 1000
                if diff.isFinite, stop.isFinite {
                    self.measureJoint(incoming, by: "seam")
                    let jump = Self.seamJump(diff: diff, stop: stop)
                    Diag.log("seam", ["tag": Diag.tag(track.videoId), "to": next.whole ? "whole" : "longer",
                                      "at": String(format: "%.2f", target.seconds), "diff": "\(Int(diff.rounded()))",
                                      "stop": "\(Int(stop.rounded()))", "jump": "\(jump.ms)", "heard": jump.kind, "n": "\(swaps)",
                                      "lead": "\(Int(lead * 1000))", "end": endMS, "lat": "\(latencyMS)"])
                }
                return
            }
            self?.seamFailed(generation: generation)
        }
    }

    /// Both the item and its player have said whether they can play; false after 2 s without an answer.
    private static func opened(_ item: AVPlayerItem, _ player: AVPlayer) async -> Bool {
        let both = item.publisher(for: \.status).combineLatest(player.publisher(for: \.status))
            .first { $0.0 != .unknown && $0.1 != .unknown }
            .timeout(.seconds(2), scheduler: DispatchQueue.main)
        for await (first, second) in both.values { return first == .readyToPlay && second == .readyToPlay }
        return false
    }

    private func promoteSeam(_ incoming: AVPlayer, item: AVPlayerItem, track: Track) {
        let marked = Diag.now()
        defer { Diag.mark("attach", since: marked) }
        Diag.count("attach")
        let old = player
        if let timeObserver { old.removeTimeObserver(timeObserver); self.timeObserver = nil }
        controlObservation = nil
        statusObservation = nil
        for observer in itemObservers { NotificationCenter.default.removeObserver(observer) }
        itemObservers = []
        player = incoming
        player.allowsExternalPlayback = true
        observePlayer()
        if integrated { _ = Equalizer.shared.bind(item, song: track.videoId ?? track.id) }
        observeItem(item, track: track, promoted: true, generation: loadGeneration)
        old.pause()
        old.replaceCurrentItem(with: nil)
        refreshClock()
        publishState()
    }

    /// The original end stays in place even when a join is cancelled.
    private func cancelSeam() {
        seamTask?.cancel()
        seamTask = nil
        seamPlayer?.pause()
        seamPlayer?.replaceCurrentItem(with: nil)
        seamPlayer = nil
        if let next = seamNext, instant?.pending == nil { instant?.pending = next }
        seamNext = nil
        if seaming {
            seamHost = nil
            refreshClock()
        }
    }

    /// The new file stays pending: it takes the prefix's place at its end, or after a pause.
    private func seamFailed(generation: UUID) {
        guard loadGeneration == generation, onPrefix else { return }
        let now = player.currentItem?.currentTime().seconds ?? position
        Diag.log("seam", ["tag": Diag.tag(current?.videoId), "result": "failed",
                          "left": String(format: "%.1f", (instant?.playable ?? now) - now)])
        cancelSeam()
    }

    private func prefixRanOut() {
        guard onPrefix, let track = current else { return }
        if instant?.failed == true { position = instant.map { Self.prefixEnd($0.playable) } ?? position; abandonInstant("restFailed"); return }
        cancelSeam()
        instant?.ranOut = true
        instantPace?.hurry()
        position = instant.map { Self.prefixEnd($0.playable) } ?? position
        instantPace?.setPosition(position)
        resolving = true // the watchers and the ring show waiting, as for an address
        isBuffering = isPlaying
        instant?.stalls += 1
        instant?.ranOutAt = ProcessInfo.processInfo.systemUptime
        if let store = instant?.store {
            let at = String(format: "%.1f", position), tag = Diag.tag(track.videoId)
            Task {
                let kb = await store.contiguous / 1024
                Diag.log("instant", ["tag": tag, "step": "ranOut", "at": at, "ahead": "\(kb)KB",
                                     "rate": "\(Int((NetPace.shared.rate ?? 0) / 1024))"])
            }
        }
        publishState()
        watchInstant()
        advanceInstant()
    }

    /// Waiting for the next file: 20 s, then the old way.
    private func watchInstant() {
        instantWatch?.cancel()
        let generation = loadGeneration
        instantWatch = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard let self, !Task.isCancelled, self.loadGeneration == generation, self.isPlaying,
                  self.instant?.ranOut == true else { return }
            self.resolving = false
            self.abandonInstant("timeout")
        }
        instantAsk?.cancel()
        instantAsk = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.loadGeneration == generation, self.instant?.ranOut == true else { return }
                self.askLonger()
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    /// The whole file plays (or the song is left): the prefix files go.
    /// The folder whose whole-file copy the player is on after the last seam: it goes with the next load.
    private var keptInstantDir: URL?

    private func dropInstantFolder(_ dir: URL, after seconds: UInt64 = 5) {
        Task.detached(priority: .utility) { // the players have let go of the files by then
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            try? FileManager.default.removeItem(at: dir)
        }
    }

    private func finishInstant() {
        guard let state = instant else { return }
        instant = nil
        state.rescue?.cancel()
        let waited = state.waited + (state.ranOutAt.map { ProcessInfo.processInfo.systemUptime - $0 } ?? 0)
        Diag.log("instant", ["step": "done", "stalls": "\(state.stalls)", "waited": "\(Int(waited * 1000))",
                             "seams": "\(state.swaps)", "rate": "\(Int((NetPace.shared.rate ?? 0) / 1024))",
                             "minRate": "\(Int((NetPace.shared.lowest ?? 0) / 1024))",
                             "net": PhoneResources.shared.routeName])
        instantWatch?.cancel()
        instantWatch = nil
        instantAsk?.cancel()
        instantAsk = nil
        MediaFirst.done()
        player.automaticallyWaitsToMinimizeStalling = true
        let full = state.dir.appendingPathComponent(InstantFetch.fullName)
        if state.whole, FileManager.default.fileExists(atPath: full.path) {
            keptInstantDir = state.dir
        } else {
            dropInstantFolder(state.dir)
        }
    }

    private func endInstant() {
        cancelSeam()
        if let dir = keptInstantDir {
            keptInstantDir = nil
            dropInstantFolder(dir, after: 60) // in a mix the old song still sounds as the outgoing one
        }
        instantTask?.cancel()
        instantTask = nil
        instantPace = nil
        finishInstant()
    }

    /// As long as the next song may be held, it may be used: on a hot phone it was held and then thrown away.
    private var fastStart: Bool { keepsNext(.now) }

    /// A change of the network or the heat does not throw away what is already fetched: that saves nothing, and the
    /// next song then begins with silence.
    private func keepsNext(_ state: WorkState) -> Bool {
        let fetched = standby.map { $0.player === primedStandby } ?? false
        return PhonePolicy.keepsNext(state, fetched: fetched)
    }

    /// The tapped song is fetched whole and played from disk (ColdFetch) unless something argues for the stream.
    private func coldFetchAllowed(_ id: String, retry: Bool) -> Bool {
        dependencies == nil && !retry && position == 0 && isPlaying && !externalRoute
            && !StreamQuality.saving && !PhoneResources.shared.constrainedNetwork
            && UserDefaults.standard.object(forKey: "phone.coldFetch") as? Bool != false
            && AheadCache.limit >= ColdFetch.maxBytes + 20_000_000 && AheadCache.file(id) != nil
    }

    func changePrivacy(_ enabled: Bool) {
        clearPreloading()
        aheadTask?.cancel()
        if enabled {
            PlaybackDiagnostics.shared.enabled = false
            privateQueue = true
            officialTrack = nil
            Link.shared.syncOn = false
            Link.shared.enabled = false
            TripCache.shared.cancel()
            AheadCache.shared.cancel()
            Downloads.shared.cancelPending()
            if streaming || onPrefix { pause(); player.replaceCurrentItem(with: nil) }
            endInstant()
            Task { await HeadCache.shared.clear() }
            listen = nil
            Net.cancelPending()
            Task { await StreamResolver.shared.clear(); await YTMusic.shared.resetVisitor() }
        } else {
            // Do not publish private playback into the restored queue.
            leaveProfile()
            privateQueue = false
            enterProfile()
        }
        publishState()
    }

    private var externalRoute: Bool {
        player.isExternalPlaybackActive || AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .airPlay }
    }

    /// AirPlay switched on in the middle of a joint: two players cannot both go there.
    private func dropJointOnExternalRoute() {
        if albumRun != nil {
            if !albumRouteOK { leaveAlbum("route") }
            return
        }
        guard externalRoute, stitching || outgoing != nil || transitionPoint != nil else { return }
        stopFade()
        cancelTransition()
    }

    func powerChanged() {
        // A joint that is sounding is already in the buffers: cutting it saves nothing and A would jump back.
        let joining = stitching && (armedMix != nil || bridgePlayer != nil)
        let state = WorkState.now
        if !MixModels.cool { MixModels.stopWarm("heat") }
        let budget = MixPreparationBudget(state)
        let previous = observedBudget
        observedBudget = budget
        if !keepsNext(state), !joining {
            step("power.noBuffer", "thermal=\(state.thermal.rawValue),constrained=\(state.constrained),"
                + "saving=\(state.dataSaving),eco=\(state.eco),off=\(state.resolveOff)")
            cancelStitch()
            standby = nil
        }
        if !PhonePolicy.canResolveAhead { cancelPreparation(); aheadTask?.cancel() }
        let clockChanged = limitedPower != PhonePolicy.energySaving(state) || observedBackground != state.background
        guard previous != budget || clockChanged else { return }
        if previous != budget {
            Task { await MixAnalysisQueue.shared.cancelDisallowed() }
        }
        // Low Power Mode still allows a buffered fallback. Leave its boundary and any audible joint alone.
        if previous.canAnalyse && !budget.canAnalyse && !awaitingBuffer && listenedPair != nil {
            mixTask?.cancel()
            mixTask = nil
            mixPending = false
        }
        if !budget.canBufferAhead {
            if !joining {
                cancelTransition()
                if outgoing == nil, bridgePlayer == nil { stopFade() }
                // The next song is still held: without an overlap the two are joined with no gap.
                planStitch()
            }
            // Only the tail: the same read also finds the song's length, which goes on.
            tailDropped = true
            CoverMemory.clear()
        }
        guard clockChanged else { return }
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        controlObservation = nil
        observePlayer()
    }

    /// A move to another network: old addresses may be refused. Nothing is thrown away unless it really is;
    /// only the song already buffered for next is checked now.
    func networkChanged() {
        Task { [weak self] in
            NetPace.shared.networkMoved()
            let network = await StreamResolver.shared.networkMoved()
            if let entry = self?.standby, !entry.url.isFileURL,
               await StreamResolver.shared.invalidateStandby(entry.playID, url: entry.url, network: network) {
                if let self, self.standby?.url == entry.url { self.cancelStitch(); self.standby = nil }
            }
            guard let self, self.isPlaying, self.started, !self.resolving else { return }
            self.prepareNext(keepingPlan: true)
        }
    }

    /// A refused media address: the resolver remembers the client, and a next song prepared with one of its
    /// addresses is dropped.
    private func noteRefused(_ id: String, client: String?) async {
        guard dependencies == nil, await StreamResolver.shared.mediaRefused(id, client: client) else { return }
        if let entry = standby, !entry.url.isFileURL,
           await StreamResolver.shared.refuses(entry.url, id: entry.playID), standby?.url == entry.url {
            cancelStitch()
            standby = nil
        }
    }

    private func cancelPreparation() {
        prepareTask?.cancel()
        prepareTask = nil
        preparingID = nil
    }

    /// «Завантажувати наперед» was changed: what the old choice had started is dropped.
    func loadAheadChanged() {
        AheadCache.shared.cancel()
        clearPreloading()
        if !PhonePolicy.canResolveAhead { Task { await HeadCache.shared.clear() } }
        if isPlaying, started { prepareNext() }
    }

    func clearPreloading() {
        cancelStitch()
        cancelPreparation()
        dropEarly()
        standby = nil
    }

    /// Asks ahead of time whether an album clip has an audio pair; then its audio, or the clip itself, is prepared.
    private func learnAudioVersion(_ track: Track, delay: Double, queued: Bool) {
        guard dependencies == nil, PhonePolicy.canResolveAhead, !externalRoute, track.needsAudioVersion,
              let id = track.videoId, AudioVersions.shared.known(id) == nil else { return }
        preparingID = id
        prepareTask = Task(priority: .utility) { [weak self] in
            guard await AudioVersions.shared.id(for: track) != nil, !Task.isCancelled, let self,
                  self.preparingID == id, self.isPlaying == queued else { return }
            self.preparingID = nil
            self.schedulePreparation(track, delay: delay, queued: queued)
        }
    }

    /// The queue's next song is held ready on a hot phone too; a mere suggestion is not.
    private static func mayHold(_ queued: Bool) -> Bool { queued ? PhonePolicy.canHoldNext : PhonePolicy.canBufferAhead }

    private func schedulePreparation(_ track: Track, delay: Double, queued: Bool) {
        // A clip row with a known pair is prepared like any song, from the pair's address. It used to be left out, so an
        // album listed as clips went silent at every end whose next song was not saved (diagnostics 1418).
        guard PhonePolicy.canResolveAhead, let id = track.videoId, !externalRoute,
              let playID = AudioVersions.shared.prepared(track) else {
            clearPreloading()
            learnAudioVersion(track, delay: delay, queued: queued)
            return
        }
        if standby?.id == id { return }
        clearPreloading()
        preparingID = id
        prepareTask = Task(priority: .utility) { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(delay * 1e9)) } catch { return }
            guard !Task.isCancelled, let self, self.isPlaying == queued, !self.resolving, !self.externalRoute else { return }
            if let file = OfflineAudio.file(playID) {
                // A saved song is buffered from the file: no network, and the crossfade can use it.
                guard Self.mayHold(queued) else { return }
                self.buffer(id, playID: playID, url: file, duration: LengthBook.shared.trusted(playID)?.seconds)
                return
            }
            guard await StreamResolver.shared.preparationAllowed() else {
                self.step("standby.skip", "clients")
                return
            }
            let resolved: StreamResolver.Resolved
            do { resolved = try await StreamResolver.shared.stream(for: playID, lane: queued ? .next : .ahead) }
            catch {
                // Find the other version while the current song still plays.
                if (error as? StreamResolver.Failure)?.needsLogin == true, !Task.isCancelled, queued {
                    await self.substituteNext(id: playID)
                } else if !Task.isCancelled {
                    self.step("standby.skip", "\(StreamResolver.kind(of: error))")
                }
                return
            }
            guard !Task.isCancelled, PhonePolicy.canResolveAhead, !self.externalRoute,
                  self.isPlaying == queued, !self.resolving, Self.mayHold(queued) else { return }
            LengthBook.shared.note(playID, resolved.duration, .stated) // length-ok: YouTube states it
            // Until the chosen moment only the head is kept, so that a skipped song costs tens of kilobytes. With the
            // instant start off a skip would wait for the whole song, so only «Економно» still waits.
            if queued, Self.instantOn || LoadAhead.now == .economy {
                if Self.instantOn { await HeadCache.shared.prefetch(playID, source: resolved) }
                while true {
                    // Skipped to it (or past it): this preparation has no next song any more.
                    guard !Task.isCancelled, self.isPlaying, self.followingID == id else { return }
                    if LoadAhead.now.nextIsDue(position: self.position, length: self.tailEnd ?? self.duration,
                                               mix: MixSettings.active) { break }
                    do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { return }
                }
                guard !self.externalRoute, !self.resolving, Self.mayHold(queued) else { return }
            }
            self.buffer(id, playID: playID, url: resolved.url, duration: LengthBook.shared.trusted(playID)?.seconds)
        }
    }

    /// The next song in the queue needs a sign-in: swap in its other version before its turn comes.
    /// `id`: the audio that was refused, which for a clip row is its pair's.
    private func substituteNext(id: String) async {
        let position = index + 1
        await AlternativeFinder.shared.noteRestricted(id)
        guard queue.indices.contains(position), AudioVersions.shared.prepared(queue[position]) == id else { return }
        let row = queue[position]
        guard let found = await AlternativeFinder.shared.find(row, excluding: [id]),
              queue.indices.contains(position), position == index + 1, queue[position] == row else { return }
        queue[position] = found.track
        saveState()
        preparingID = nil
        schedulePreparation(found.track, delay: 0, queued: true)
    }

    /// The song the queue plays after this one.
    private var followingID: String? {
        if repeatMode == .one { return current?.videoId }
        return (index + 1 < queue.count ? queue[index + 1] : (wraps ? queue.first : nil))?.videoId
    }

    private func buffer(_ id: String, playID: String, url: URL, duration: Double?) {
        // While a prefix plays, the second player (and the equalizer's waiting tap) belong to the join.
        if onPrefix { return }
        let item = makeItem(url)
        item.preferredForwardBufferDuration = 30
        let silent = Self.makePlayer(dependencies?.makePlayer)
        silent.isMuted = true
        silent.allowsExternalPlayback = false
        standby = Standby(id: id, playID: playID, url: url, duration: duration, player: silent)
        step("standby.buffer")
        if integrated { Equalizer.shared.prepare(item, song: id) }
        // Both statuses must be ready before preroll. A stale callback must never
        // target an already promoted player or a newer queue entry.
        standbyItemObservation = item.observe(\.status, options: [.initial, .new]) { [weak self, weak silent] _, _ in
            Task { @MainActor in self?.checkStandby(silent) }
        }
        standbyPlayerObservation = silent.observe(\.status, options: [.initial, .new]) { [weak self, weak silent] _, _ in
            Task { @MainActor in self?.checkStandby(silent) }
        }
        // No end is put on the waiting item (R1): if it comes in sounding, an end set now could not be moved later
        // without writing into a playing item, and a stated length shorter than the sound would cut the song.
        // Such a song ends by `setEnd`'s boundary; one that comes in silent gets its end written as before.
        silent.replaceCurrentItem(with: item)
    }

    private func checkStandby(_ candidate: AVPlayer?) {
        guard let candidate, candidate === standby?.player, standbyItemObservation != nil,
              let item = candidate.currentItem else { return }
        guard fastStart, !externalRoute, candidate.status != .failed, item.status != .failed else {
            clearPreloading()
            return
        }
        if candidate.status == .readyToPlay && item.status == .readyToPlay {
            standbyItemObservation = nil
            standbyPlayerObservation = nil
            step("standby.ready")
            // Before the preroll: changed at the start itself, it costs the sound that is already prepared.
            candidate.allowsExternalPlayback = true
            candidate.automaticallyWaitsToMinimizeStalling = false
            candidate.preroll(atRate: 1) { [weak self, weak candidate] ready in
                Task { @MainActor in
                    // A refused or cancelled preroll (the standby was replaced) plans nothing: the ordinary end goes on.
                    guard let self else { return }
                    let same = candidate != nil && candidate === self.standby?.player
                    guard Self.stitchAfterPreroll(ready: ready, same: same), let candidate else {
                        self.step("stitch.skip", "preroll")
                        return
                    }
                    self.primedStandby = candidate
                    self.planStitch()
                }
            }
        }
    }

    /// A head from the cache says nothing about the link, so it is checked only against a speed that was measured
    /// (none right after a network change: it starts as before). A fetched head is always checked.
    nonisolated static func instantNeedsGate(cached: Bool, measured: Double?, mayStart: Bool) -> Bool {
        (!cached || measured != nil) && !mayStart
    }

    nonisolated static func stitchAfterPreroll(ready: Bool, same: Bool) -> Bool { ready && same }

    /// Albums (and songs the fade does not fit) join with no gap: the buffered next song is started on the host
    /// clock exactly where this one ends.
    private func planStitch() {
        guard !onPrefix, isPlaying, started, !resolving, transitionPoint == nil, !awaitingBuffer, !stitching,
              pendingSeek == nil,
              let item = player.currentItem, let current, index + 1 < queue.count else {
            if onPrefix { step("stitch.skip", "prefix") } else if pendingSeek != nil { step("stitch.skip", "seek") }
            return
        }
        let next = queue[index + 1]
        let length = joinLength
        let sameAlbum = albumJoin(current, next)
        if sameAlbum {
            prepareAlbumEntry(next)
            if transitionPoint != nil { return }
        }
        guard let nextID = next.videoId, let standby, standby.id == nextID,
              standby.player.currentItem?.status == .readyToPlay, standby.player.status == .readyToPlay else {
            noteJoin(current, next, path: "plain", ready: false, left: length - position)
            step("stitch.skip", "standby")
            return
        }
        if MixSettings.active, !sleepAfterSong,
           MixSettings.eligible(sameAlbum: sameAlbum, externalRoute: externalRoute, repeatOne: repeatMode == .one,
                                canMix: PhonePolicy.canMix, length: length, position: position) {
            noteJoin(current, next, path: "overlap", ready: true, left: length - position)
            // A stream's stated length may end a moment after its sound does.
            let mine = mixFile(current, asset: item.asset)
            let theirs = mixFile(next, asset: standby.player.currentItem?.asset)
            if mine == nil {
                noteWhy(.noFileA, tag: Diag.tag(nextID))
            } else if theirs == nil {
                let blocked = !PhoneResources.shared.unmetered && !MixSettings.nextOnMobile
                noteWhy(blocked ? .mobileBlocked : .noFileB, tag: Diag.tag(nextID))
            }
            // Where this file's sound was found to end, if its end has been read.
            let heard = mine.flatMap { $0.path == soundEnd?.path ? soundEnd?.found.quiet60 : nil }
            let lastSound = heard.map { min($0, length) } ?? (mine == nil ? length - 1 : length)
            scheduleMix(MixPlanner.fallback(lastSound: lastSound), item: item,
                        next: next, nextID: nextID)
            // With both songs on the phone their maps say where and how.
            if let mine, let theirs {
                listen(to: mine, and: theirs, item: item, next: next, nextID: nextID, lastSound: lastSound)
            } else if let theirs {
                mixTask?.cancel()
                mixPending = false
                mixTask = Task { [weak self] in
                    await self?.enterAtFirstSound(theirs, item: item, next: next, nextID: nextID,
                                                  lastSound: lastSound)
                }
            }
            return
        }
        if !MixSettings.active {
            noteWhy(.mixOff, tag: Diag.tag(nextID))
        } else {
            noteWhy(sameAlbum ? .albumNeighbours : .notEligible, tag: Diag.tag(nextID),
                       extra: ["canMix": PhonePolicy.canMix ? "1" : "0"])
        }
        // With the mixer on, a pair it does not take is still overlapped; only album neighbours are joined.
        if MixSettings.working, !externalRoute, repeatMode != .one, !sleepAfterSong,
           PlayerController.choice(albumJoin: sameAlbum, mixWorking: true, standbyReady: true, tap: false,
                                   fadeSlider: 0) == .fallbackOverlap {
            noteJoin(current, next, path: "overlap", ready: true, left: length - position)
            fallbackOverlap(item, next: next, nextID: nextID)
            return
        }
        guard position < length - TransitionPlan.lead - 0.2,
              TransitionPlan.kind(sameAlbum: sameAlbum,
                                  // With the mixer on, whatever it does not overlap is joined without a gap. So is
                                  // everything on a hot phone, where the slider's crossfade does not run.
                                  fadeSeconds: MixSettings.working || !PhonePolicy.canBufferAhead ? 0 : UserDefaults.standard.double(forKey: "phone.transition"),
                                  length: length, nextReady: true, externalRoute: externalRoute,
                                  repeatOne: repeatMode == .one, gapless: TransitionPlan.gapless) == .stitch else {
            noteJoin(current, next, path: MixSettings.working ? "plain" : "crossfade", ready: true,
                     left: length - position)
            step("stitch.skip", String(format: "kind,len=%.2f,pos=%.2f", length, position))
            return
        }
        // prepareNext() plans too, before the preroll answers: the plain stitch waits for its success.
        guard primedStandby === standby.player else {
            step("stitch.skip", "preroll")
            return
        }
        noteJoin(current, next, path: "stitch", ready: true, left: length - position)
        scheduleStitch(item, next: next, nextID: nextID, length: length)
    }

    private func scheduleStitch(_ item: AVPlayerItem, next: Track, nextID: String, length: Double) {
        step("stitch.planned", String(format: "len=%.2f,pos=%.2f", length, position))
        let point = NSValue(time: CMTime(seconds: length - TransitionPlan.lead, preferredTimescale: 600))
        transitionPoint = player.addBoundaryTimeObserver(forTimes: [point], queue: .main) { [weak self] in
            Task { @MainActor in
                self?.step("stitch.point")
                self?.stitch(item, next: next, nextID: nextID, length: length)
            }
        }
    }

    private func stitch(_ item: AVPlayerItem, next: Track, nextID: String, length: Double) {
        guard isPlaying, !externalRoute, player.currentItem === item, pendingSeek == nil, repeatMode != .one,
              index + 1 < queue.count, queue[index + 1] == next, !sleepAfterSong, !stitching else {
            step("stitch.skip", "fire")
            return
        }
        let album = current.map { albumJoin($0, next) } ?? false
        if album, enterAlbumAtSeam(item, next: next, length: length) { return }
        if album {
            let why = !TransitionPlan.albumQueue() ? "disabled" : AlbumMode.off() ? "failures" :
                !albumRouteOK ? "route" : albumFile(next) == nil ? "noFile" : "readerUnavailable"
            Diag.log("joint", ["by": "album", "path": "fallback", "why": why, "tag": Diag.tag(nextID),
                               "silentMs": "unknown", "extraMs": "unknown"])
        }
        guard let standby, standby.id == nextID, primedStandby === standby.player,
              standby.player.currentItem?.status == .readyToPlay else { return }
        cancelTransition()
        let waiting = standby.player
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        let fired = item.currentTime().seconds
        let host = TransitionPlan.stitchHostTime(nowHost: now, position: fired, length: length)
        // How late the main thread ran the boundary, and how far past the end it already was.
        Diag.log("transition", ["tag": Diag.tag(nextID), "kind": "stitch",
                                "lateMs": "\(Int(((fired - (length - TransitionPlan.lead)) * 1000).rounded()))",
                                "pastMs": "\(max(0, Int(((fired - length) * 1000).rounded())))"])
        Diag.log("joint", ["tag": Diag.tag(nextID), "shownS": String(format: "%.3f", duration),
                           "realS": String(format: "%.3f", length),
                           "diffMs": "\(Int(((duration - length) * 1000).rounded()))"])
        step("stitch.fire", String(format: "pos=%.2f,len=%.2f", item.currentTime().seconds, length))
        waiting.automaticallyWaitsToMinimizeStalling = false
        waiting.isMuted = false
        waiting.allowsExternalPlayback = true
        applyVolume(waiting, 1, track: next)
        assert(waiting.allowsExternalPlayback && !waiting.isMuted)
        waiting.setRate(1, time: .invalid, atHostTime: host)
        stitching = true
        joint = (waiting, host)
        let generation = loadGeneration
        let wait = max(0, CMTimeGetSeconds(CMTimeSubtract(host, now))) + 0.02
        stitchTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(wait * 1e9)) } catch { return }
            guard let self, self.stitching else { return }
            guard self.loadGeneration == generation, self.index + 1 < self.queue.count,
                  self.queue[self.index + 1] == next else {
                // The queue changed in the last moment: stop the waiting song and let the ordinary end move on
                // (the old song's end was ignored while the stitch was pending).
                self.cancelStitch()
                if self.loadGeneration == generation { self.finishedCurrent() }
                return
            }
            self.stitching = false
            self.stitchTask = nil
            self.measureJoint(self.standby?.player, by: album ? "album" : "gapless")
            self.index += 1
            self.loadCurrent(autoplay: true, by: "gapless")
        }
    }

    private func scheduleMix(_ plan: MixPlan2, item: AVPlayerItem, next: Track, nextID: String) {
        step("mix.planned", String(format: "at=%.2f", plan.aStart))
        if let transitionPoint { player.removeTimeObserver(transitionPoint) }
        let begin = max(0, plan.aStart - MixSettings.lead)
        // A boundary already behind never fires (a long silent end, then a seek into it): overlap plainly now.
        if begin <= preciseTime + 0.1 {
            transitionPoint = nil
            fallbackOverlap(item, next: next, nextID: nextID)
            return
        }
        // A changed tempo keeps the pitch. Set now, long before the overlap, so that nothing switches at its start.
        if plan.aRate != 1, item.audioTimePitchAlgorithm != .spectral {
            touchSounding("pitch") { item.audioTimePitchAlgorithm = .spectral }
        }
        if plan.bRate != 1, standby?.id == nextID { standby?.player.currentItem?.audioTimePitchAlgorithm = .spectral }
        // No tap is put on a song already playing for this: that holds the sound for a moment. A song without one
        // is joined without the overlap.
        let point = NSValue(time: CMTime(seconds: begin, preferredTimescale: 600))
        transitionPoint = player.addBoundaryTimeObserver(forTimes: [point], queue: .main) { [weak self] in
            Task { @MainActor in self?.startMix(item, next: next, nextID: nextID, plan: plan) }
        }
    }

    /// The saved audio of a song, when the phone has all of it.
    private func mixFile(_ track: Track, asset: AVAsset?) -> URL? {
        if let url = (asset as? AVURLAsset)?.url, url.isFileURL { return url }
        return AudioVersions.shared.prepared(track).flatMap { OfflineAudio.file($0) } ?? track.fileURL
    }

    /// The plain overlap, planned again so that the coming song starts where its sound does.
    private func enterAtFirstSound(_ theirs: URL, item: AVPlayerItem, next: Track, nextID: String,
                                   lastSound: Double) async {
        let read = Task.detached(priority: .userInitiated) { QuietTail.firstSound(theirs) }
        guard let entry = await read.value, entry >= 0.05, !Task.isCancelled, player.currentItem === item,
              transitionPoint != nil, !stitching else { return }
        let plan = MixPlanner.fallback(lastSound: lastSound, bEntry: entry)
        // A start already passed would overlap a second time.
        guard plan.aStart - MixSettings.lead > preciseTime + 0.1 else { return }
        scheduleMix(plan, item: item, next: next, nextID: nextID)
    }

    private func listen(to mine: URL, and theirs: URL, item: AVPlayerItem, next: Track, nextID: String,
                        lastSound: Double? = nil) {
        guard MixPreparationBudget(.now).canAnalyse else { return }
        step("mix.listen")
        listenedPair = nextID
        mixTask?.cancel()
        mixPending = false
        guard let current else { return }
        let key = current.videoId ?? mine.path
        // A map belongs to the audio that sounds: a clip row's pair has its own, not one made of the clip.
        let mineMap = AudioVersions.shared.prepared(current) ?? key
        let theirMap = AudioVersions.shared.prepared(next) ?? nextID
        let recent = recentMixes
        let playlist = source(of: current, next)
        // With the new mixer in the app the old one only ever overlaps plainly: its styles were turned down (24.12).
        let forced: MixStyle? = MixSettings.styles && !MixSettings.engine4 ? nil : .soft
        // The spinner stands only while the songs are read, not through the wait for the thirtieth second.
        mixPending = mixWatchers > 0
        mixTask = Task(priority: .utility) { [weak self] in
            // A cancelled task leaves the flag to whoever cancelled it.
            defer { if !Task.isCancelled { self?.mixPending = false } }
            if let lastSound {
                await self?.enterAtFirstSound(theirs, item: item, next: next, nextID: nextID, lastSound: lastSound)
            }
            // A song skipped early is never read: the analysis waits for the thirtieth second. Maps already saved
            // cost nothing and are used at once.
            var saved = await MixAnalysisQueue.shared.knows(theirMap)
            if saved { saved = await MixAnalysisQueue.shared.knows(mineMap) }
            while !saved {
                guard !Task.isCancelled, let self, self.player.currentItem === item else { return }
                if self.mixWatchers > 0 || self.position >= 30 { break }
                do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
            }
            guard !Task.isCancelled else { return }
            self?.mixPending = true
            let began = Date(), heard = self?.position ?? 0
            // The coming song first: its entry is needed whatever the leaving one turns out to be.
            let tag = Diag.tag(nextID)
            guard let b = await MixAnalysisQueue.shared.map(for: theirMap, file: theirs, urgent: true),
                  !Task.isCancelled,
                  let a = await MixAnalysisQueue.shared.map(for: mineMap, file: mine, urgent: true) else {
                if !Task.isCancelled {
                    self?.noteWhy(PhonePolicy.analysisNextAllowed(.now) ? .analysisFailed : .hot, tag: tag)
                }
                return
            }
            guard let automatic = MixPlanner.plan(a: a, b: b, style: forced, recent: recent) else {
                if !Task.isCancelled { self?.noteWhy(.noPlan, tag: tag) }
                return
            }
            // What the person changed about this pair in the editor.
            let pair = MixOverrides.pair(key, nextID)
            // A choice this pair cannot carry counts as none: it must not stand in the automatic mix's way.
            let own = MixOverrides.shared[pair, in: playlist]
            var change = MixEdit.effective(saved: own, preferred: MixSettings.preferred, a: a, b: b)
            let plan = MixEdit.apply(change, to: automatic, a: a, b: b)
            guard let self, !Task.isCancelled, !self.stitching, self.transitionPoint != nil,
                  self.player.currentItem === item, self.index + 1 < self.queue.count,
                  self.queue[self.index + 1] == next else { return }
            guard self.preciseTime < plan.aStart - MixSettings.lead - 0.2 else {
                self.noteWhy(.analysisLate, tag: tag,
                             extra: ["needMs": "\(Int(Date().timeIntervalSince(began) * 1000))",
                                     "hadMs": "\(Int(max(0, plan.aStart - MixSettings.lead - heard) * 1000))"])
                return
            }
            self.scheduleMix(plan, item: item, next: next, nextID: nextID)
            self.mixNext = MixSummary(plan: plan, from: a.bpm, to: b.bpm, next: next, automatic: automatic,
                                      a: a, b: b, aFile: mine, bFile: theirs, pair: pair,
                                      playlist: playlist)
            // Songs first read without the models are read again now, not for the next time: the plain overlap above
            // stands meanwhile.
            var first = a, second = b
            if MixSettings.engine4, MixSettings.styles, a.source != "model" || b.source != "model",
               await PlayerController.modelsHealthy() {
                self.mixPending = true
                if let better = await MixAnalysisQueue.shared.best(for: theirMap, file: theirs) { second = better }
                guard !Task.isCancelled else { return }
                if let better = await MixAnalysisQueue.shared.best(for: mineMap, file: mine) { first = better }
                guard !Task.isCancelled else { return }
                change = MixEdit.effective(saved: own, preferred: MixSettings.preferred, a: first, b: second)
            }
            // The learned mix takes the old one's place once it is rendered; until then, and whenever it cannot be
            // made, the old one stays planned. A pair changed in the editor is left as the person set it.
            // Models that answer wrongly on this phone leave the plain overlap too.
            // A voice chosen by hand in the editor is rendered the same way; if it cannot be, the old plan stays.
            if let voice = change.voice, MixSettings.engine4, MixSettings.styles,
               first.source == "model", second.source == "model",
               let learned = MixPlanner4.plan(a: first, b: second, voice: voice),
               self.position < learned.aStart - 1 - MixSettings.lead - 8,
               await PlayerController.modelsHealthy(),
               let bridge = await BridgeRenderer.render(plan: learned, a: first, b: second, aFile: mine, bFile: theirs),
               !Task.isCancelled, !self.stitching, self.transitionPoint != nil, self.player.currentItem === item,
               self.index + 1 < self.queue.count, self.queue[self.index + 1] == next,
               self.preciseTime < bridge.aFrom - MixSettings.lead - 0.2 {
                self.scheduleBridge(bridge, item: item, next: next, nextID: nextID)
                self.mixNext?.learned = learned.style
                self.mixNext?.aFrom = bridge.aFrom
                self.noteWhy(.mix4, tag: tag, extra: ["style": "\(learned.style)", "voice": voice.rawValue])
                return
            }
            guard !Task.isCancelled else { return }
            // A preferred voice that could not be made leaves the automatic mix, not the plain overlap.
            if own.isEmpty, change.voice != nil { change = MixOverride() }
            let choice = await PlayerController.learnedChoice(
                a: first, b: second, change: change, engine4: MixSettings.engine4,
                styles: MixSettings.styles, position: self.position,
                healthy: { await PlayerController.modelsHealthy() })
            let learned: MixPlan4
            switch choice {
            case .render(let plan4): learned = plan4
            case .old(let why, let extra):
                self.noteWhy(why, tag: tag, extra: extra)
                return
            }
            guard let bridge = await BridgeRenderer.render(plan: learned, a: first, b: second, aFile: mine,
                                                           bFile: theirs) else {
                if !Task.isCancelled { self.noteWhy(.bridgeFailed, tag: tag) }
                return
            }
            guard !Task.isCancelled, !self.stitching, self.transitionPoint != nil, self.player.currentItem === item,
                  self.index + 1 < self.queue.count, self.queue[self.index + 1] == next else {
                if !Task.isCancelled { self.step("bridge.skip", self.stitching ? "late" : "state") }
                return
            }
            guard self.preciseTime < bridge.aFrom - MixSettings.lead - 0.2 else {
                self.noteWhy(.tooLate, tag: tag)
                return
            }
            self.scheduleBridge(bridge, item: item, next: next, nextID: nextID)
            self.mixNext?.learned = learned.style
            self.mixNext?.aFrom = bridge.aFrom
            self.noteWhy(.mix4, tag: tag, extra: ["style": "\(learned.style)"])
        }
    }

    /// What the learned mix does with a pair: renders it, or why the old one stays.
    enum LearnedChoice: Equatable {
        case render(MixPlan4)
        case old(MixWhy, [String: String])
    }

    /// Everything asked between the old plan and the render, in one place, so that a test can walk all of it.
    /// A pair changed in the editor is left as the person set it (`change` is empty for every other pair).
    /// Models that answer wrongly on this phone leave the plain overlap too.
    static func learnedChoice(a: TrackMap, b: TrackMap, change: MixOverride, engine4: Bool, styles: Bool,
                              position: Double, healthy: () async -> Bool,
                              refusal: () -> MixWhy = { MixHealth.refusal }) async -> LearnedChoice {
        guard engine4, styles, change.isEmpty else { return .old(.oldMix, [:]) }
        // Asked first: while the models wait for their check, no map is a model's, and that is not the reason.
        guard await healthy() else { return .old(refusal(), [:]) }
        guard a.source == "model", b.source == "model" else {
            return .old(.mapDSP, ["a": a.source, "b": b.source])
        }
        guard let plan = MixPlanner4.plan(a: a, b: b) else { return .old(.noPlan4, [:]) }
        guard position < plan.aStart - 1 - MixSettings.lead - 8 else { return .old(.tooLate, [:]) }
        return .render(plan)
    }

    /// The phone's verdict on the models. Only reads: the check runs without music (`MixModels.prewarmIfIdle`).
    nonisolated static func modelsHealthy() async -> Bool {
        #if DEBUG
        if let debugModelsHealthy { return debugModelsHealthy }
        #endif
        // Not loaded once on this build yet: not now, during music.
        return MixModels.ready && MixHealth.healthy()
    }
    #if DEBUG
    /// A sound test's word for it: the models answer wrongly on the simulator.
    nonisolated(unsafe) static var debugModelsHealthy: Bool?
    #endif

    private func scheduleBridge(_ bridge: Bridge, item: AVPlayerItem, next: Track, nextID: String) {
        step("bridge.planned", String(format: "at=%.2f", bridge.aFrom))
        if let transitionPoint { player.removeTimeObserver(transitionPoint) }
        let point = NSValue(time: CMTime(seconds: max(0, bridge.aFrom - MixSettings.lead), preferredTimescale: 600))
        transitionPoint = player.addBoundaryTimeObserver(forTimes: [point], queue: .main) { [weak self] in
            Task { @MainActor in self?.startBridge(item, next: next, nextID: nextID, bridge: bridge) }
        }
    }

    /// PLAN-ios-mix4 step 11: the bridge starts on the host clock at A's `aFrom`, where its first samples are A's
    /// own, and A goes silent under it. B is started silent when the names change, placed so that it reaches `bTo`
    /// as the bridge ends; there it is heard and the bridge stops. Anything missing: the ordinary transition.
    /// Album metadata may have arrived since a mix was planned.
    private func replanAlbum(_ next: Track) -> Bool {
        guard let current, albumJoin(current, next), !stitching, !onPrefix else { return false }
        cancelTransition()
        planStitch()
        return true
    }

    private func startBridge(_ item: AVPlayerItem, next: Track, nextID: String, bridge: Bridge) {
        guard isPlaying, !externalRoute, !sleepAfterSong, player.currentItem === item, pendingSeek == nil,
              repeatMode != .one, index + 1 < queue.count, queue[index + 1] == next else { return }
        if replanAlbum(next) { return }
        guard fastStart, let standby, standby.id == nextID, let coming = standby.player.currentItem,
              coming.status == .readyToPlay, standby.player.status == .readyToPlay,
              let comingStart = BridgeTiming.comingStart(bTo: bridge.bTo, length: bridge.seconds,
                                                         handOver: bridge.handOver) else {
            cancelTransition()
            if current?.isRemote == true { planStreamTransition(item) } else { planTransition(item) }
            return
        }
        cancelTransition()
        cancelBridge()
        stitching = true
        joint = nil
        markMixing(for: MixSettings.lead + bridge.seconds, into: next.displayTitle)
        let generation = loadGeneration
        let waiting = standby.player
        waiting.automaticallyWaitsToMinimizeStalling = false
        let heard = Self.makePlayer()
        heard.replaceCurrentItem(with: AVPlayerItem(url: bridge.file))
        heard.automaticallyWaitsToMinimizeStalling = false
        heard.allowsExternalPlayback = false
        // Set before B sounds: it takes over the queue while playing, and nothing about it should change then.
        waiting.allowsExternalPlayback = true
        bridgePlayer = heard
        bridgeFile = bridge.file
        BridgeRenderer.taken(bridge.file)
        // Both joints in the samples themselves where both songs have a tap that is passing sound: the main
        // thread's timing is then not heard. The curves are armed before anything of B is prepared.
        if let a = Equalizer.shared.tap(for: item), let b = Equalizer.shared.tap(for: coming),
           item.audioMix != nil, coming.audioMix != nil, a.mix.lastRenderedTime >= 0,
           abs(a.mix.lastRenderedTime - item.currentTime().seconds) < 5 {
            a.mix.arm(BridgeTiming.leaving(aFrom: bridge.aFrom))
            b.mix.arm(BridgeTiming.coming(bTo: bridge.bTo))
            bridgeTaps = (a, b)
        }
        watchBridge(item, bridge: bridge, length: joinLength, generation: generation)
        bridgeTask = Task { [weak self] in
            for _ in 0..<30 where heard.status != .readyToPlay || heard.currentItem?.status != .readyToPlay {
                do { try await Task.sleep(nanoseconds: 50_000_000) } catch { return }
            }
            // A preroll of a player that is not ready raises.
            guard heard.status == .readyToPlay, heard.currentItem?.status == .readyToPlay else {
                self?.cancelStitch()
                return
            }
            let primed = await heard.preroll(atRate: 1)
            _ = await waiting.seek(to: CMTime(seconds: comingStart, preferredTimescale: 48000),
                                   toleranceBefore: .zero, toleranceAfter: .zero)
            guard !Task.isCancelled else { return }
            // A preroll of a player that is no longer ready raises.
            guard waiting.status == .readyToPlay else { self?.cancelStitch(); return }
            let ready = await waiting.preroll(atRate: 1)
            guard !Task.isCancelled, let self, self.stitching, self.loadGeneration == generation else { return }
            let position = item.currentTime().seconds
            guard primed, ready, position < bridge.aFrom - 0.1 else { self.cancelStitch(); return }
            let now = CMClockGetTime(CMClockGetHostTimeClock())
            let host = TransitionPlan.stitchHostTime(nowHost: now, position: position, length: bridge.aFrom)
            heard.volume = self.sleepScale
            heard.setRate(1, time: .invalid, atHostTime: host)
            self.joint = (heard, host)
            waiting.isMuted = false
            waiting.volume = self.bridgeTaps == nil ? 0 : self.sleepScale
            assert(waiting.allowsExternalPlayback && !waiting.isMuted)
            waiting.setRate(1, time: .invalid, atHostTime: CMTimeAdd(host, CMTime(seconds: bridge.handOver,
                                                                                  preferredTimescale: 48000)))
            self.mixWatch?.cancel()
            self.mixWatch = nil
            let wait = max(0, CMTimeGetSeconds(CMTimeSubtract(host, now))) + 0.005
            do { try await Task.sleep(nanoseconds: UInt64(wait * 1e9)) } catch { return }
            guard self.stitching else { return }
            self.bridgeSounding = self.bridgeTaps == nil
            self.applyVolume(self.player, 1, track: self.current)
            let plan = bridge.plan
            Diag.log("transition", ["tag": Diag.tag(nextID), "kind": "mix4-\(plan.style.rawValue)",
                                    "diff": String(format: "%.3f", plan.diff),
                                    "score": String(format: "%.2f", plan.score), "why": plan.reason])
            do { try await Task.sleep(nanoseconds: UInt64((bridge.handOver + 0.05) * 1e9)) } catch { return }
            guard self.stitching else { return }
            guard self.loadGeneration == generation, self.index + 1 < self.queue.count,
                  self.queue[self.index + 1] == next, self.repeatMode != .one else { self.cancelStitch(); return }
            // B against the clock it was started on, before the queue moves and at the joint: in «Діагностика».
            let taps = self.bridgeTaps == nil ? "0" : "1"
            func behind() -> String {
                let now = CMClockGetTime(CMClockGetHostTimeClock())
                let late = BridgeTiming.late(itemTime: waiting.currentTime().seconds, comingStart: comingStart,
                                             sinceStart: CMTimeGetSeconds(CMTimeSubtract(now, host)) - bridge.handOver)
                return String(format: "%.0f", late * 1000)
            }
            let before = behind()
            self.stitching = false
            self.measureJoint(waiting, by: "mix4")
            self.handingOver = true
            self.index += 1
            self.loadCurrent(autoplay: true, by: "mix4")
            self.handingOver = false
            // With the taps the file fades out by itself and is left to end; with volume B takes over inside it.
            let over = self.bridgeTaps == nil ? BridgeTiming.switchAt(length: bridge.seconds) : bridge.seconds + 0.2
            // Counted on the bridge's own clock: the time the queue took to move must not push the switch past it.
            let rest = CMTimeGetSeconds(CMTimeSubtract(host, CMClockGetTime(CMClockGetHostTimeClock()))) + over
            do { try await Task.sleep(nanoseconds: UInt64(max(0, rest) * 1e9)) } catch { return }
            Diag.log("joint", ["taps": taps, "lateBefore": before, "lateEnd": behind()])
            self.cancelBridge()
        }
    }

    /// A bridge or a coming song that never gets ready must not leave the queue standing at A's end.
    private func watchBridge(_ item: AVPlayerItem, bridge: Bridge, length: Double, generation: UUID) {
        mixWatch?.cancel()
        let due = max(0, bridge.aFrom - item.currentTime().seconds) + 2.5
        mixWatch = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(due * 1e9)) } catch { return }
            guard let self, self.stitching, self.loadGeneration == generation, self.player.currentItem === item,
                  self.isPlaying else { return }
            let ended = item.currentTime().seconds >= length - 0.5
            Diag.log("transition", ["tag": Diag.tag(self.current?.videoId), "kind": "stuckBridge"])
            self.cancelStitch()
            if ended { self.finishedCurrent() }
        }
    }

    /// The bridge is over, or has to stop: the queue's player is heard again.
    private func cancelBridge() {
        guard bridgePlayer != nil || bridgeSounding else { return }
        bridgeTask?.cancel()
        bridgeTask = nil
        bridgePlayer?.pause()
        bridgePlayer = nil
        if let bridgeFile { try? FileManager.default.removeItem(at: bridgeFile) }
        bridgeFile = nil
        bridgeSounding = false
        bridgeTaps?.leaving.mix.arm(nil)
        bridgeTaps?.coming.mix.arm(nil)
        bridgeTaps = nil
        endMixing()
        applyVolume(player, 1, track: current)
    }

    enum TransitionChoice { case mix, fallbackOverlap, stitch, plainEnd }

    /// How a pair's end is joined. Only album neighbours are stitched while the mixer works; every other pair with
    /// the coming song buffered gets sound over sound. Without the mixer the slider decides, as before.
    nonisolated static func choice(albumJoin: Bool, mixWorking: Bool, standbyReady: Bool, tap: Bool,
                                   fadeSlider: Double) -> TransitionChoice {
        if albumJoin { return .stitch }
        if !standbyReady { return .plainEnd }
        if mixWorking { return tap ? .mix : .fallbackOverlap }
        return fadeSlider < 0.5 ? .stitch : .fallbackOverlap
    }

    /// The mixer's last resort with B buffered: the plain equal-power overlap by volume (no taps needed), ending
    /// where A's sound ends. Never a stitch, never the ordinary end.
    private func fallbackOverlap(_ item: AVPlayerItem, next: Track, nextID: String) {
        step("overlap.fallback")
        let length = joinLength
        // Not `position`: after a busy main thread that is old, and a boundary set just ahead of it is already behind
        // the sound and never fires.
        let position = preciseTime
        let seconds = min(MixSettings.fallbackSeconds, max(1.5, length - position - 0.3))
        guard length.isFinite, length - position >= seconds, transitionPoint == nil, let standby, standby.id == nextID,
              standby.player.currentItem?.status == .readyToPlay else {
            step("overlap.skip", transitionPoint != nil ? "planned" : length - position >= seconds ? "standby" : "short")
            return
        }
        let point = NSValue(time: CMTime(seconds: max(position + 0.05, length - seconds), preferredTimescale: 600))
        transitionPoint = player.addBoundaryTimeObserver(forTimes: [point], queue: .main) { [weak self] in
            Task { @MainActor in
                guard let self, self.isPlaying, !self.externalRoute, self.repeatMode != .one, !self.sleepAfterSong,
                      self.player.currentItem === item, self.pendingSeek == nil, self.index + 1 < self.queue.count,
                      self.queue[self.index + 1] == next, self.standby?.id == nextID else { return }
                if self.replanAlbum(next) { return }
                self.cancelTransition()
                Diag.log("transition", ["tag": Diag.tag(nextID), "kind": "fallback", "seconds": "\(seconds)"])
                let (old, leaving) = self.promote(by: "crossfade")
                // Whether A still sings here is not known: its first half is kept whole.
                self.overlap(from: old, leaving: leaving, seconds: seconds, hold: 0.5)
            }
        }
    }

    /// The coming song is not here yet: looked for twice a second while there is still room to overlap it. If it
    /// never arrives the song ends as usual.
    private func awaitBuffer(_ item: AVPlayerItem, next: Track, nextID: String) {
        awaitingBuffer = true
        mixTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.player.currentItem === item, self.index + 1 < self.queue.count,
                      self.queue[self.index + 1] == next else { return }
                guard self.position < (self.tailEnd ?? self.duration) - 1.6 else {
                    self.step("mix.skip", "neverArrived")
                    return
                }
                if let standby = self.standby, standby.id == nextID,
                   standby.player.currentItem?.status == .readyToPlay {
                    self.awaitingBuffer = false
                    self.fallbackOverlap(item, next: next, nextID: nextID)
                    return
                }
                do { try await Task.sleep(nanoseconds: 500_000_000) } catch { return }
            }
        }
    }

    /// The song still plays from its first part, which reaches the end: the buffered next one may overlap it.
    private func overlapOffPrefix() {
        let length = joinLength
        guard MixSettings.working, isPlaying, !externalRoute, repeatMode != .one, !sleepAfterSong,
              index + 1 < queue.count, let item = player.currentItem, let current,
              let nextID = queue[index + 1].videoId, !albumJoin(current, queue[index + 1]),
              length - position <= 20, let playable = instant?.playable, playable >= length - 0.3 else { return }
        fallbackOverlap(item, next: queue[index + 1], nextID: nextID)
    }

    /// Both songs get their curves in the samples themselves; the coming one starts on the host clock at the
    /// moment the leaving one begins to fade. Anything missing: the songs are joined as without the mixer.
    private func startMix(_ item: AVPlayerItem, next: Track, nextID: String, plan: MixPlan2) {
        guard isPlaying, !externalRoute, !sleepAfterSong, player.currentItem === item, pendingSeek == nil,
              repeatMode != .one, index + 1 < queue.count, queue[index + 1] == next else {
            step("mix.skip", "state")
            return
        }
        if replanAlbum(next) { return }
        guard let standby, standby.id == nextID, let coming = standby.player.currentItem,
              coming.status == .readyToPlay, standby.player.status == .readyToPlay else {
            // Not buffered in time: the pair is overlapped as soon as the song arrives.
            cancelTransition()
            // After the cancel, which forgets the pair's answer.
            noteWhy(.notBuffered, tag: Diag.tag(nextID))
            if MixSettings.working {
                awaitBuffer(item, next: next, nextID: nextID)
            } else if current?.isRemote == true {
                planStreamTransition(item)
            } else {
                planTransition(item)
            }
            return
        }
        cancelTransition()
        // A tap that has not passed any sound lately would not fade the song: then there is no overlap at all.
        var tapsOff = false
        #if DEBUG
        tapsOff = UserDefaults.standard.bool(forKey: "phone.debug.noTap")
        #endif
        guard !tapsOff, let a = Equalizer.shared.tap(for: item), let b = Equalizer.shared.tap(for: coming),
              a.mix.lastRenderedTime >= 0, abs(a.mix.lastRenderedTime - item.currentTime().seconds) < 5 else {
            Diag.log("transition", ["tag": Diag.tag(nextID), "kind": "noTap"])
            noteWhy(.noTap, tag: Diag.tag(nextID))
            fallbackOverlap(item, next: next, nextID: nextID)
            return
        }
        a.mix.arm(plan.a)
        b.mix.arm(plan.b)
        armedMix = (a, b)
        stitching = true
        joint = nil
        markMixing(for: MixSettings.lead + MixEdit.span(plan) / plan.aRate, into: next.displayTitle)
        let generation = loadGeneration
        let waiting = standby.player
        waiting.automaticallyWaitsToMinimizeStalling = false
        // A changed tempo keeps the pitch.
        if plan.bRate != 1 { coming.audioTimePitchAlgorithm = .spectral }
        if plan.aRate != 1, item.audioTimePitchAlgorithm != .spectral {
            touchSounding("pitch") { item.audioTimePitchAlgorithm = .spectral }
        }
        armedRate = plan.aRate
        watchMix(item, plan: plan, length: joinLength, generation: generation)
        stitchTask = Task { [weak self] in
            // Rewound and prerolled again, so that no sound prepared before the curve was armed is heard.
            _ = await waiting.seek(to: CMTime(seconds: plan.bEntry, preferredTimescale: 48000),
                                   toleranceBefore: .zero, toleranceAfter: .zero)
            guard !Task.isCancelled else { return }
            // A preroll of a player that is no longer ready raises.
            guard waiting.status == .readyToPlay else { self?.cancelStitch(); return }
            let ready = await waiting.preroll(atRate: Float(plan.bRate))
            guard !Task.isCancelled, let self, self.stitching, self.loadGeneration == generation else { return }
            guard ready else { self.cancelStitch(); return }
            let now = CMClockGetTime(CMClockGetHostTimeClock())
            let host = TransitionPlan.stitchHostTime(nowHost: now, position: item.currentTime().seconds,
                                                     length: plan.bStart)
            waiting.isMuted = false
            waiting.allowsExternalPlayback = true
            self.applyVolume(waiting, 1, track: next)
            assert(waiting.allowsExternalPlayback && !waiting.isMuted)
            waiting.setRate(Float(plan.bRate), time: .invalid, atHostTime: host)
            self.joint = (waiting, host)
            let wait = max(0, CMTimeGetSeconds(CMTimeSubtract(host, now))) + 0.02
            do { try await Task.sleep(nanoseconds: UInt64(wait * 1e9)) } catch { return }
            guard self.stitching else { return }
            guard self.loadGeneration == generation, self.index + 1 < self.queue.count,
                  self.queue[self.index + 1] == next, self.repeatMode != .one else { self.dropIncoming(); return }
            if plan.aRate != 1 { self.player.rate = Float(plan.aRate) }
            let fields = ["tag": Diag.tag(nextID), "kind": plan.style.rawValue, "bars": "\(plan.bars)",
                          "conf": "\(plan.confidence)", "rateB": "\(plan.bRate)",
                          "gain": "\(plan.bGainDb)", "why": plan.reason,
                          "bEntry": String(format: "%.2f", plan.bEntry)]
            Diag.log("transition", fields.merging(plan.parts) { first, _ in first })
            self.recentMixes = Array((self.recentMixes + [plan.style]).suffix(2))
            // The title and cover change one bar before A is gone, "on one" of the new song.
            let change = max(plan.bStart, plan.aEnd - 4 * plan.beat)
            do { try await Task.sleep(nanoseconds: UInt64((change - plan.bStart) / plan.aRate * 1e9)) } catch { return }
            guard self.stitching else { return }
            guard self.loadGeneration == generation, self.index + 1 < self.queue.count,
                  self.queue[self.index + 1] == next, self.repeatMode != .one else { self.dropIncoming(); return }
            // What is left of A, and the two bars an echo rings for.
            let tail = (plan.aEnd - change) / plan.aRate + (plan.style == .echo ? 8 * plan.beat : 0)
            self.handOver(tail: tail, rate: plan.bRate, beat: plan.beat, coming: b)
        }
    }

    /// The old song's end is ignored while the next one is being started; if that start hangs (seek or preroll
    /// that never answers), the mix is dropped and the queue goes on the ordinary way.
    private func watchMix(_ item: AVPlayerItem, plan: MixPlan2, length: Double, generation: UUID) {
        mixWatch?.cancel()
        let due = max(0, max(plan.bStart, plan.aEnd - 4 * plan.beat) - item.currentTime().seconds) + 2.5
        mixWatch = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(due * 1e9)) } catch { return }
            guard let self, self.stitching, self.loadGeneration == generation, self.player.currentItem === item,
                  self.isPlaying else { return }
            let ended = item.currentTime().seconds >= length - 0.5
            Diag.log("transition", ["tag": Diag.tag(self.current?.videoId), "kind": "stuckMix"])
            self.cancelStitch()
            if ended { self.finishedCurrent() }
        }
    }

    /// The queue moves to the song that has started; the old one plays out its fade beside it.
    private func handOver(tail: Double, rate: Double, beat: Double, coming: EqualizerAudioTap) {
        stitching = false
        stitchTask = nil
        mixWatch?.cancel()
        mixWatch = nil
        armedMix = nil
        armedRate = 1
        measureJoint(standby?.player, by: "mix")
        let (old, leaving) = promote(by: "mix")
        // The start of the promoted song must not put it back to its own tempo in one step.
        startRate = Float(rate)
        applyVolume(old, 1, track: leaving)
        mixedIn = coming
        fade = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64((tail + 0.3) * 1e9)) } catch { return }
            guard let self, self.outgoing === old else { return }
            old.pause()
            self.outgoing = nil
            // B's curve stays armed: it brings the loudness back over eight bars and ends untouched.
            self.mixedIn = nil
            self.fade = nil
            self.applyVolume(self.player, 1, track: self.current)
        }
        if rate != 1 { easeTempo(beat: beat) }
    }

    /// The queue moves to the next song; the old player stays beside it as `outgoing` until its fade releases it.
    private func promote(by: String) -> (old: AVPlayer, leaving: Track?) {
        let old = player
        let leaving = current
        if let timeObserver { old.removeTimeObserver(timeObserver); self.timeObserver = nil }
        controlObservation = nil
        player = Self.makePlayer()
        observePlayer()
        index += 1
        loadCurrent(autoplay: true, by: by)
        // After loadCurrent: it stops any fade, and with it whatever is outgoing.
        outgoing = old
        return (old, leaving)
    }

    /// Back to the song's own tempo, a quarter of a percent a beat: too slowly to be heard.
    private func easeTempo(beat: Double) {
        rateTask?.cancel()
        let generation = loadGeneration
        rateTask = Task { [weak self] in
            while true {
                do { try await Task.sleep(nanoseconds: UInt64(max(0.2, beat) * 1e9)) } catch { return }
                guard let self, self.loadGeneration == generation, self.startRate != 1 else { return }
                let step: Float = 0.0025
                self.startRate = self.startRate > 1 ? max(1, self.startRate - step) : min(1, self.startRate + step)
                if self.player.rate > 0 { self.player.rate = self.startRate }
            }
        }
    }

    /// The mixer was switched in Settings.
    /// The preferred transition was changed: it is for transitions not begun yet. One being heard is left alone;
    /// the pair after it is planned afresh anyway.
    func mixPreferenceChanged() {
        guard !mixBusy else { return }
        // Only the plan is made again: the buffered next song stays, or a change near the end would lose it.
        if isPlaying, started { prepareNext() } else { renameMix() }
    }

    func mixChanged() {
        if !MixSettings.on {
            MixModels.unload()
            // A mix already armed or sounding stops too: `prepareNext` leaves one under way alone.
            cancelTransition()
        }
        stopFade()
        clearPreloading()
        if integrated { Equalizer.shared.refresh() }
        if isPlaying, started { prepareNext() } else { renameMix() }
    }

    /// A choice made while nothing plays: no planning runs now, yet the screens must already name the choice.
    private func renameMix() {
        guard var summary = mixNext else { return }
        let change = MixEdit.effective(saved: MixOverrides.shared[summary.pair, in: summary.playlist],
                                       preferred: MixSettings.preferred, a: summary.a, b: summary.b)
        summary.plan = MixEdit.apply(change, to: summary.automatic, a: summary.a, b: summary.b)
        summary.learned = change.voice.flatMap { MixPlanner4.plan(a: summary.a, b: summary.b, voice: $0)?.style }
        summary.aFrom = nil
        mixNext = summary
    }

    private var warmed = false
    /// After launch: ready the solver, and the address of the restored current song, before the first tap.
    func warmUp() {
        guard !warmed, dependencies == nil, UIDevice.current.userInterfaceIdiom == .phone else { return }
        warmed = true
        let id = isPlaying ? nil : current?.videoId
        Task(priority: .utility) {
            try? await Task.sleep(nanoseconds: 400_000_000)
            await StreamResolver.shared.warmUp()
            if let id, OfflineAudio.file(id) == nil,
               await StreamResolver.shared.preparationAllowed() {
                _ = try? await StreamResolver.shared.stream(for: id)
            }
        }
    }

    func preheat(_ songs: [Song]) {
        guard let song = songs.first(where: { !$0.isVideo }) else {
            if !isPlaying && !resolving { clearPreloading() }
            return
        }
        if isPlaying || resolving {
            // Music is on: keep the next song's buffer and only learn the visible songs' addresses and heads.
            learnAddresses(songs, heads: true)
            return
        }
        if !Self.instantOn {
            schedulePreparation(song.track, delay: 0.22, queued: false)
            // The person may tap another visible song than the first: know its address too.
            learnAddresses(songs, after: 0.8)
            return
        }
        // A silent player used to buffer the first visible song from the stream: AVPlayer read the whole file (~4 MB)
        // for it. Its head (~35 KB) is enough now.
        learnAddresses(songs, after: 0.3, heads: true)
    }

    private static var headsAllowed: Bool {
        instantOn && !PhonePolicy.energySaving && ProcessInfo.processInfo.thermalState == .nominal
            && PhonePolicy.canBufferAhead && !PhoneResources.shared.constrainedNetwork && !StreamQuality.saving
    }

    /// Learns the addresses of the first four visible songs, one at a time (a few KB each, cached 5 h).
    private func learnAddresses(_ songs: [Song], after delay: Double = 0, heads: Bool = false) {
        guard dependencies == nil, !PhonePolicy.energySaving else { return }
        // A known address saves ~0.7 s on the tap (diagnostics 23.12: 1693 vs 2415 ms). While music plays, only on
        // Wi-Fi: on mobile data the radio is not woken again for every list that appears.
        guard !isPlaying || PhoneResources.shared.unmetered else { return }
        let tracks = songs.filter { !$0.isVideo }.prefix(4).map(\.track)
            .filter { track in track.videoId.map { OfflineAudio.file($0) == nil } ?? false }
        guard !tracks.isEmpty else { return }
        visibleTask?.cancel()
        visibleTask = Task(priority: .utility) {
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            for (rank, track) in tracks.enumerated() {
                guard !Task.isCancelled, WorkBudget.allowed(.ahead, .now),
                      await StreamResolver.shared.preparationAllowed() else { return }
                // An album clip: ask for its audio first, or the tap waits for that answer.
                var answer = AudioVersions.shared.prepared(track)
                if answer == nil { answer = await AudioVersions.shared.id(for: track) }
                guard !Task.isCancelled, let id = answer, OfflineAudio.file(id) == nil else { continue }
                guard let source = try? await StreamResolver.shared.stream(for: id) else { continue }
                if heads, rank < (PhoneResources.shared.unmetered ? 3 : 1), Self.headsAllowed {
                    await HeadCache.shared.prefetch(id, source: source)
                }
            }
        }
    }

    private var aheadTask: Task<Void, Never>?
    private var visibleTask: Task<Void, Never>?

    /// Addresses for the next songs, one at a time, so a skip or the end of a song starts without the 5–7 s wait.
    /// Only addresses (a few KB each, cached for hours by StreamResolver); audio is buffered for one song only.
    /// The next YouTube Music songs of the queue (wrapping with repeat all) that have no saved copy yet.
    private func upcoming(_ count: Int) -> [String] {
        var ids: [String] = []
        for step in 1...max(1, count) {
            var i = index + step
            if i >= queue.count { guard wraps else { break }; i -= queue.count }
            guard queue.indices.contains(i), let id = AudioVersions.shared.prepared(queue[i]), !ids.contains(id),
                  OfflineAudio.file(id) == nil else { continue }
            ids.append(id)
        }
        return ids
    }

    private var pairsTask: Task<Void, Never>?

    /// The pairs of the next album clips, found while this song plays: they are then prepared like any song.
    private func findPairsAhead() {
        guard dependencies == nil, PhonePolicy.canResolveAhead, !externalRoute, !queue.isEmpty else { return }
        var coming: [Track] = []
        for step in 1...queue.count where coming.count < 3 {
            var i = index + step
            if i >= queue.count { guard wraps else { break }; i -= queue.count }
            guard queue.indices.contains(i), queue[i].needsAudioVersion,
                  AudioVersions.shared.prepared(queue[i]) == nil else { continue }
            coming.append(queue[i])
        }
        guard !coming.isEmpty else { return }
        pairsTask?.cancel()
        pairsTask = Task(priority: .utility) { [weak self] in
            var found = false
            for track in coming {
                guard !Task.isCancelled, await StreamResolver.shared.preparationAllowed() else { return }
                if await AudioVersions.shared.id(for: track) != nil { found = true }
            }
            guard found, !Task.isCancelled, let self, self.isPlaying, !self.onPrefix else { return }
            // The coming song may be the one just learnt: it is buffered now, not at the next change of the queue.
            if self.started, !self.resolving, !self.stitching, self.standby?.id != self.followingID {
                self.prepareNext(keepingPlan: true)
            } else {
                self.resolveAhead()
                self.prefetchAhead()
            }
        }
    }

    private func resolveAhead() {
        aheadTask?.cancel()
        guard dependencies == nil, PhonePolicy.canResolveAhead, !queue.isEmpty else { return }
        // The next song is always prepared; the one after it only when nothing argues for saving.
        let ids = upcoming(WorkBudget.allowed(.ahead, .now) ? 2 : 1)
        guard !ids.isEmpty else { return }
        aheadTask = Task(priority: .utility) { [weak self] in
            for (position, id) in ids.enumerated() {
                guard !Task.isCancelled, await StreamResolver.shared.preparationAllowed() else { return }
                do { _ = try await StreamResolver.shared.stream(for: id, lane: position == 0 ? .next : .ahead) }
                catch {
                    guard (error as? StreamResolver.Failure)?.needsLogin == true else { continue }
                    await self?.substituteNext(id: id)
                }
            }
        }
    }

    private func prepareNext(keepingPlan: Bool = false) {
        // A mix under way runs for many seconds; queue changes are checked again before it hands over.
        guard !(stitching && (armedMix != nil || bridgePlayer != nil)) else { return }
        // A run has its own next song; nothing is prepared on the two players meanwhile.
        if let run = albumRun { return syncAlbum(run) }
        if keepingPlan, !onPrefix, MixSettings.active, mixNext != nil || mixPending, transitionPoint != nil, index + 1 < queue.count,
           let current, let id = queue[index + 1].videoId, listenedPair == id, standby?.id == id,
           !albumJoin(current, queue[index + 1]) {
            prefetchAhead()
            return
        }
        cancelTransition()
        // The next song, the transitions and the radio's continuation wait until the whole file plays.
        if onPrefix {
            if MixSettings.active, index + 1 < queue.count { noteWhy(.onPrefix, tag: Diag.tag(queue[index + 1].videoId)) }
            overlapOffPrefix()
            return
        }
        extendIfNeeded()
        askJoinsAgain()
        guard isPlaying, started, !resolving, repeatMode != .one else { clearPreloading(); return }
        resolveAhead()
        findPairsAhead()
        if let dependencies {
            if index + 1 < queue.count, let id = queue[index + 1].videoId, dependencies.downloadedFile(id) == nil {
                dependencies.prefetch(id)
            }
            return
        }
        prefetchAhead()
        learnAlbums()
        if !sleepAfterSong, let item = player.currentItem, item.status == .readyToPlay {
            // The mixer overlaps YouTube songs itself; a pair it cannot take keeps the ordinary crossfade.
            if !(MixSettings.working && index + 1 < queue.count && queue[index + 1].videoId != nil) {
                if current?.isRemote == true { planStreamTransition(item) } else { planTransition(item) }
            }
            planStitch()
        }
        let next = repeatMode == .one ? current : (index + 1 < queue.count ? queue[index + 1] : (wraps ? queue.first : nil))
        guard let next else { clearPreloading(); return }
        // Set the steady-state buffer before the song starts so its first tick needs no write.
        // Near the end (a seek there) there is no time to wait either.
        let ending = duration > 0 && (tailEnd ?? duration) - position <= 40
        let delay = ending || current.map { albumJoin($0, next) } == true ? 0.0 : 8.0
        schedulePreparation(next, delay: delay, queued: true)
    }

    /// The pair last written to the diagnostics, and what was decided for it: planning runs many times a song.
    private var notedJoin: String?

    /// How an album-like pair is going to be joined, and why. Song names only if the person switched them on.
    private func noteJoin(_ a: Track, _ b: Track, path: String, ready: Bool, left: Double) {
        let book = AlbumBook.shared, order = book.neighbours(a, b)
        guard book.same(a, b) || order != false, let id = b.videoId else { return }
        let why: String
        if !TransitionPlan.gapless {
            why = "gaplessOff"
        } else if playsClip(a) || playsClip(b) || !bothRecordings(a, b) {
            why = "clip"
        } else if let order {
            why = order ? "order" : "notNeighbours"
        } else {
            why = albumJoin(a, b) ? "sameAlbumUnknownOrder" : "unknownAlbum"
        }
        let key = [a.videoId ?? "", id, path, why, "\(ready)", "\(onPrefix)"].joined(separator: "|")
        guard notedJoin != key else { return }
        notedJoin = key
        var fields = ["tag": Diag.tag(id), "nb": order.map { $0 ? "1" : "0" } ?? "nil", "path": path, "why": why,
                      "src": (AudioVersions.shared.prepared(b) ?? id) == id ? (OfflineAudio.file(id) == nil ? "stream" : "file")
                          : (albumFile(b) == nil ? "pairStream" : "pairFile"), "standby": ready ? "ready" : "no",
                      "left": String(format: "%.1f", left), "prefix": onPrefix ? "1" : "0"]
        if why == "clip" { fields["type"] = "\(a.videoType ?? "unknown")/\(b.videoType ?? "unknown")" }
        if let title = Diag.title(a.title)["title"] { fields["from"] = title }
        fields.merge(Diag.title(b.title)) { old, _ in old }
        Diag.log("albumJoin", fields)
    }

    private func prefetchAhead() {
        let ahead = LoadAhead.now
        var ids = ahead.songsAhead > 0 ? upcoming(ahead.songsAhead) : [], mix: [String] = []
        if MixSettings.active, index + 1 < queue.count, AudioVersions.shared.prepared(queue[index + 1]) != nil {
            mix = MixSource.wanted(current: current, next: queue[index + 1],
                                   id: { AudioVersions.shared.prepared($0) }) { OfflineAudio.file($0) != nil }
            ids = mix + ids.filter { !mix.contains($0) }
        }
        // Over Wi‑Fi the record's next song needs no permission of its own.
        if let album = comingAlbum(), !ids.contains(album) { ids.insert(album, at: 0) }
        let whole = comingWhole()
        if let whole, !ids.contains(whole) { ids.insert(whole, at: 0) }
        AheadCache.shared.prefetch(ids, mix: Set(mix), reserve: ahead == .reserve,
                                   settle: mix.isEmpty && comingAlbum() == nil ? ahead.settleSeconds : 5,
                                   nextWhole: whole)
    }

    /// The learned analysis of the coming song takes a while: begun once the playing one is thirty seconds in, not
    /// near its end.
    private func analyseAhead() {
        let next = index + 1 < queue.count ? queue[index + 1] : nil
        let id = next.flatMap { AudioVersions.shared.prepared($0) }
        if let early = earlyMap, early.id != id, early.id != current.flatMap({ AudioVersions.shared.prepared($0) }) {
            early.task.cancel()
            earlyMap = nil
        }
        guard let next, let id, earlyMap?.id != id, position >= 30, isPlaying, !isBuffering, pendingSeek == nil,
              MixSettings.working, MixModels.ready, MixHealth.healthy(), MixPreparationBudget(.now).canAnalyse,
              let file = OfflineAudio.file(id) ?? next.fileURL else { return }
        // Low all the way: who waits for a task lends it their priority.
        earlyMap = (id, Task(priority: .utility) {
            _ = await MixAnalysisQueue.shared.map(for: id, file: file, urgent: true)
        })
    }

    /// The next song of the record, when this one is near enough its end that the join needs it on the phone.
    private func comingAlbum() -> String? {
        guard TransitionPlan.albumQueue(), repeatMode != .one, !sleepAfterSong, index + 1 < queue.count,
              let current, PhoneResources.shared.unmetered || (position >= 30 && (tailEnd ?? duration) - position <= 150),
              albumJoin(current, queue[index + 1]),
              // The id that will play: a clip row's album audio has its own.
              let id = AudioVersions.shared.prepared(queue[index + 1]), OfflineAudio.file(id) == nil else { return nil }
        return id
    }

    /// The coming song of a pair that will be mixed or joined, when this one is near enough its end to fetch it
    /// whole over mobile data too.
    private func comingWhole() -> String? {
        guard index + 1 < queue.count, let current else { return nil }
        let next = queue[index + 1]
        let mixed = MixSettings.active && !albumJoin(current, next)
        guard let id = comingAlbum() ?? (mixed ? AudioVersions.shared.prepared(next) : nil), OfflineAudio.file(id) == nil,
              MixSource.mayFetchNext(allowed: MixSettings.nextOnMobile, state: .now,
                                     canBuffer: PhonePolicy.canBufferAhead, heard: position,
                                     left: (tailEnd ?? duration) - position,
                                     eager: mixFetchesEarly) else { return nil }
        if fetchedNext?.id != id {
            fetchedNext = (current.videoId, id, PhoneResources.shared.unmetered ? "wifi" : "cell")
        }
        return id
    }

    /// Whether the coming song's early file was played or left: the price of fetching it, for the diagnostics.
    private func noteFetchedNext() {
        guard let fetched = fetchedNext, current?.videoId != fetched.from else { return }
        fetchedNext = nil
        guard let file = OfflineAudio.file(fetched.id) else { return }
        let bytes = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        Diag.log("mixFetch", ["tag": Diag.tag(fetched.id), "net": fetched.net, "kb": "\(bytes / 1024)",
                              "used": current.flatMap { AudioVersions.shared.prepared($0) } == fetched.id ? "yes" : "skipped"])
    }

    /// The coming song arrived as a file while its stream waits: the file is buffered instead, so that it plays
    /// from the phone and is not fetched twice.
    private func bufferFromFile() {
        if let run = albumRun { appendAlbum(run); return }
        if !stitching, !onPrefix, isPlaying, index + 1 < queue.count {
            prepareAlbumEntry(queue[index + 1])
        }
        guard !stitching, index + 1 < queue.count, let id = queue[index + 1].videoId, let standby, standby.id == id,
              !standby.url.isFileURL, (tailEnd ?? duration) - position > 20,
              let file = OfflineAudio.file(standby.playID), PhonePolicy.canHoldNext else { return }
        let playID = standby.playID
        cancelPreparation()
        buffer(id, playID: playID, url: file, duration: LengthBook.shared.trusted(playID)?.seconds)
    }

    /// A song of the pair has arrived after the end was planned blind: now its map can say where and how.
    private func mixSourceArrived() {
        guard !onPrefix, isPlaying, MixSettings.active, !sleepAfterSong, !stitching, mixNext == nil, transitionPoint != nil,
              let item = player.currentItem, let current, index + 1 < queue.count else { return }
        let next = queue[index + 1]
        guard let nextID = next.videoId, let standby, standby.id == nextID,
              MixSettings.eligible(sameAlbum: albumJoin(current, next), externalRoute: externalRoute,
                                   repeatOne: repeatMode == .one, canMix: PhonePolicy.canMix,
                                   length: joinLength, position: position),
              let mine = mixFile(current, asset: item.asset),
              let theirs = mixFile(next, asset: standby.player.currentItem?.asset) else {
            step("mix.skip", "source")
            return
        }
        listen(to: mine, and: theirs, item: item, next: next, nextID: nextID)
    }

    /// The person asks for the coming pair's plan now: whatever of the planning can start, does. Both steps
    /// check for themselves that there is something to do.
    func planNow() {
        guard MixSettings.active, mixNext == nil, !mixPending else { return }
        if transitionPoint == nil { planStitch() } else { mixSourceArrived() }
    }

    /// Album neighbours as the screens show them: asked off the main thread, never waited for in a body.
    private var shownJoins: [String: Bool] = [:]

    private func shownAlbumJoin(_ a: Track, _ b: Track) -> Bool {
        guard TransitionPlan.gapless else { return false }
        let key = a.id + "\u{1F}" + b.id
        if let known = shownJoins[key] { return known }
        shownJoins[key] = false
        Task.detached(priority: .userInitiated) { [weak self] in
            guard AlbumBook.shared.neighbours(a, b) ?? false else { return }
            await self?.showJoin(key)
        }
        return false
    }

    private func showJoin(_ key: String) {
        objectWillChange.send()
        shownJoins[key] = true
    }

    /// The albums may be better known now: pairs that were not neighbours are asked about again.
    private func askJoinsAgain() {
        shownJoins = shownJoins.filter(\.value)
    }

    /// The state of the coming pair, for the screens. Reads only what the player already publishes or holds.
    var mixStatus: MixStatus {
        let next = index + 1 < queue.count ? queue[index + 1] : nil
        let style = mixNext.map { $0.learned?.title ?? $0.plan.style.title }
        // `shownAlbumJoin` honours «Без пауз в альбомах».
        return MixStatus.of(.init(
            on: MixSettings.active, why: mixWhy, pending: mixPending, nextStyle: style,
            learned: mixNext?.learned != nil, repeatOne: repeatMode == .one, canMix: PhonePolicy.canMix,
            otherDevice: externalRoute, arriving: nextArrives(next),
            // Not even the album is looked up with the mixer off.
            sameAlbum: MixSettings.active && current.flatMap { current in next.map { shownAlbumJoin(current, $0) } } == true))
    }

    /// Over Wi‑Fi, or with «Завжди», the coming song of a mix is fetched as soon as this one has been heard a while.
    private var mixFetchesEarly: Bool {
        MixSettings.active && (PhoneResources.shared.unmetered || MixSettings.mobile)
    }

    /// Whether the coming song's file is still to be fetched for the mix, with time left to use it.
    private func nextArrives(_ next: Track?) -> Bool {
        guard let next, AudioVersions.shared.prepared(next) != nil else { return false }
        let left = (tailEnd ?? duration) - position
        return left > 60 && MixSource.mayFetchNext(allowed: MixSettings.nextOnMobile, state: .now,
                                                   canBuffer: PhonePolicy.canBufferAhead, heard: 30, left: 0)
    }

    /// The chip between queue[i] and queue[i + 1] for a pair after the coming one.
    func laterChip(after i: Int) -> (text: String, edited: Bool, album: Bool) {
        guard queue.indices.contains(i), queue.indices.contains(i + 1) else { return (T("Авто"), false, false) }
        let a = queue[i], b = queue[i + 1]
        if shownAlbumJoin(a, b) { return (T("Склейка"), false, true) }
        if let first = a.videoId, let second = b.videoId,
           case let saved = MixOverrides.shared[MixOverrides.pair(first, second), in: source(of: a, b)],
           !saved.isEmpty {
            return (saved.chipTitle ?? T("Авто"), true, false)
        }
        return (T("Авто"), false, false)
    }

    /// Album neighbours (by the album's own order) join without a gap; other songs of one album are an ordinary
    /// pair. Until the order is read, two songs of one album that follow each other in the queue are taken for
    /// neighbours: an overlap would smear a record that runs on.
    private func albumJoin(_ a: Track, _ b: Track) -> Bool {
        // A clip in place of the album's audio has its own edges: no stitch next to it.
        TransitionPlan.gapless && !playsClip(a) && !playsClip(b)
            && AlbumBook.shared.joins(a, b, unknownOrder: TransitionPlan.albumQueue())
            && (!TransitionPlan.albumQueue() || bothRecordings(a, b))
    }

    private func bothRecordings(_ a: Track, _ b: Track) -> Bool {
        AudioVersions.shared.playsRecording(a) && AudioVersions.shared.playsRecording(b)
    }

    private func playsClip(_ track: Track) -> Bool { track.videoId.map(clipStandIns.contains) ?? false }

    private var askedAlbums: Set<String> = []
    /// The end is near and the coming song has not arrived: `awaitBuffer` owns the plan meanwhile.
    private var awaitingBuffer = false
    /// This song has passed the point where the coming one is fetched whole.
    private var askedWhole = false
    /// The coming song fetched early: asked while `from` played, over network `net`.
    private var fetchedNext: (from: String?, id: String, net: String)?
    private var askedOrders: Set<String> = []
    /// An order still unread a minute before the end is asked for once more.
    private var askedOrderAgain = false

    /// A pair from a list that names no album: YouTube is asked once, then the transition is planned again.
    private func learnAlbums() {
        guard !PhonePolicy.offline, index + 1 < queue.count else { return }
        let generation = loadGeneration
        // Two songs of one album with its order unread are wanted at once: the order decides how they join.
        let urgent = AlbumBook.shared.unreadAlbum(queue[index], queue[index + 1]) != nil
        Task { [weak self] in
            // A song tapped past needs no albums: ask only for one that stays.
            if !urgent { try? await Task.sleep(for: .seconds(2)) }
            guard let self, self.loadGeneration == generation, self.index + 1 < self.queue.count else { return }
            let pair = [self.queue[self.index], self.queue[self.index + 1]]
            let ids = pair.filter { AlbumBook.shared.keys(for: $0).isEmpty }
                .compactMap(\.videoId).filter { !self.askedAlbums.contains($0) }
            var learned = false
            if !ids.isEmpty {
                self.askedAlbums.formUnion(ids)
                if let found = try? await YTMusic.shared.songs(ids: ids) {
                    AlbumBook.shared.learn(found)
                    learned = found.contains { $0.album != nil }
                }
            }
            // Two songs of one album: its page says whether they are neighbours. `browse` records the order.
            if self.loadGeneration == generation, let album = AlbumBook.shared.unreadAlbum(pair[0], pair[1]),
               self.askedOrders.insert(album).inserted, (try? await YTMusic.shared.browse(album)) != nil,
               self.index + 1 < self.queue.count {
                learned = true
            }
            guard learned, self.loadGeneration == generation, self.isPlaying, self.started, !self.stitching else { return }
            self.prepareNext(keepingPlan: true)
        }
    }

    private func askOrderAgain(left: Double) {
        guard !askedOrderAgain, isPlaying, duration > 0, left <= 60, index + 1 < queue.count,
              let album = AlbumBook.shared.unreadAlbum(queue[index], queue[index + 1]) else { return }
        askedOrderAgain = true
        askedOrders.remove(album)
        learnAlbums()
    }

    // MARK: Albums on one clock (FIX-ios-073-gapless, path C)

    private var albumRun: AlbumRun?
    /// The song whose next load goes the ordinary way.
    private var albumSkipped: String?
    /// The song a pause let a run go on.
    private var albumPaused: String?

    private var albumRouteOK: Bool {
        AlbumMode.routeOK(AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType))
    }

    private func albumFile(_ track: Track) -> (id: String, url: URL)? {
        guard let id = AudioVersions.shared.prepared(track) else { return nil }
        if let dependencies { return dependencies.downloadedFile(id).map { (id, $0) } }
        guard let url = OfflineAudio.file(id) else { return nil }
        return (id, url)
    }

    /// The length to the millisecond, for a file that does not say what the encoder added to it.
    private func albumStated(_ id: String) -> Double? {
        LengthBook.shared.trusted(id).flatMap { $0.audibleEnd ?? ($0.origin == .stated ? $0.seconds : nil) }
    }

    /// The song after the sounding one, when a run may go on into it.
    private func albumNext() -> (track: Track, file: (id: String, url: URL))? {
        guard repeatMode != .one, !sleepAfterSong, index + 1 < queue.count, let current else { return nil }
        let next = queue[index + 1]
        guard albumJoin(current, next), let file = albumFile(next) else { return nil }
        return (next, file)
    }

    /// Takes the song from the two players, from `startAt`, when the record goes on into the next one and both
    /// files are here. false: it goes the ordinary way.
    private func enterAlbum(startAt: Double) -> Bool {
        let skipped = albumSkipped
        albumSkipped = nil
        albumPaused = nil
        guard dependencies?.albumPlayback ?? integrated, TransitionPlan.albumQueue(), !AlbumMode.off(), albumRouteOK,
              let track = current, track.id != skipped, albumNext() != nil, let file = albumFile(track) else { return false }
        if file.url.path.hasPrefix(AheadCache.directory.path) { AheadCache.touch(file.url) }
        let run = AlbumRun(song: track.id)
        albumRun = run
        player.replaceCurrentItem(with: nil)
        playingID = file.id
        length.truth = LengthBook.shared.trusted(file.id)
        applyLength()
        _ = Equalizer.shared.bind(nil, song: track.videoId ?? track.id)
        let stated = albumStated(file.id)
        run.loading = Task { [weak self] in
            let reader = try? await AlbumReader(url: file.url, stated: stated, from: startAt)
            guard !Task.isCancelled, let self, self.albumRun === run else { return }
            guard let reader, self.startAlbum(run, reader, from: startAt) else {
                return self.leaveAlbum("open", failed: true)
            }
        }
        publishState()
        return true
    }

    private func startAlbum(_ run: AlbumRun, _ reader: AlbumReader, from: Double) -> Bool {
        guard (try? AVAudioSession.sharedInstance().setActive(true)) != nil else { return false }
        let renderer = albumRenderer(run, reader, from: from)
        renderer.start()
        started = true
        resolving = false
        isBuffering = false
        letSleep()
        publishState()
        Diag.log("album", ["enter": "start", "tag": Diag.tag(current?.videoId), "at": "\(Int(from))"])
        appendAlbum(run)
        return true
    }

    private func albumRenderer(_ run: AlbumRun, _ reader: AlbumReader, from: Double) -> AlbumRenderer {
        let renderer = AlbumRenderer(first: reader, from: from,
                                     processor: Equalizer.shared.albumProcessor(rate: reader.rate))
        renderer.volume = sleepScale
        renderer.onTime = { [weak self, weak run] time in
            MainActor.assumeIsolated { if let run { self?.albumTime(time, run) } }
        }
        renderer.onAdvance = { [weak self, weak run] song in
            MainActor.assumeIsolated { if let run { self?.albumAdvanced(song, run) } }
        }
        renderer.onEnd = { [weak self, weak run] in
            MainActor.assumeIsolated { if let run { self?.albumEnded(run) } }
        }
        renderer.onFail = { [weak self, weak run] why in
            MainActor.assumeIsolated {
                guard let self, let run else { return }
                // Before it has taken over, it is only marked: the two players are still sounding.
                run.failed = why
                if self.albumRun === run { self.leaveAlbum(why, failed: true) }
            }
        }
        run.renderer = renderer
        return renderer
    }

    /// Twice a second while a run sounds: what `tick` does for the two players.
    private func albumTime(_ time: Double, _ run: AlbumRun) {
        guard albumRun === run, isPlaying, time.isFinite, run.sounding == current?.id else { return }
        if time > position {
            noteSound(time)
            followListen()
            short.add(time - position)
            countListening(delta: time - position)
        }
        position = time
        if sleepAfterSong, duration > 0, SleepFade.enabled {
            setSleepScale(SleepFade.scale(remaining: duration - time, window: SleepFade.song))
        }
        if Date().timeIntervalSince(lastSaved) > 15 { saveState() }
        if !askedWhole, (PhoneResources.shared.unmetered && comingAlbum() != nil)
            || (time >= 30 && duration > 0 && duration - time <= 150) {
            askedWhole = true
            prefetchAhead()
        }
        // The next file may have arrived since.
        appendAlbum(run)
    }

    /// Puts the following song on the run's timeline: one ahead, no more.
    private func appendAlbum(_ run: AlbumRun) {
        guard albumRun === run, let renderer = run.renderer, !run.appending, run.sounding == current?.id,
              run.songs.count == renderer.index + 1, let next = albumNext(), run.refused != next.track.id else { return }
        run.appending = true
        let stated = albumStated(next.file.id)
        Task { [weak self] in
            let reader = try? await AlbumReader(url: next.file.url, stated: stated)
            run.appending = false
            guard let self, self.albumRun === run, run.songs.count == renderer.index + 1,
                  self.albumNext()?.track.id == next.track.id else { return }
            guard let reader, renderer.append(reader) else {
                Diag.log("joint", ["by": "album", "path": "fallback", "tag": Diag.tag(next.file.id),
                                   "why": reader == nil ? "open" : "formatOrRenderer",
                                   "silentMs": "unknown", "extraMs": "unknown"])
                run.refused = next.track.id
                return
            }
            run.songs.append(next.track.id)
        }
    }

    /// The queue or a setting changed under a run.
    private func syncAlbum(_ run: AlbumRun) {
        guard let renderer = run.renderer else { return }
        let i = renderer.index
        if run.songs.count > i + 1, albumNext()?.track.id != run.songs[i + 1] {
            // Its sound is already on the timeline: only a new run takes it back.
            return leaveAlbum("queue")
        }
        extendIfNeeded()
        appendAlbum(run)
    }

    /// The next song of the run has begun to sound: the player's state follows, the sound is left alone.
    private func albumAdvanced(_ song: Int, _ run: AlbumRun) {
        guard albumRun === run else { return }
        guard song < run.songs.count, index + 1 < queue.count, queue[index + 1].id == run.songs[song],
              let file = albumFile(queue[index + 1]) else { return leaveAlbum("queue") }
        followAlbum(run, file.id)
    }

    /// The queue moves on to the song the renderer has begun; `id`: the one whose audio it is.
    private func followAlbum(_ run: AlbumRun, _ id: String) {
        AlbumMode.noteSuccess()
        finishListening()
        index += 1
        position = 0
        loadGeneration = UUID()
        lastLoadBy = "gapless"
        askedWhole = false
        askedOrderAgain = false
        playingID = id
        length = lengthOfCurrent()
        length.truth = LengthBook.shared.trusted(id)
        applyLength()
        Diag.log("song", ["by": "gapless", "src": "ready", "result": "ok", "tag": Diag.tag(current?.videoId)])
        followListen()
        _ = Equalizer.shared.bind(nil, song: current?.videoId ?? current?.id)
        saveState()
        extendIfNeeded()
        resolveAhead()
        appendAlbum(run)
    }

    // The first joint: the leaving song is on AVPlayer, the coming one starts on the renderer at the host time the
    // leaving one stops.

    /// The coming song's file, opened while the leaving one still plays.
    private var albumReady: (id: String, reader: AlbumReader)?
    /// A renderer set to start, not yet the player's song.
    private var albumComing: AlbumRun?

    private var openingAlbum: Task<Void, Never>?
    private var openingID: String?

    private func prepareAlbumEntry(_ next: Track) {
        guard dependencies?.albumPlayback ?? integrated, TransitionPlan.albumQueue(), !AlbumMode.off(), albumRouteOK,
              let current, albumJoin(current, next), let file = albumFile(next),
              openingID != next.id else { return }
        if albumReady?.id == next.id, albumReady?.reader.url == file.url {
            scheduleReadyAlbum(next)
            return
        }
        openingAlbum?.cancel()
        openingID = next.id
        let generation = loadGeneration, stated = albumStated(file.id)
        openingAlbum = Task { [weak self] in
            let reader = try? await AlbumReader(url: file.url, stated: stated)
            guard let self, !Task.isCancelled, self.loadGeneration == generation else { return }
            self.openingID = nil
            guard let reader, self.albumRun == nil, !self.stitching, self.albumNext()?.track == next,
                  self.albumFile(next)?.url == file.url else { return }
            self.albumReady = (next.id, reader)
            self.scheduleReadyAlbum(next)
        }
    }

    private func scheduleReadyAlbum(_ next: Track) {
        guard transitionPoint == nil, isPlaying, started, !stitching, !onPrefix, !externalRoute,
              pendingSeek == nil, !sleepAfterSong, repeatMode != .one, let item = player.currentItem,
              let id = next.videoId, joinLength.isFinite, joinLength > position + TransitionPlan.lead else { return }
        scheduleStitch(item, next: next, nextID: id, length: joinLength)
    }

    /// false: the two players join the songs as before.
    private func enterAlbumAtSeam(_ item: AVPlayerItem, next: Track, length: Double) -> Bool {
        guard TransitionPlan.albumQueue(), let ready = albumReady, ready.id == next.id,
              ready.reader.url == albumFile(next)?.url, !sleepAfterSong, albumRouteOK, !AlbumMode.off() else { return false }
        albumReady = nil
        cancelTransition()
        let run = AlbumRun(song: next.id)
        let renderer = albumRenderer(run, ready.reader, from: 0)
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        let fired = item.currentTime().seconds
        let host = TransitionPlan.stitchHostTime(nowHost: now, position: fired, length: length)
        renderer.start(at: host)
        albumComing = run
        stitching = true
        let delta = fired - length + CMTimeGetSeconds(CMTimeSubtract(host, now))
        let skew = delta.isFinite ? Int((delta * 1000).rounded()) : 0
        Diag.log("joint", ["tag": Diag.tag(next.videoId), "by": "album", "path": "enter", "basis": "schedule",
                           "silentMs": "\(max(0, skew))", "extraMs": "\(max(0, -skew))",
                           "lateMs": "\(max(0, Int(((fired - length) * 1000).rounded())))"])
        let generation = loadGeneration
        let wait = max(0, CMTimeGetSeconds(CMTimeSubtract(host, now))) + 0.02
        stitchTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(wait * 1e9)) } catch { return }
            guard let self, self.stitching, self.albumComing === run else { return }
            guard self.loadGeneration == generation, run.failed == nil, self.index + 1 < self.queue.count,
                  self.queue[self.index + 1] == next, let file = self.albumFile(next) else {
                if run.failed != nil { AlbumMode.noteFailure() }
                self.cancelStitch()
                // The leaving song's end was ignored while this was pending.
                if self.loadGeneration == generation { self.finishedCurrent() }
                return
            }
            self.takeOverAlbum(run, file.id)
        }
        return true
    }

    /// The leaving song has ended: the two players are let go and the run is the player.
    private func takeOverAlbum(_ run: AlbumRun, _ id: String) {
        albumComing = nil
        stitching = false
        stitchTask = nil
        albumRun = run
        cancelTransition()
        monitor?.cancel()
        soundWatch?.cancel()
        startWatch?.cancel()
        startWatch = nil
        statusObservation = nil
        for observer in itemObservers { NotificationCenter.default.removeObserver(observer) }
        itemObservers = []
        clearEndBoundary()
        sounding = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        standby = nil
        streaming = false
        hardEnd = .invalid
        tailEnd = nil
        followAlbum(run, id)
    }

    private func dropComingAlbum() {
        guard let run = albumComing else { return }
        albumComing = nil
        run.renderer?.onFail = nil
        run.renderer?.stop()
    }

    private func albumEnded(_ run: AlbumRun) {
        guard albumRun === run, isPlaying, run.sounding == current?.id else { return }
        AlbumMode.noteSuccess()
        endAlbum()
        songEnded()
    }

    private func endAlbum() {
        openingAlbum?.cancel()
        openingAlbum = nil
        openingID = nil
        albumReady = nil
        guard let run = albumRun else { return }
        albumRun = nil
        run.loading?.cancel()
        guard let renderer = run.renderer else { return }
        renderer.onTime = nil
        renderer.onAdvance = nil
        renderer.onEnd = nil
        renderer.onFail = nil
        renderer.stop()
    }

    /// Back to the two players, at the same place.
    private func leaveAlbum(_ why: String, failed: Bool = false) {
        guard let run = albumRun else { return }
        let at = run.renderer?.position ?? position
        Diag.log("album", ["leave": why])
        if failed { AlbumMode.noteFailure() }
        albumSkipped = current?.id
        endAlbum()
        position = at
        loadCurrent(autoplay: isPlaying, startAt: at, retry: true, fresh: false, by: "album")
    }

    /// Undoes a scheduled stitch: the waiting player is stopped and rewound.
    private func cancelStitch() {
        stitchTask?.cancel()
        stitchTask = nil
        joint = nil
        mixWatch?.cancel()
        mixWatch = nil
        dropComingAlbum()
        guard stitching else { return }
        stitching = false
        endMixing()
        cancelBridge()
        standby?.player.pause()
        standby?.player.automaticallyWaitsToMinimizeStalling = true
        standby?.player.currentItem?.seek(to: .zero, completionHandler: nil)
        armedMix?.leaving.mix.arm(nil)
        armedMix?.coming.mix.arm(nil)
        armedMix = nil
        if armedRate != 1, player.rate > 0 { player.rate = 1 }
        armedRate = 1
    }

    /// The queue changed while the coming song was already heard: it leaves over a second, not at once, and the
    /// new pair is planned.
    private func dropIncoming() {
        let coming = standby?.player
        standby = nil
        // Both curves stay on: without its own the coming song would be louder for that second, and the leaving one,
        // already fading, would jump back to full. With repeat on it plays again, so there its curve goes.
        if repeatMode == .one { armedMix?.leaving.mix.arm(nil) }
        armedMix = nil
        cancelStitch()
        if let coming {
            Task { @MainActor in
                let from = coming.volume
                for step in 1...10 {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    coming.volume = from * Float(10 - step) / 10
                }
                coming.pause()
            }
        }
        prepareNext()
    }

    private func cancelTransition(by caller: String = #function) {
        listenedPair = nil
        cancelStitch()
        if mixNext != nil { mixNext = nil }
        if mixPending { mixPending = false }
        if mixWhy != nil { mixWhy = nil }
        awaitingBuffer = false
        mixTask?.cancel()
        mixTask = nil
        if let transitionPoint {
            step("plan.cancel", caller)
            player.removeTimeObserver(transitionPoint)
        }
        transitionPoint = nil
    }

    /// The sleep timer's share of the volume; 1 outside its last seconds.
    private var sleepScale: Float = 1
    #if DEBUG
    var outputVolume: Float { player.volume }
    /// The players whose sound a test listens to: the playing one, the one fading out and the waiting one.
    var tracedPlayers: [AVPlayer] { [player, outgoing, standby?.player].compactMap { $0 } }
    #endif

    /// The one place a player's volume is set.
    private func applyVolume(_ target: AVPlayer, _ volume: Float, track: Track?) {
        let level: Float = bridgeSounding && target === player ? 0 : volume * sleepScale
        if target.volume != level { target.volume = level }
    }

    private func setSleepScale(_ scale: Float) {
        guard scale != sleepScale else { return }
        sleepScale = scale
        albumRun?.renderer?.volume = scale
        albumComing?.renderer?.volume = scale
        bridgePlayer?.volume = scale
        // A rising crossfade picks the new share up at its next step. (`fade` itself stays set after it ends.)
        if fadeIn == nil { applyVolume(player, 1, track: current) }
    }

    /// `keepCurve`: a pause. The song that was mixed in goes on from there on its curve, not louder at once.
    private func stopFade(keepCurve: Bool = false) {
        if !handingOver { cancelBridge() }
        applyVolume(player, 1, track: current)
        if !keepCurve {
            mixedIn?.mix.arm(nil)
            mixedIn = nil
        }
        fadeIn = nil
        fade?.cancel()
        outgoing?.pause()
        outgoing = nil
        fade = nil
    }

    /// Streamed songs: when the next song's audio is already buffered (standby), overlap the two with an
    /// equal-power fade. Same album: no fade (keeps live albums and DJ mixes seamless).
    private func planStreamTransition(_ item: AVPlayerItem) {
        let seconds = UserDefaults.standard.double(forKey: "phone.transition")
        // Allowed with the screen locked: only hard saving (Low Power, eco, serious heat) stops it.
        guard seconds >= 0.5, PhonePolicy.canBufferAhead, !externalRoute, isPlaying, repeatMode != .one,
              index + 1 < queue.count, let current, current.isRemote else { return }
        let next = queue[index + 1]
        guard let nextID = next.videoId,
              !albumJoin(current, next) else { return }
        let length = joinLength
        guard length > seconds + 5, position < length - seconds else { return }
        let point = NSValue(time: CMTime(seconds: length - seconds, preferredTimescale: 600))
        transitionPoint = player.addBoundaryTimeObserver(forTimes: [point], queue: .main) { [weak self] in
            Task { @MainActor in
                guard let self, self.isPlaying, !self.externalRoute, self.player.currentItem === item,
                      self.pendingSeek == nil, self.index + 1 < self.queue.count, self.queue[self.index + 1] == next,
                      let standby = self.standby, standby.id == nextID,
                      standby.player.currentItem?.status == .readyToPlay else { return }
                if self.replanAlbum(next) { return }
                self.cancelTransition()
                Diag.log("transition", ["tag": Diag.tag(nextID), "kind": "crossfade", "seconds": "\(seconds)"])
                let (old, leaving) = self.promote(by: "crossfade")
                self.overlap(from: old, leaving: leaving, seconds: seconds)
            }
        }
    }

    /// The plain crossfade, one for saved files and streams: the coming song rises from silence while the leaving
    /// one falls, on the curve the mixer uses, so the two together are never louder than one. The level follows
    /// the clock: a late step on a busy main thread does not stretch the fade. Call after `loadCurrent`, which
    /// stops any fade.
    private func overlap(from old: AVPlayer, leaving: Track?, seconds: Double, hold: Float = 0) {
        fadeIn = seconds
        // A buffer attaches at once inside loadCurrent (volume 1, fadeIn was nil): start it silent here. Always:
        // a prerolled player may already report .playing.
        applyVolume(player, 0, track: current)
        fade = Task { [weak self] in
            for _ in 0..<100 {
                guard !Task.isCancelled, self?.outgoing === old else { return }
                if self?.player.timeControlStatus == .playing { break }
                do { try await Task.sleep(nanoseconds: 20_000_000) } catch { return }
            }
            guard self?.player.timeControlStatus == .playing else { self?.stopFade(); return }
            let began = CACurrentMediaTime()
            var x: Float = 0
            while x < 1 {
                do { try await Task.sleep(nanoseconds: 30_000_000) } catch { return }
                guard let self, self.outgoing === old else { return }
                x = Float(min(1, (CACurrentMediaTime() - began) / seconds))
                self.applyVolume(old, MixCurves.level(x, rising: false, hold: hold), track: leaving)
                self.applyVolume(self.player, MixCurves.level(x, rising: true, hold: hold), track: self.current)
            }
            old.pause()
            self?.outgoing = nil
            self?.fadeIn = nil
        }
    }

    private func planTransition(_ item: AVPlayerItem) {
        let maximum = UserDefaults.standard.double(forKey: "phone.transition")
        // The plain crossfade only reads two quiet ends: energy saving keeps it, heat does not.
        guard maximum >= 0.5, PhonePolicy.canMix, !externalRoute, isPlaying, repeatMode != .one,
              index + 1 < queue.count, let current, !current.isBundled,
              let url = (item.asset as? AVURLAsset)?.url, url.isFileURL else { return }
        let next = queue[index + 1]
        guard !albumJoin(current, next),
              tailEnd == nil, let target = next.fileURL ?? next.videoId.flatMap(OfflineAudio.file) else { return }
        let length = duration
        mixTask = Task { [weak self] in
            let work = Task.detached(priority: .utility) { () -> Double? in
                guard let a = QuietTail.envelope(url, tail: true), let b = QuietTail.envelope(target, tail: false) else { return nil }
                return BeatGrid.overlap(tail: a, head: b, maximum: maximum)
            }
            let seconds = await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
            guard let self, let seconds, !Task.isCancelled, self.player.currentItem === item,
                  self.length.verified, abs(self.duration - length) < 0.15, self.position < length - seconds else { return }
            let point = NSValue(time: CMTime(seconds: length - seconds, preferredTimescale: 600))
            self.transitionPoint = self.player.addBoundaryTimeObserver(forTimes: [point], queue: .main) { [weak self] in
                Task { @MainActor in
                    guard let self, self.isPlaying, !self.externalRoute, PhonePolicy.canMix,
                          self.player.currentItem === item, self.repeatMode != .one, self.pendingSeek == nil,
                          self.index + 1 < self.queue.count, self.queue[self.index + 1] == next,
                          UserDefaults.standard.double(forKey: "phone.transition") >= seconds,
                          FileManager.default.fileExists(atPath: target.path),
                          abs(item.currentTime().seconds - (length - seconds)) < 0.12 else { return }
                    if self.replanAlbum(next) { return }
                    self.cancelTransition()
                    let (old, leaving) = self.promote(by: "crossfade")
                    self.overlap(from: old, leaving: leaving, seconds: seconds)
                }
            }
        }
    }

    private func playSavedClip(_ file: URL, track: Track) {
        resolving = false
        streaming = false
        if file.path.hasPrefix(AheadCache.directory.path) { AheadCache.touch(file) }
        attach(file, track: track, autoplay: isPlaying, startAt: position)
    }

    private func lengthOfCurrent() -> PlayerLength {
        PlayerLength(truth: current?.videoId.flatMap { LengthBook.shared.trusted($0) },
                     listed: current.flatMap { LengthBook.shared.seconds(for: $0) }, isYouTube: current?.videoId != nil)
    }

    /// FIX-lengths: the only writer of the current item's `duration` and end. Lock screen and Live Activity follow.
    private func applyLength(_ item: AVPlayerItem? = nil) {
        let shown = length.shown
        if abs(duration - shown) > 0.01 { duration = shown } // length-apply
        if let item = item ?? player.currentItem, let end = length.end {
            let time = CMTime(seconds: end, preferredTimescale: 600)
            hardEnd = time
            // A prefix keeps its own end (stop(_:atEndOfPrefix:)): the song's is past its data.
            if !onPrefix, tailEnd.map({ $0 >= end }) ?? true { setEnd(time, on: item) }
        }
        publishState()
    }

    /// FIX-lengths: a YouTube song with no number from YouTube yet (an old saved file, a restored queue): ask once.
    /// Offline it keeps the container number, marked unverified: never saved, never counted as a length.
    private func fetchStatedLength(_ track: Track, item: AVPlayerItem) {
        guard let id = track.videoId, !PhonePolicy.offline, dependencies == nil else { return }
        Task { [weak self] in
            guard let found = try? await YTMusic.shared.songs(ids: [id]).first else { return }
            LengthBook.shared.learn([found])
            guard let self, self.player.currentItem === item else { return }
            self.length.truth = LengthBook.shared.trusted(id)
            self.applyLength(item)
            if self.length.overran(self.position), self.isPlaying { self.finishedCurrent() }
        }
    }

    /// The last file end read: the mix without a map ends the song where its sound does.
    private var soundEnd: (path: String, found: QuietTail.SoundEnd)?

    /// One read of a saved file's end per start of a song, for two things: the quiet tail where the next song may
    /// begin, and (F29) the silence a file goes on in after its sound, which shortens the song itself.
    private func checkEnd(_ item: AVPlayerItem, track: Track) {
        guard UIDevice.current.userInterfaceIdiom == .phone,
              UserDefaults.standard.object(forKey: "phone.trimTail") as? Bool != false,
              let url = (item.asset as? AVURLAsset)?.url, url.isFileURL, !track.isBundled else { return }
        // A silence already found and remembered is not looked for again.
        let wantsLength = !PhonePolicy.deferExtras
            && track.videoId.flatMap({ LengthBook.shared.trusted($0) })?.audibleEnd == nil
        var wantsTail = PhonePolicy.canMix && hasNext && repeatMode != .one
        if wantsTail, albumJoin(track, queue[index + 1 < queue.count ? index + 1 : 0]) {
            // Inside an album the silence is part of the record, unless the file itself is clearly inflated.
            wantsTail = (self.length.truth?.shown).flatMap { real in self.length.container.map { $0 > real + 1 } } ?? false
        }
        guard wantsLength || wantsTail else { return }
        #if DEBUG
        endScans += 1
        #endif
        let measured = duration, checksTail = wantsTail
        tailDropped = false
        tailTask = Task { [weak self] in
            let scan = Task.detached(priority: .utility) { QuietTail.scan(url, within: wantsLength ? nil : 12) }
            let read = await withTaskCancellationHandler(operation: { await scan.value }, onCancel: { scan.cancel() })
            guard let read, !Task.isCancelled, let self, self.player.currentItem === item else { return }
            self.soundEnd = (url.path, read)
            // The tail first: the length it is measured against is still the one the scan started with.
            if checksTail, !self.tailDropped, let end = QuietTail.tail(read, duration: measured) { self.moveOn(at: end, item: item) }
            if wantsLength, let end = QuietTail.silence(read) { self.shorten(to: end, item: item, track: track) }
        }
    }

    /// Move on to the next song at the start of the silence; the shown length stays the song's own.
    private func moveOn(at end: Double, item: AVPlayerItem) {
        guard duration > end, position < end, hasNext else { return }
        setEnd(CMTime(seconds: end, preferredTimescale: 600), on: item)
        tailEnd = end
        if started { prepareNext() }
    }

    /// The song ends where the sound does, also for the last song of the queue and inside an album, and that length
    /// is remembered.
    private func shorten(to end: Double, item: AVPlayerItem, track: Track) {
        guard end < duration else { return }
        if let id = track.videoId, LengthBook.shared.noteSilence(id, from: end)?.audibleEnd == end {
            length.truth = LengthBook.shared.trusted(id)
        } else if track.videoId.flatMap({ LengthBook.shared.trusted($0) }) != nil {
            // The silence is within a second of YouTube's own number: that number stays, with its transitions.
            return
        } else {
            // No YouTube number to shorten: this play ends at the silence, nothing is remembered.
            length.truth = SongLength(seconds: end, origin: .legacy)
        }
        Diag.log("length", ["tag": Diag.tag(track.videoId), "path": "file", "rule": "silence", "applied": "\(end)"])
        applyLength(item)
        // A tail at or past the new end says nothing more, and everything that reads it would count too long a song.
        if let tail = tailEnd, tail >= end { tailEnd = nil }
        if position >= end, isPlaying { finishedCurrent() }
    }

    #if DEBUG
    private(set) var endScans = 0
    var debugStep: ((String) -> Void)?
    func testHandOver(next: Track, url: URL, tapped: Bool, arm: () -> Void) async throws -> Bool {
        guard let id = next.videoId else { return false }
        queue = [Song(id: "test-a", title: "A").track, next]
        index = 0
        LengthBook.shared.note(id, 10, .stated)
        buffer(id, playID: id, url: url, duration: 10)
        guard let b = standby?.player, let item = b.currentItem else { return false }
        standbyItemObservation = nil
        standbyPlayerObservation = nil
        if tapped { await Equalizer.shared.prepare(item, song: id)?.value }
        b.isMuted = false
        b.allowsExternalPlayback = true
        b.automaticallyWaitsToMinimizeStalling = false
        b.play()
        for _ in 0..<300 where !(b.rate == 1 && b.currentTime().seconds > 1) {
            try await Task.sleep(for: .milliseconds(20))
        }
        guard b.rate == 1, b.currentTime().seconds > 1 else { b.pause(); return false }
        measureJoint(b, by: "mix")
        arm()
        _ = promote(by: "mix")
        return true
    }

    /// Buffers the coming song as `prepareNext` would: the preroll and the plan follow by themselves.
    func debugBuffer(url: URL, duration: Double) {
        guard index + 1 < queue.count, let id = queue[index + 1].videoId else { return }
        buffer(id, playID: id, url: url, duration: duration)
    }
    var debugStandby: AVPlayer? { standby?.player }
    var debugOnAlbumClock: Bool { albumRun?.renderer != nil }
    var debugAlbumRunning: Bool { albumRun?.songs.count == 2 }
    var debugEntryReady: Bool { albumReady != nil }
    func debugAlbumArrival() { bufferFromFile() }
    var debugPlayer: AVPlayer { player }
    /// The player of the rendered mix, while it is heard.
    var debugBridge: AVPlayer? { bridgePlayer }
    /// The last path step, for a sound test that has to say where a mix stopped.
    var debugLastStep: String { lastStep }
    var debugEndBoundary: Double? { endBoundary?.time.seconds }
    /// A length learned after the song came in, as `fetchStatedLength` does.
    func debugLearnLength(_ seconds: Double) {
        guard let id = current?.videoId, let item = player.currentItem else { return }
        LengthBook.shared.note(id, seconds, .stated)
        length.truth = LengthBook.shared.trusted(id)
        applyLength(item)
    }
    var debugOutgoing: AVPlayer? { outgoing }
    /// The crossfade as its timers start it, without waiting for a song's last seconds.
    func debugRunCrossfade(seconds: Double) {
        cancelTransition()
        let (old, leaving) = promote(by: "crossfade")
        overlap(from: old, leaving: leaving, seconds: seconds)
    }
    var debugTailEnd: Double? { tailEnd }
    /// Tests run without the system's integration, where the check does not start by itself.
    func debugCheckEnd() {
        guard let item = player.currentItem, let track = current else { return }
        checkEnd(item, track: track)
    }
    #endif

    private func itemStatusChanged(_ item: AVPlayerItem, track: Track) {
        let marked = Diag.now()
        defer { Diag.mark("status", since: marked) }
        switch item.status {
        case .readyToPlay:
            if let since = attachedAt {
                attachedAt = nil
                let bytes = item.accessLog()?.events.reduce(Int64(0)) { $0 + max(0, $1.numberOfBytesTransferred) } ?? 0
                Diag.log("ready", ["tag": Diag.tag(track.videoId), "ms": "\(Int((CACurrentMediaTime() - since) * 1000))",
                                   "path": streaming ? "stream" : "file", "bytes": "\(bytes)", "loaded": "\(Int(loadedAhead()))", "eq": "\(item.audioMix != nil)",
                                   "prev": replaced])
            }
            restrictedSkips = 0
            restrictedStarts = []
            triedSlot = nil
            triedVersions = []
            startup?.ready()
            // A prefix is shorter than its song: nothing about lengths or silent ends is read from it.
            if !onPrefix {
                length.container = dependencies?.container?(item) ?? MediaLength.container(item)
                if let id = track.videoId {
                    length.truth = LengthBook.shared.trusted(playingID ?? id) ?? LengthBook.shared.trusted(id)
                    // Always written, so that a report shows where a wrong length came from (F29).
                    Diag.log("length", ["tag": Diag.tag(id), "path": streaming ? "stream" : "file",
                                        "container": "\(length.container ?? 0)", "truth": "\(length.truth?.seconds ?? 0)",
                                        "origin": length.truth.map { "\($0.origin)" } ?? "none",
                                        "listed": "\(length.listed ?? 0)", "shown": "\(length.shown)",
                                        "end": "\(length.end ?? 0)", "verified": "\(length.verified)"])
                }
            }
            applyLength(item)
            if let target = pendingSeek {
                // A previously persisted position may land in the old empty tail.
                seek(to: duration > 0 && target >= duration ? 0 : target)
            }
            startIfReady()
            guard integrated, !onPrefix else { return }
            afterHandover { $0.checkEnd(item, track: track) }
            if track.videoId != nil, length.truth == nil { fetchStatedLength(track, item: item) }
        case .failed:
            streamFailure(track, allowRetry: true)
        default:
            break
        }
    }

    private func report(_ track: Track, _ message: String, login: Bool = false) {
        endTrace(.fail, ["why": message])
        pause(reason: "failure")
        endInstant()
        player.replaceCurrentItem(with: nil)
        pendingSeek = nil
        failure = Failure(id: loadGeneration, track: track, message: message, needsLogin: login)
    }

    #if DEBUG
    /// UI tests only: the card of a song that could not play, without breaking a connection for it.
    func showTestMix(_ summary: MixSummary) { mixNext = summary }
    func showTestWhy(_ why: MixWhy) { mixWhy = why }

    func showTestIssue() {
        guard let current else { return }
        failure = Failure(id: loadGeneration, track: current, message: T("Зв'язок із YouTube перервався."), needsLogin: false)
    }
    #endif

    /// Waits until the stitch is over. If it moved the queue, or anything the person did came first, this does
    /// nothing: `finishedCurrent(_:generation:)` checks generation, item, playing and seek, and handles the sleep
    /// timer and repeat.
    private func deliverIgnoredEnd(_ item: AVPlayerItem, generation: UUID) {
        ignoredEnd?.cancel()
        ignoredEnd = Task { [weak self] in
            for _ in 0..<20 { // up to 5 s, every 0.25 s
                do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
                guard let self, self.loadGeneration == generation, self.player.currentItem === item,
                      self.isPlaying else { return }
                if self.stitching { continue }
                // Moved back by a seek in the meantime: the item is not at its end any more.
                let forced = item.forwardPlaybackEndTime.seconds
                let end = forced.isFinite ? forced : item.duration.seconds // length-ok: the end the player itself reports
                guard end.isFinite, item.currentTime().seconds >= end - 0.5 else { return }
                Diag.log("transition", ["tag": Diag.tag(self.current?.videoId), "kind": "endAfterCancel"])
                self.finishedCurrent(ObjectIdentifier(item), generation: generation)
                return
            }
        }
    }

    private func finishedCurrent() {
        guard let id = loadedItemID else { return }
        finishedCurrent(id, generation: loadGeneration)
    }

    func finishedCurrent(_ id: ObjectIdentifier, generation: UUID) {
        guard generation == loadGeneration, loadedItemID == id, isPlaying, started, pendingSeek == nil else { return }
        songEnded()
    }

    /// The song has played to its end: what comes next.
    private func songEnded() {
        if sleepAfterSong {
            sleepAfterSong = false
            if repeatMode != .one, hasNext { index = index + 1 < queue.count ? index + 1 : 0 }
            pause(reason: "sleepTimer")
            sleepScale = 1
            loadCurrent(autoplay: false)
        } else if repeatMode == .one {
            loadCurrent(autoplay: true, by: "repeat")
        } else if hasNext {
            index = index + 1 < queue.count ? index + 1 : 0
            loadCurrent(autoplay: true, by: "auto")
        } else {
            // End of the queue: stop at the start of the last track, and close the Live Activity.
            loadCurrent(autoplay: false)
            liveActivity.end()
            // Nothing plays on: iOS may suspend the app before the write that waits.
            MusicLibrary.shared.flushStats()
        }
    }

    // MARK: User actions

    /// The playlist the queue was started from, by its id: a transition changed there is kept for that playlist.
    /// nil: any other queue.
    private(set) var queueSource: String?
    /// The songs that playlist started the queue with: what autoplay or the person added later is not its own.
    private var queueSourceIDs: Set<String> = []

    /// The playlist a change of this pair belongs to: only where both songs came with it.
    func source(of first: Track, _ second: Track) -> String? {
        queueSourceIDs.contains(first.id) && queueSourceIDs.contains(second.id) ? queueSource : nil
    }

    func play(_ tracks: [Track], startAt start: Int, from playlist: String? = nil) {
        // A song chosen during a call is its own order to play: nothing is left to go on with afterwards.
        resumeAfterCall = false
        guard tracks.indices.contains(start) else { return }
        radioRequest = UUID()
        restrictedSkips = 0
        restrictedStarts = []
        triedSlot = nil
        triedVersions = []
        resetShuffle()
        // Hidden songs are left out of the queue, so no automatic step can reach them.
        let kept = RussianFilter.shared.queue(tracks, keeping: start)
        queueSource = playlist
        queueSourceIDs = playlist == nil ? [] : Set(kept.tracks.map(\.id))
        queue = kept.tracks
        index = kept.start
        resetAutoplay()
        seedID = tracks[start].videoId
        loadCurrent(autoplay: true)
    }

    private func cancelRadio() {
        if let radioWaitingFor, radioWaitingFor == current?.videoId { return }
        radioTask?.cancel()
        radioRequest = UUID()
    }

    /// Plays a YouTube Music song and then what YouTube Music would play after it (its radio).
    func playRadio(_ song: Song) {
        play([song.track], startAt: 0)
        let first = song.id
        radioTask?.cancel()
        radioWaitingFor = first
        let token = radioRequest
        let pending = UUID()
        radioPending = pending
        radioHurry = false
        publishState()
        radioTask = Task { [weak self] in
            defer {
                if let self, self.radioPending == pending {
                    self.radioPending = nil
                    // A radio that did not come must not leave "Next" lit.
                    self.publishState()
                }
            }
            let asked = ContinuousClock.now
            while let self, !self.radioHurry, ContinuousClock.now - asked < .seconds(self.radioWait) {
                // A short song, or one dragged to its end, needs the next one now.
                if self.duration > 0, self.duration - self.position < 15 { break }
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled { return }
            }
            if self?.radioPending == pending { self?.radioWaitingFor = nil }
            guard let fetch = self?.fetchRadio, !Task.isCancelled, let more = try? await fetch(first) else { return }
            guard let self, self.radioRequest == token, self.current?.videoId == first, self.queue.count == 1 else { return }
            self.queue += RussianFilter.shared.allowed(more)
                .filter { $0.id != first && !$0.isVideo && !PhoneTaste.shared.isHidden($0.id) }.prefix(40).map(\.track)
            self.saveState()
            self.publishState()
            self.prepareNext()
        }
    }

    private func resetAutoplay() {
        autoplayTask?.cancel()
        autoplayTask = nil
        autoplayRun = UUID()
        autoplayRounds = 0
        autoplayFrom = nil
        radioPending = nil
        tasteSeeds = []
    }

    /// When two songs or fewer are left, adds 25 similar ones: from the song the person started with, then from the
    /// one playing now, in turn, so the mix follows where the listening goes. Never with repeat, offline or local files.
    private func extendIfNeeded() {
        guard dependencies == nil, autoplayOn, repeatMode == .off, !PhonePolicy.offline, autoplayTask == nil,
              radioPending == nil, current?.videoId != nil, queue.count - index - 1 <= 2 else { return }
        let seeds = [seedID, current?.videoId].compactMap { $0 } + tasteSeeds
        guard !seeds.isEmpty else { return }
        // By a clip's audio: a clip's radio lists clips, which are left out below.
        let seed = PhoneRelatedStore.radioID(seeds[autoplayRounds % seeds.count])
        autoplayRounds += 1
        // Not `radioRequest`: that one changes with every song, and a song may change while this loads.
        let run = autoplayRun
        autoplayTask = Task { [weak self] in
            let more = (try? await YTMusic.shared.radio(seed)) ?? []
            guard let self, self.autoplayRun == run, !Task.isCancelled else { return }
            self.autoplayTask = nil
            let known = Set(self.queue.compactMap(\.videoId))
            let fresh = RussianFilter.shared.allowed(more)
                .filter { !$0.isVideo && !known.contains($0.id) && !PhoneTaste.shared.isHidden($0.id) }.prefix(25)
            guard !fresh.isEmpty else { return }
            let before = self.queue.count
            if self.autoplayFrom == nil { self.autoplayFrom = before }
            self.queue += fresh.map(\.track)
            // Shuffle keeps a map back to the original order; the new songs stay where they were added.
            if self.order != nil { self.order?.append(contentsOf: before..<self.queue.count) }
            self.saveState()
            self.publishState()
            if before == self.index + 1 { self.prepareNext() } else { self.resolveAhead() }
        }
    }

    /// A long playlist started from its first page: appends the rest once it is loaded, without restarting the song.
    func continueQueue(with full: [Song], after shown: [Song]) {
        // The queue was built without hidden songs (except the tapped one), so the page is compared the same way.
        let shownIDs = shown.filter { $0.id == seedID || !RussianFilter.shared.blocks($0) }.map(\.id)
        guard !shuffled, index < shownIDs.count, queue.count >= shownIDs.count,
              Array(queue.prefix(shownIDs.count).compactMap(\.videoId)) == shownIDs else { return }
        let known = Set(shown.map(\.id))
        let rest = RussianFilter.shared.allowed(full).filter { !$0.isVideo && !known.contains($0.id) }.map(\.track)
        guard !rest.isEmpty else { return }
        queue.insert(contentsOf: rest, at: shownIDs.count)
        if let from = autoplayFrom { autoplayFrom = from + rest.count }
        saveState()
        publishState()
        resolveAhead()
    }

    func playSongs(_ songs: [Song], startAt start: Int, shuffled: Bool = false, tasteSeeds: [String] = [],
                   from playlist: String? = nil) {
        var tracks = songs.map(\.track)
        var startIndex = start
        var permutation: [Int]?
        if shuffled {
            let list = RussianFilter.shared.allowed(songs).map(\.track)
            let mixed = shuffledOrder(list)
            tracks = mixed.map { list[$0] }
            permutation = mixed
            startIndex = 0
        }
        play(tracks, startAt: startIndex, from: playlist)
        // The player's button shows it, and turning it off gives the list's own order back.
        if let permutation, permutation.count > 1, queue.count == permutation.count {
            order = permutation
            self.shuffled = true
            prepareNext()
            saveState()
            publishState()
        }
        self.tasteSeeds = tasteSeeds
    }

    /// The running song counts as heard too, though its record is written only when it ends.
    private var recentPlays: [String] {
        MusicLibrary.shared.plays.suffix(30).map(\.song) + (listen?.song.map { [$0.id] } ?? [])
    }

    /// Which place of the list goes to each place of the queue.
    private func shuffledOrder(_ tracks: [Track]) -> [Int] {
        guard ShuffleSpread.enabled, !tracks.isEmpty else { return Array(tracks.indices).shuffled() }
        let recent = recentPlays
        return ShuffleSpread.order(tracks, first: ShuffleSpread.start(tracks, recent: recent), recent: recent)
    }

    /// The "Play" button of a whole list: starts with the first song the filter allows.
    func playAll(_ songs: [Song], shuffled: Bool = false, tasteSeeds: [String] = [], from playlist: String? = nil) {
        let allowed = RussianFilter.shared.allowed(songs)
        if allowed.isEmpty, !songs.isEmpty { showNotice(T("Усі пісні тут приховані фільтром.")); return }
        playSongs(allowed, startAt: 0, shuffled: shuffled, tasteSeeds: tasteSeeds, from: playlist)
    }

    /// After a filter change: the hidden songs that were still to come leave the queue.
    func applyContentFilter() {
        let upcoming = queue.indices.filter { $0 > index && RussianFilter.shared.blocks(queue[$0]) }
        if !upcoming.isEmpty { remove(at: IndexSet(upcoming)) }
    }

    func togglePlayPause() {
        isPlaying ? pause() : resume()
    }

    func resume() {
        cancelCollection()
        guard current != nil, !isPlaying else { return }
        MixModels.prewarmIfIdle(playing: true)
        if selectionID != nil {
            loadCurrent(autoplay: true, by: "resume")
            return
        }
        if player.currentItem == nil || player.currentItem?.status == .failed || failure != nil {
            // A paused run goes on in the same listen.
            let held = albumPaused != nil && albumPaused == current?.id && failure == nil
            albumPaused = nil
            loadCurrent(autoplay: true, startAt: position, retry: held, fresh: !held, by: "resume")
            return
        }
        if unheard { beginTrace("resume") }
        isPlaying = true
        holdAwake()
        monitorProgress()
        // Paused at the end of a prefix, or before the next file came: wait for it, do not play the end again.
        if instant?.ranOut == true { resolving = true; watchInstant() }
        startIfReady()
        // A pause took the watch down: a start that fails again must not hang either.
        if let track = current { startRetried = false; watchStart(track) }
        refreshClock()
        publishState()
        advanceInstant()
    }

    func pause() { pause(reason: "user") }

    /// The reason goes into the diagnostics report, so that an unexpected pause can be explained.
    func pause(reason: String) {
        dropoutItem = nil
        if let run = albumRun {
            position = run.renderer?.position ?? position
            albumPaused = current?.id
            endAlbum()
        }
        cancelCollection()
        alternativeTask?.cancel()
        alternativeTask = nil
        ignoredEnd?.cancel()
        ignoredEnd = nil
        endMixing()
        if isPlaying {
            Diag.log("pause", ["reason": reason, "started": "\(started)", "resolving": "\(resolving)"])
        }
        if trace != nil {
            endTrace(.stopped, ["why": reason])
            unheard = true
        }
        letSleep()
        session.reset()
        // Pause can reach the main actor after the audio boundary but before promotion.
        let crossed = seamHost.map { CMClockGetTime(CMClockGetHostTimeClock()) >= $0 } ?? false
        let joinedPosition = crossed ? seamPlayer?.currentTime().seconds : nil
        cancelSeam()
        started = false
        waitingForSession = false
        if reason != "interruption" { resumeAfterCall = false }
        cancelRadio()
        stopFade(keepCurve: true)
        cancelTransition()
        clearPreloading()
        aheadTask?.cancel()
        AheadCache.shared.cancel()
        loadTask?.cancel()
        loadTask = nil
        startup?.cancel()
        startup = nil
        monitor?.cancel()
        startWatch?.cancel()
        startWatch = nil
        if resolving { loadToken = nil; resolving = false }
        touchSounding("pause") { player.pause() }
        // A prefix keeps it off: its joins are timed on the host clock.
        if instant == nil { touchSounding("waits") { player.automaticallyWaitsToMinimizeStalling = true } }
        lastLoadBy = ""
        if let seconds = player.currentItem?.currentTime().seconds, seconds.isFinite, pendingSeek == nil {
            position = max(0, seconds)
        }
        // Paused music may be left like that until iOS ends the app: what was heard is written now.
        if let joinedPosition, joinedPosition.isFinite { position = max(position, joinedPosition) }
        saveListen()
        isPlaying = false
        isBuffering = false
        if crossed { advanceInstant() }
        publishState()
        saveState()
        if integrated, dependencies == nil { MixModels.prewarmIfIdle(playing: false) }
    }

    func next() {
        guard hasNext else {
            if radioPending != nil { radioHurry = true }
            advanceAfterAutoplay()
            return
        }
        Diag.log("skip", ["by": "user", "tag": Diag.tag(current?.videoId)])
        #if DEBUG
        SoundTrace.shared.mark("gesture")
        #endif
        let wasPlaying = isPlaying
        let coming = index + 1 < queue.count ? index + 1 : 0
        if wasPlaying { quietNow(for: queue[coming]) }
        resumeAfterCall = false
        index = coming
        loadCurrent(autoplay: wasPlaying, by: "next")
    }

    /// "Next" on the last song while the similar ones are still loading: waits for them (at most 6 s).
    private func advanceAfterAutoplay() {
        guard autoplayEligible || radioPending != nil, !waitingForMore else { return }
        extendIfNeeded()
        let generation = loadGeneration
        waitingForMore = true
        Task { [weak self] in
            for _ in 0..<60 {
                guard let self, self.autoplayTask != nil || self.radioPending != nil else { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            guard let self else { return }
            self.waitingForMore = false
            guard self.loadGeneration == generation else { return }
            if self.hasNext { self.next() } else { self.showNotice(T("Схожих пісень не знайдено.")) }
        }
    }

    /// The previous song itself, without the "more than 3 s in: start over" rule of the button (cover swipe).
    func previousTrack() {
        if index > 0 { show(index - 1) }
        else if wraps, queue.count > 1 { show(queue.count - 1) }
    }

    /// Moves to another song of the queue and keeps playing or staying paused.
    func show(_ i: Int) {
        guard let wasPlaying = select(i) else { return }
        load(selected: i, wasPlaying: wasPlaying)
    }

    private(set) var selectionID: UUID?

    /// The first half of `show`: the song changes on screen, nothing is loaded yet. Says whether music was playing.
    func select(_ i: Int) -> Bool? {
        cancelCollection()
        guard queue.indices.contains(i), i != index else { return nil }
        #if DEBUG
        SoundTrace.shared.mark("gesture")
        #endif
        let wasPlaying = isPlaying
        if wasPlaying { quietNow(for: queue[i]) }
        resumeAfterCall = false
        loadGeneration = UUID()
        selectionID = loadGeneration
        index = i
        return wasPlaying
    }

    /// The song being left goes silent at the gesture, before any animation frame: what is heard next is the new
    /// song or nothing, never more of the old one.
    /// The chosen song, when it waits ready, sounds in the same moment: its screens are drawn and it takes over the
    /// queue only after that.
    private func quietNow(for coming: Track? = nil) {
        let old = player
        dropEarly()
        // Silent before anything is torn down: that takes 0.1 s, and the old song was heard through it. A pause,
        // as the teardown sets volumes back. Where the coming song starts at once, the old one is muted and runs on
        // until that one is under way: with nothing playing the output stops, and a start from there is slower
        // (StartLatencyTests: 0.28 s against 0.25).
        old.volume = 0
        if let coming, soundEarly(coming) { hold(old) } else { old.pause() }
        if seamTask != nil { cancelSeam() }
        albumRun?.renderer?.pause()
        cancelTransition()
        stopFade()
        old.volume = 0
        if holding !== old { old.pause() }
    }

    /// The song just left, muted and still running so that the output does not stop before `early` is heard.
    private var holding: AVPlayer?
    private var holdTask: Task<Void, Never>?

    private func hold(_ old: AVPlayer) {
        guard old.rate != 0, let early else { old.pause(); return }
        old.isMuted = true
        holding = old
        holdTask = Task { [weak self, weak early] in
            // Half a second at most: nothing of it is heard, but it costs its decoding.
            for _ in 0..<25 {
                do { try await Task.sleep(nanoseconds: 20_000_000) } catch { return }
                guard let early, early.currentTime().seconds < 0.05 else { break }
            }
            guard !Task.isCancelled else { return }
            self?.endHold()
        }
    }

    private func endHold() {
        holdTask?.cancel()
        holdTask = nil
        guard let old = holding else { return }
        holding = nil
        old.pause()
        old.isMuted = false
        // Its place was taken meanwhile: its item goes too, as `attach` does with a player it replaces.
        if old !== player { old.replaceCurrentItem(with: nil) }
    }

    /// The waiting player of a song just chosen, already told to play; `attach` takes it over a moment later.
    private weak var early: AVPlayer?

    private func soundEarly(_ track: Track) -> Bool {
        guard dependencies == nil, fastStart, !externalRoute, !onPrefix, !stitching, seamTask == nil, albumRun == nil,
              !integrated || session.active,
              let id = track.videoId, let entry = standby, entry.id == id, primedStandby === entry.player,
              entry.player.status == .readyToPlay, entry.player.rate == 0,
              let item = entry.player.currentItem, item.status == .readyToPlay, item.currentTime().seconds < 0.05,
              !integrated || Equalizer.shared.settled(on: item, song: id) else { return false }
        entry.player.allowsExternalPlayback = true
        entry.player.isMuted = false
        applyVolume(entry.player, 1, track: track)
        // Its sound is here: weighing up the buffer first only delays it. `waitAgainIfStalled` puts the wait back.
        if entry.player.automaticallyWaitsToMinimizeStalling { entry.player.automaticallyWaitsToMinimizeStalling = false }
        entry.player.playImmediately(atRate: 1)
        early = entry.player
        step("early")
        return true
    }

    /// Another song was chosen, or a pause came, before the queue got to it.
    private func dropEarly() {
        endHold()
        guard let early else { return }
        self.early = nil
        early.pause()
        early.isMuted = true
        early.automaticallyWaitsToMinimizeStalling = true
        early.currentItem?.seek(to: .zero, completionHandler: nil)
    }

    /// The second half: loads the selected song, unless another one was picked meanwhile.
    func load(selected i: Int, wasPlaying: Bool) {
        guard index == i else { return }
        loadCurrent(autoplay: wasPlaying && isPlaying)
        if isPlaying { resolveAhead() }
    }

    /// The mix panel's «Вимкнути повтор»: repeating one song leaves nothing to mix into.
    func repeatOff() {
        guard repeatMode != .off else { return }
        repeatMode = .off
        prepareNext()
        if integrated { UserDefaults.standard.set(repeatMode.rawValue, forKey: "repeatMode") }
        publishState()
    }

    func cycleRepeat() {
        repeatMode = RepeatMode(rawValue: (repeatMode.rawValue + 1) % 3) ?? .off
        prepareNext()
        if integrated { UserDefaults.standard.set(repeatMode.rawValue, forKey: "repeatMode") }
        publishState()
    }

    func previous() {
        if position > 3 || (index == 0 && !(wraps && queue.count > 1)) {
            seek(to: 0)
            return
        }
        let wasPlaying = isPlaying
        if wasPlaying { quietNow() }
        index = index == 0 ? queue.count - 1 : index - 1
        loadCurrent(autoplay: wasPlaying)
    }

    func seek(to seconds: Double) {
        guard seconds.isFinite else { return }
        cancelSeam()
        startup?.cancel()
        startup = nil
        stopFade()
        let target = max(0, duration > 0 ? min(seconds, duration) : seconds)
        if albumRun != nil {
            // A new run from that place; at the very end there is nothing left for one to play.
            if duration > 0, target >= duration - 0.5 { albumSkipped = current?.id }
            position = target
            loadCurrent(autoplay: isPlaying, startAt: target, retry: true, fresh: false, by: "album")
            return
        }
        if let state = instant, !state.whole {
            if target > state.playable - 0.3 {
                // Beyond the part that is here: wait for the next file at that place.
                position = target
                pendingSeek = nil
                seekToken = UUID()
                started = false
                lastLoadBy = ""
                player.pause()
                cancelTransition()
                instant?.ranOut = true
                instant?.ranOutAt = nil // the person's own seek is not a stop
                instantPace?.setPosition(target)
                instantPace?.hurry()
                resolving = isPlaying // resume() sets it again
                isBuffering = isPlaying
                saveState()
                publishState()
                if state.failed { abandonInstant("restFailed"); return }
                if isPlaying { watchInstant() }
                advanceInstant()
                return
            }
            if state.ranOut {
                // Back inside the part that is here.
                instant?.ranOut = false
                instant?.ranOutAt = nil
                instantWatch?.cancel()
                instantWatch = nil
                resolving = false
            }
        }
        step("seek", String(format: "%.1f", target))
        position = target
        trace?.from = target
        pendingSeek = target
        let generation = loadGeneration
        let token = UUID()
        started = false
        lastLoadBy = ""
        touchSounding("seekPause") { player.pause() }
        cancelTransition()
        // A song that came in by a mix still carries its fade-in: scrubbing back must not play it silent.
        if let item = player.currentItem { Equalizer.shared.tap(for: item)?.mix.arm(nil) }
        seekToken = token
        // Seeking into the silent tail plays it: the early stop would otherwise swallow the seek.
        if let end = tailEnd, target >= end {
            tailEnd = nil
            clearEndBoundary()
            if let item = player.currentItem { touchSounding("seekEnd") { item.forwardPlaybackEndTime = hardEnd } }
        }
        if let item = player.currentItem, item.status == .readyToPlay {
            monitorProgress()
            touchSounding("seek") {
                player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                            toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] completed in
                    Task { @MainActor in
                        guard let self, self.player.currentItem === item else { return }
                        self.seekFinished(completed, seek: token, generation: generation)
                    }
                }
            }
        }
        refreshClock()
        saveState()
        publishNow()
    }

    func seekFinished(_ completed: Bool, seek: UUID, generation: UUID) {
        guard generation == loadGeneration, seek == seekToken, pendingSeek != nil else { return }
        pendingSeek = nil
        if !completed { pause(); return }
        if player.currentTime().seconds.isFinite { position = max(0, player.currentTime().seconds) }
        startIfReady()
        refreshClock()
        saveState()
        publishState()
        advanceInstant()
    }

    /// Skip button on the error alert.
    func skipFailed() {
        failure = nil
        if hasNext {
            index = index + 1 < queue.count ? index + 1 : 0
            loadCurrent(autoplay: true, by: "next")
        } else {
            player.replaceCurrentItem(with: nil)
            position = 0
            saveState()
            publishState()
            liveActivity.end()
        }
    }

    func stopAfterSong() {
        setSleepTimer(0)
        sleepAfterSong = true
        // An early transition to the next song must not be planned any more.
        prepareNext()
    }

    func setSleepTimer(_ minutes: Int) {
        sleepTask?.cancel()
        restoreSleepVolume()
        if sleepAfterSong {
            sleepAfterSong = false
            prepareNext()
        }
        sleepMinutes = min(1440, max(0, minutes))
        guard sleepMinutes > 0 else { return }
        let end = Date().addingTimeInterval(Double(sleepMinutes) * 60)
        sleepTask = Task { [weak self] in
            while !Task.isCancelled {
                let remaining = end.timeIntervalSinceNow
                if self?.sleepStep(remaining: remaining) != false { return }
                // Once a second through the fade, otherwise once a minute.
                let lead = remaining - SleepFade.timer
                let pause = lead > 0 ? min(60, lead) : min(1, remaining)
                do { try await Task.sleep(nanoseconds: UInt64(pause * 1e9)) } catch { return }
            }
        }
    }

    /// One wake of the timer; true once it has ended.
    @discardableResult
    func sleepStep(remaining: Double) -> Bool {
        if remaining <= 0 {
            sleepMinutes = 0
            pause(reason: "sleepTimer")
            // The next Play is at full volume.
            setSleepScale(1)
            return true
        }
        sleepMinutes = Int(ceil(remaining / 60))
        setSleepScale(SleepFade.enabled ? SleepFade.scale(remaining: remaining, window: SleepFade.timer) : 1)
        return false
    }

    /// A timer called off in the middle of its fade: the volume comes back in 0.3 s.
    private func restoreSleepVolume() {
        volumeReturn?.cancel()
        let from = sleepScale
        guard from < 1 else { return }
        guard isPlaying else { return setSleepScale(1) }
        volumeReturn = Task { [weak self] in
            for step in 1...6 {
                do { try await Task.sleep(nanoseconds: 50_000_000) } catch { return }
                self?.setSleepScale(from + (1 - from) * Float(step) / 6)
            }
        }
    }

    private func resetShuffle() { shuffled = false; order = nil }

    func toggleShuffle() {
        guard queue.count > 1 else { return }
        let old = queue
        if let order, order.count == queue.count {
            index = order[index]
            for (i, original) in order.enumerated() { queue[original] = old[i] }
            resetShuffle()
        } else {
            let permutation = ShuffleSpread.enabled && queue.indices.contains(index)
                ? ShuffleSpread.order(queue, first: index, recent: recentPlays)
                : [index] + queue.indices.filter { $0 != index }.shuffled()
            queue = permutation.map { old[$0] }
            order = permutation
            index = 0
            shuffled = true
        }
        autoplayFrom = nil
        prepareNext()
        saveState()
        publishState()
    }

    func leaveProfile() {
        PlaybackDiagnostics.shared.enabled = false
        Equalizer.shared.flush()
        Equalizer.shared.bind(nil, song: nil)
        pause()
        endInstant()
        finishListening()
        MusicLibrary.shared.tasteLog.flush()
        MusicLibrary.shared.flushStats()
        radioTask?.cancel()
        radioRequest = UUID()
        clearPreloading()
        aheadTask?.cancel()
        resetShuffle()
        resetAutoplay()
        seedID = nil
        setSleepTimer(0)
        resumeAfterCall = false
        loadToken = nil
        cancelCollection()
        selectionID = nil
        loadGeneration = UUID()
        pendingSeek = nil
        waitingForEQ = false
        officialTrack = nil
        seekToken = UUID()
        endAlbum()
        player.replaceCurrentItem(with: nil)
        queueSource = nil
        queueSourceIDs = []
        queue = []
        index = 0
        position = 0
        length = PlayerLength(isYouTube: false)
        duration = 0 // length-apply
        failure = nil
        publishState()
    }

    func enterProfile() { restoreState(); publishState() }

    /// Looks for another YouTube version of a song that asked for a sign-in, and plays the first match.
    /// The current song needs a sign-in: play its other version, or move on with a quiet line about it.
    private func replaceRestricted(_ track: Track) {
        isBuffering = isPlaying
        if triedSlot != index { triedSlot = index; triedVersions = [] }
        if let id = track.videoId { triedVersions.insert(id) }
        if Self.tooManyRestricted(&restrictedStarts, now: Date()) { stopRestricted(); return }
        guard Self.mayReplace(tried: triedVersions.count) else { skipRestricted(); return }
        let generation = loadGeneration
        let alternative = dependencies?.alternative
        let isTest = dependencies != nil
        let tried = triedVersions
        alternativeTask?.cancel()
        alternativeTask = Task { [weak self] in
            if !isTest, let id = track.videoId { await AlternativeFinder.shared.noteRestricted(id) }
            var found: Song?
            if let alternative { found = await alternative(track) }
            else { found = isTest ? nil : await AlternativeFinder.shared.find(track, excluding: tried) }
            // Never a version already tried here, whoever offered it.
            if let candidate = found, tried.contains(candidate.id) { found = nil }
            guard !Task.isCancelled, let self, self.isPlaying, self.loadGeneration == generation,
                  self.current?.id == track.id else { return }
            Diag.log("substitute", ["tag": Diag.tag(track.videoId), "found": "\(found != nil)", "tried": "\(tried.count)"])
            if let found {
                self.playAlternative(found, for: track)
                self.showNotice(T("Грає інша версія цієї пісні"))
            } else {
                self.skipRestricted()
            }
        }
    }

    private func skipRestricted() {
        showNotice(T("Ця пісня відкривається лише після входу в YouTube, іншої версії немає. Грає наступна."))
        restrictedSkips += 1
        guard isPlaying, hasNext, restrictedSkips < 5 else {
            pause()
            isBuffering = false
            publishState()
            return
        }
        triedSlot = nil
        triedVersions = []
        index = index + 1 < queue.count ? index + 1 : 0
        loadCurrent(autoplay: true, by: "next")
    }

    /// Too many songs in a row needed a sign-in: stop instead of going round the queue.
    private func stopRestricted() {
        Diag.log("substitute", ["stopped": "\(restrictedStarts.count)"])
        pause(reason: "restricted")
        isBuffering = false
        restrictedStarts = []
        showNotice(T("Кілька пісень поспіль YouTube віддає лише після входу. Відтворення зупинено."))
        publishState()
    }

    /// A quiet line above the mini player for a few seconds.
    private func showNotice(_ text: String) {
        notice = text
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if self?.notice == text { self?.notice = nil }
        }
    }

    func playAlternative(_ song: Song, for track: Track) {
        guard current?.id == track.id else { return }
        queue[index] = song.track
        // Another version of the same song is still the same start, timed from the tap.
        let waited = trace
        trace = nil
        loadCurrent(autoplay: true, by: waited?.by ?? "tap")
        if let waited { trace?.began = waited.began }
    }

    // MARK: Queue editing

    func jump(to i: Int) {
        guard queue.indices.contains(i) else { return }
        index = i
        triedSlot = nil
        triedVersions = []
        loadCurrent(autoplay: true)
        if isPlaying { resolveAhead() }
    }

    func playNext(_ track: Track) {
        if queue.isEmpty { play([track], startAt: 0); return }
        resetShuffle()
        if let from = autoplayFrom, from > index { autoplayFrom = from + 1 }
        queue.insert(track, at: index + 1)
        prepareNext()
        saveState()
        publishState()
    }

    /// A whole album or playlist after the current song.
    func playNext(_ all: [Track]) {
        let tracks = RussianFilter.shared.queue(all, keeping: nil).tracks
        guard !tracks.isEmpty else { return }
        if queue.isEmpty { play(tracks, startAt: 0); return }
        resetShuffle()
        if let from = autoplayFrom, from > index { autoplayFrom = from + tracks.count }
        queue.insert(contentsOf: tracks, at: index + 1)
        prepareNext()
        saveState()
        publishState()
    }

    func enqueue(_ all: [Track]) {
        let tracks = RussianFilter.shared.queue(all, keeping: nil).tracks
        guard !tracks.isEmpty else { return }
        if queue.isEmpty { play(tracks, startAt: 0); return }
        resetShuffle()
        let first = queue.count
        queue.append(contentsOf: tracks)
        if index + 1 == first { prepareNext() }
        if isPlaying { resolveAhead() }
        saveState()
        publishState()
    }

    func enqueue(_ track: Track) {
        if queue.isEmpty { queue = [track]; index = 0; loadCurrent(autoplay: false); return }
        resetShuffle()
        queue.append(track)
        if index + 2 == queue.count { prepareNext() }
        if isPlaying { resolveAhead() }
        saveState()
        publishState()
    }

    /// Removes rows other than the current one (the queue view does not offer deleting the playing track).
    func remove(at offsets: IndexSet) {
        resetShuffle()
        let removable = offsets.filter { $0 != index }
        let before = removable.filter { $0 < index }.count
        if let from = autoplayFrom { autoplayFrom = from - removable.filter { $0 < from }.count }
        queue.remove(atOffsets: IndexSet(removable))
        index -= before
        prepareNext()
        saveState()
        publishState()
    }

    /// Puts back a song that was just swiped out of the queue.
    func restore(_ track: Track, at position: Int) {
        guard !queue.isEmpty else { return }
        resetShuffle()
        let place = min(max(0, position), queue.count)
        queue.insert(track, at: place)
        if place <= index { index += 1 }
        if let from = autoplayFrom, place < from { autoplayFrom = from + 1 }
        prepareNext()
        saveState()
        publishState()
    }

    func move(from offsets: IndexSet, to destination: Int) {
        resetShuffle()
        // One song moved by hand: the «Автоплей» line stays, and the song joins the side it lands on.
        if let from = autoplayFrom, offsets.count == 1, let source = offsets.first {
            autoplayFrom = QueueReorder.boundary(from, source: source,
                                                 target: destination > source ? destination - 1 : destination)
        } else {
            autoplayFrom = nil
        }
        let currentID = current?.id
        let currentIndex = index
        var order = Array(queue.indices)
        order.move(fromOffsets: offsets, toOffset: destination)
        let old = queue
        queue = order.map { old[$0] }
        index = order.firstIndex(of: currentIndex) ?? 0
        assert(current?.id == currentID)
        prepareNext()
        saveState()
        publishState()
    }

    /// Called when a track is deleted from the library.
    func forget(_ track: Track) {
        if current?.id == track.id {
            endAlbum()
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
        resetShuffle()
        let wasCurrent = current?.id == track.id
        autoplayFrom = nil
        let before = queue[..<min(index, queue.count)].filter { $0.id == track.id }.count
        queue.removeAll { $0.id == track.id }
        index = max(0, index - before)
        if index >= queue.count { index = max(0, queue.count - 1) }
        if wasCurrent {
            loadCurrent(autoplay: false)
        } else {
            prepareNext()
            saveState()
            publishState()
        }
    }

    // MARK: Lock screen, Control Center, Dynamic Island

    /// Tells the system Now Playing (lock screen, Control Center, AirPods, CarPlay) and the Live Activity what is
    /// playing. Called on track changes, play/pause, seeks and queue edits only, never per second.
    /// One song start asks four to six times; each write is a message to another process, so they are made once,
    /// on the next turn of the main queue.
    func publishState() {
        guard integrated else { return }
        publishing.request { [weak self] in self?.publishNow() }
    }

    /// At once: for a seek, whose new place the lock screen must not miss.
    private func publishNow() {
        let marked = Diag.now()
        defer { Diag.mark("publish", since: marked) }
        guard integrated else { return }
        let sounding = albumRun.map { $0.renderer != nil } ?? (player.timeControlStatus == .playing)
        let advancing = isPlaying && !isBuffering && pendingSeek == nil && sounding
        nowPlaying.update(track: current, isPlaying: advancing, position: position, duration: duration,
                          index: index, count: queue.count, hasNext: canAdvance)
        if UIDevice.current.userInterfaceIdiom != .phone {
            liveActivity.update(track: current, isPlaying: advancing, position: position, duration: duration, hasNext: canAdvance)
        }
    }

    // MARK: Saving and restoring the queue

    private struct SavedState: Codable {
        var trackIDs: [String]
        var index: Int
        var position: Double
        /// YouTube Music songs in the queue (they are not in the device library).
        var remote: [Track]?
        var revision: UUID?
        var source: String?
        var sourceIDs: [String]?
    }

    private var revision = UUID()
    private let publishing = OncePerTurn()
    /// What the player was doing when the last load began, for the "ready" line.
    private var replaced = "none"
    private struct Bookmark: Codable {
        let revision: UUID
        let index: Int
        let position: Double
    }

    /// Queue or position writes that failed since launch. For tests and diagnostics; never shown as text.
    private(set) var stateWriteFailures = 0

    func saveState() {
        lastSaved = Date()
        guard Resume.enabled, stateWritable, !privateQueue, !PhonePolicy.offline, let file = writeDestination else { return }
        let changed = queueDirty
        queueDirty = false
        if changed { revision = UUID() }
        let mark = Bookmark(revision: revision, index: index, position: position)
        let tracks = changed ? queue : []
        let source = queueSource, sourceIDs = queueSourceIDs
        writer.async { [weak self] in
            if changed {
                let snapshot = SavedState(trackIDs: tracks.map(\.id), index: mark.index, position: mark.position,
                                          remote: tracks.filter(\.isRemote), revision: mark.revision,
                                          source: source, sourceIDs: source == nil ? nil : Array(sourceIDs))
                guard let data = try? JSONEncoder().encode(snapshot),
                      (try? Storage.write(data, to: file)) != nil else {
                    // Keep the queue dirty: the next save writes it again instead of a bookmark whose
                    // revision matches nothing on disk.
                    Task { @MainActor in
                        self?.queueDirty = true
                        self?.stateWriteFailures += 1
                    }
                    return
                }
            }
            if let data = try? JSONEncoder().encode(mark),
               (try? Storage.write(data, to: file.appendingPathExtension("position"))) == nil {
                Task { @MainActor in self?.stateWriteFailures += 1 }
            }
        }
    }

    /// The process may end right after this: the queue's file has to be on disk by then.
    func waitForSavedState() { writer.sync {} }

    /// Brings back the last queue and position, paused. Playback starts only when the user presses Play.
    private func restoreState() {
        stateWritable = true
        recoveringFrom = nil
        guard !PhonePolicy.offline, let original = stateFile else { return }
        writer.sync {}
        // Switched off: nothing comes back, and nothing is left on disk.
        guard Resume.enabled else { return forgetSavedState() }
        var state: SavedState
        let recovered = original.appendingPathExtension("recovered")
        let file: URL
        do {
            if let saved = try Storage.read(SavedState.self, from: recovered) {
                recoveringFrom = original
                file = recovered
                state = saved
            } else {
                file = original
                do {
                    guard let saved = try Storage.read(SavedState.self, from: original) else { return }
                    state = saved
                } catch is DecodingError {
                    recoveringFrom = original
                    queueDirty = true
                    return
                }
            }
        } catch {
            stateWritable = false
            return
        }
        if let data = try? Data(contentsOf: file.appendingPathExtension("position")),
           let mark = try? JSONDecoder().decode(Bookmark.self, from: data), mark.revision == state.revision {
            state.index = mark.index
            state.position = mark.position
        }
        let byID = Dictionary((state.remote ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var restored: [Track] = []
        var newIndex = 0
        for (i, id) in state.trackIDs.enumerated() {
            guard let track = library.track(id: id) ?? byID[id] else { continue }
            if i == state.index { newIndex = restored.count }
            restored.append(track)
        }
        guard !restored.isEmpty else { return }
        let sameTrack = state.trackIDs.indices.contains(state.index) && restored[newIndex].id == state.trackIDs[state.index]
        queueSource = state.source
        queueSourceIDs = Set(state.sourceIDs ?? [])
        queue = restored
        index = newIndex
        length = lengthOfCurrent()
        duration = length.shown // length-apply
        position = sameTrack ? max(0, state.position) : 0
        let point = Resume.point(index: index, count: queue.count, position: position, length: duration)
        if point.index != index {
            index = point.index
            length = lengthOfCurrent()
            duration = length.shown // length-apply
        }
        position = point.position
    }

    /// Removes the remembered queue and position from disk.
    func forgetSavedState() {
        guard let file = stateFile else { return }
        stateWritable = true
        recoveringFrom = nil
        writer.async {
            let recovered = file.appendingPathExtension("recovered")
            try? FileManager.default.removeItem(at: recovered)
            try? FileManager.default.removeItem(at: recovered.appendingPathExtension("position"))
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.removeItem(at: file.appendingPathExtension("position"))
        }
        queueDirty = true
    }
}

/// «Continue where I left off» (0.7.3, N3).
enum Resume {
    static let key = "phone.resume"
    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// A song that was within 5 s of its end is done: the next one from its start.
    static func point(index: Int, count: Int, position: Double, length: Double) -> (index: Int, position: Double) {
        guard length > 5, position > length - 5 else { return (index, position) }
        return (index + 1 < count ? index + 1 : index, 0)
    }
}
