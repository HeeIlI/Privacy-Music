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

    /// Six hours: Home does not hit the network on every launch.
    static let lifetime: TimeInterval = 6 * 3600
    /// The quick picks stay where they are for half an hour.
    static let picksLifetime: TimeInterval = 30 * 60

    func load(profile: String) {
        guard profile != self.profile || mixes.isEmpty else { return }
        clear()
        self.profile = profile
        let saved = HomeSnapshot.loadWithDate(profile: profile)
        mixes = saved?.mixes ?? []
        savedAt = saved?.date
        rank()
    }

    /// The person chose other artists or went offline: the old set does not belong on screen any more.
    func clear() {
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

    /// Keeps the latest listening data without moving anything on screen. Ranks only while there are no picks.
    func remember(_ inputs: Inputs) {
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
        guard owner == profile else { return }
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

    private func rank() {
        let filter = RussianFilter.shared
        let blocked = inputs.hidden
        let now = Date()
        let signals = TasteSignals(seeds: inputs.artists, plays: inputs.plays, songs: inputs.songs,
                                   liked: inputs.liked, likedAt: inputs.likedAt, hidden: blocked)
        let pool = PickPool(near: filter.allowed(mixes.flatMap(\.songs)), discoveries: filter.allowed(mixes.flatMap(\.discoveries)),
                            extra: filter.allowed(inputs.pins + inputs.liked + Array(inputs.songs.values)))
        picks = TasteEngine.quickPicks(pool, signals: signals, now: now,
                                       day: Int(now.timeIntervalSince1970 / 86_400), round: inputs.rotation + pickRound,
                                       limit: max(40, mixes.count * 3))
        let heard = Set(inputs.history.map(\.id) + inputs.liked.map(\.id) + inputs.pins.map(\.id))
        discoveries = TasteMix.weave(mixes.map { filter.allowed($0.discoveries) }, excluding: blocked.union(heard), limit: 12)
        computedAt = picks.isEmpty ? nil : Date()
    }
}
