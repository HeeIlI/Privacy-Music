import Foundation

/// What Home shows. It is shown from the saved copy at once and is never replaced while the person looks at it:
/// a fresh set is prepared in the background and applied on the next visit, on pull-to-refresh or on "Update".
@MainActor
final class HomeFeed: ObservableObject {
    static let shared = HomeFeed()

    /// What the quick picks are ranked from. Remembered, so that a new set of mixes can be ranked at once.
    struct Inputs {
        var artists: [TasteArtist] = []
        var rotation = 0
        var history: [Song] = []
        var frequent: [Song] = []
        var liked: [Song] = []
        var pins: [Song] = []
        var hidden: Set<String> = []
        var likedAt: [String: Int64] = [:]
        var plays: [PlayRecord] = []
        var songs: [String: Song] = [:]
    }

    @Published private(set) var mixes: [TasteMix] = []
    @Published private(set) var picks: [Song] = []
    @Published private(set) var discoveries: [Song] = []
    @Published private(set) var freshReady = false
    private var pending: [TasteMix]?
    private(set) var savedAt: Date?
    private var profile = ""
    private var inputs = Inputs()
    private var computedAt: Date?
    /// How many times the person asked for other quick picks.
    private(set) var pickRound = 0
    /// What the quick picks showed lately, so that they do not keep coming back.
    private var memory = PicksMemory()
    private var lastNoted: [String] = []

    /// Six hours: Home does not hit the network on every launch.
    static let lifetime: TimeInterval = 6 * 3600
    /// The quick picks stay where they are for an hour and a half: with what was shown remembered, ranking
    /// again means another set.
    static let picksLifetime: TimeInterval = 90 * 60

    func load(profile: String) {
        guard profile != self.profile || mixes.isEmpty else { return }
        let switched = profile != self.profile
        clear()
        if switched { inputs = Inputs(); pickRound = 0; held = false }
        self.profile = profile
        memory = PicksMemory.load(profile: profile)
        if switched { lastNoted = [] }
        let saved = HomeSnapshot.loadWithDate(profile: profile)
        mixes = saved?.mixes ?? []
        savedAt = saved?.date
        if !switched { rank() }
    }

    /// The person chose other artists or went offline: the old set does not belong on screen any more.
    func clear() {
        ranking += 1
        deferred = nil
        mixes = []
        picks = []
        discoveries = []
        pending = nil
        savedAt = nil
        computedAt = nil
        freshReady = false
    }

    var stale: Bool { isStale(now: Date()) }

    func isStale(now: Date) -> Bool {
        mixes.isEmpty || savedAt.map { now.timeIntervalSince($0) > Self.lifetime } ?? true
    }

    /// Ranks only when there is nothing yet, after `picksLifetime`, or when the person asks (`force`).
    func recompute(_ inputs: Inputs, force: Bool = false) {
        self.inputs = inputs
        guard force || picks.isEmpty || computedAt.map({ Date().timeIntervalSince($0) >= Self.picksLifetime }) ?? true else { return }
        rank()
    }

    /// The content filter changed: rank the same data again.
    func refilter() { if !mixes.isEmpty || !picks.isEmpty { rank() } }

    /// "Update" next to the quick picks: the same data, another order among equals.
    func refreshPicks(_ inputs: Inputs) {
        self.inputs = inputs
        pickRound += 1
        rank()
    }

    /// The quick picks the person actually saw. Never ranks: what is on screen stays.
    func noteShown(_ songs: [Song]) {
        let ids = songs.map(\.id)
        guard !ids.isEmpty, ids != lastNoted else { return }
        lastNoted = ids
        let aliases = TasteEngine.aliases(songs: songs + inputs.liked, seeds: inputs.artists)
        memory.note(ids, artists: songs.compactMap { TasteEngine.key(of: $0, aliases: aliases) },
                    at: Int64(Date().timeIntervalSince1970 * 1000))
        memory.save(profile: profile)
    }

    /// Keeps the latest listening data without moving anything on screen. Ranks only while there are no picks.
    func remember(_ inputs: Inputs, owner: String? = nil) {
        guard owner == nil || owner == profile else { return }
        self.inputs = inputs
        if picks.isEmpty { rank() }
    }

    /// A finished background fetch. Applied at once only when nothing is on screen yet.
    func offer(_ fresh: [TasteMix], visible: Bool) async {
        guard !fresh.isEmpty else { return }
        let owner = profile
        HomeSnapshot.save(fresh, profile: owner)
        await CoverWarmup.warm(fresh.flatMap { mix -> [String?] in
            [YTParser.resize(mix.artist.thumbnail, 280), YTParser.resize(mix.songs.first?.thumbnail, 420)]
                + mix.songs.prefix(4).map { YTParser.resize($0.thumbnail, 240) }
        })
        guard !Task.isCancelled, owner == profile else { return }
        savedAt = Date()
        if mixes.isEmpty || !visible { apply(fresh) } else { pending = fresh; freshReady = true }
    }

    /// The person asked for it (pull, "Update" pill) or came back to Home: show the prepared set.
    func applyPending() {
        guard let pending else { return }
        apply(pending)
    }

    private func apply(_ fresh: [TasteMix]) {
        mixes = fresh
        pending = nil
        freshReady = false
        rank()
    }

    /// Counted with every ranking and every clearing: the late answer of an older one is dropped.
    private var ranking = 0
    private var deferred: (picks: [Song], discoveries: [Song])?
    private var held = false

    func holdRanking(_ hold: Bool) {
        held = hold
        guard !held, let result = deferred else { return }
        deferred = nil
        show(result)
    }

    /// Ranking passes over the whole play log, so it is done off the main thread. Only while nothing is shown yet
    /// is it done on the spot: Home must not come up empty and fill in under the finger a moment later.
    private func rank() {
        ranking += 1
        deferred = nil
        let inputs = self.inputs, mixes = self.mixes, round = inputs.rotation + pickRound, now = Date()
        let memory = self.memory
        // Offline only what is downloaded can play.
        let playable: Set<String>? = PhonePolicy.offline ? Downloads.shared.songIDs : nil
        guard !picks.isEmpty else {
            show(Self.ranked(inputs, mixes: mixes, round: round, now: now, memory: memory, playable: playable))
            return
        }
        computedAt = now // asked for: `recompute` must not ask again meanwhile
        let run = ranking
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Self.ranked(inputs, mixes: mixes, round: round, now: now, memory: memory, playable: playable)
            }.value
            guard run == ranking else { return }
            show(result)
        }
    }

    private func show(_ result: (picks: [Song], discoveries: [Song])) {
        if held { deferred = result; return }
        picks = result.picks
        discoveries = result.discoveries
        computedAt = picks.isEmpty ? nil : Date()
    }

    nonisolated static func ranked(_ inputs: Inputs, mixes: [TasteMix], round: Int, now: Date,
                                   memory: PicksMemory = PicksMemory(),
                                   playable: Set<String>? = nil) -> (picks: [Song], discoveries: [Song]) {
        Diag.timed("calc.home") {
            let filter = RussianFilter.shared
            let blocked = inputs.hidden
            let signals = TasteSignals(seeds: inputs.artists, plays: inputs.plays, songs: inputs.songs,
                                       liked: inputs.liked, likedAt: inputs.likedAt, hidden: blocked)
            let pool = PickPool(near: filter.allowed(mixes.flatMap(\.songs)),
                                discoveries: filter.allowed(mixes.flatMap(\.discoveries)),
                                extra: filter.allowed(inputs.pins + inputs.liked + Array(inputs.songs.values)))
            // A four-hour slot: the set may differ later the same day. Filtered again, as the familiar songs come
            // from the listening log, not from the filtered pool.
            let picks = filter.allowed(TasteEngine.quickPicks(pool, signals: signals, now: now,
                                                              day: Int(now.timeIntervalSince1970 / 14_400), round: round,
                                                              limit: max(40, mixes.count * 3), memory: memory,
                                                              playable: playable))
            let heard = Set(inputs.history.map(\.id) + inputs.liked.map(\.id) + inputs.pins.map(\.id))
            let discoveries = TasteMix.weave(mixes.map { filter.allowed($0.discoveries) },
                                             excluding: blocked.union(heard), limit: 12)
            return (picks, discoveries)
        }
    }
}
