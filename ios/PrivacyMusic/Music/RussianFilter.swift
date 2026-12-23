import Foundation
import NaturalLanguage

/// "No Russian music": decided on the phone from the names a song already carries. No requests of its own.
/// The settings and exceptions stay in this phone's UserDefaults: never in a backup, the computer sync or a report
/// (the report only counts the reasons).
final class RussianFilter: ObservableObject, @unchecked Sendable {
    enum Reason: String, CaseIterable {
        case language, list, joint, manual

        /// Shown in the song's information.
        var label: String {
            switch self {
            case .language: T("мова назви")
            case .list: T("виконавець зі списку")
            case .joint: T("спільний трек із виконавцем зі списку")
            case .manual: T("приховано вручну")
            }
        }
    }

    /// One artist of the built-in list (Wikidata, CC0): the YouTube channel and the names.
    struct Listed: Codable { var c: String?; var n: [String]? }

    /// What the person decided by hand. `key` is "s:<video>", "r:<channel or name>", "a:<album>" or "p:<playlist>".
    struct Rule: Codable, Identifiable, Equatable {
        var key: String
        var title: String
        var hide: Bool
        var id: String { key }
    }

    static let shared = RussianFilter(defaults: .standard, listed: builtIn())

    static let enabledKey = "phone.noRussian"
    static let languageKey = "phone.noRussian.language"
    static let artistsKey = "phone.noRussian.artists"
    static let rulesKey = "phone.noRussian.rules"
    private static let cacheLimit = 5000

    /// Changes with every setting or rule, so that the screens redraw.
    @Published private(set) var revision = 0

    private let defaults: UserDefaults
    private let channels: Set<String>
    private let names: Set<String>
    /// Names that are safe to find inside a longer title («Presenting Егор Крид»): two words or a long Cyrillic one.
    private let phrases: [String]
    private let lock = NSLock()
    private var cache: [String: Reason?] = [:]
    private var counted: [Reason: Int] = [:]
    private var storedRules: [Rule]
    // Read from UserDefaults on every use, never kept from launch: a launch before the first unlock (prewarming)
    // reads every setting as unset, and a kept copy would leave the filter off until the app is closed.
    private var on: Bool { defaults.bool(forKey: Self.enabledKey) }
    // The filter never hides nothing: with both stored off (an earlier build allowed that) both count as on.
    private var byLanguage: Bool { stored(Self.languageKey) || !stored(Self.artistsKey) }
    private var byArtist: Bool { stored(Self.artistsKey) || !stored(Self.languageKey) }
    private func stored(_ key: String) -> Bool { defaults.object(forKey: key) as? Bool ?? true }

    /// Switching off the last of the two switches the whole filter off.
    private func setPart(_ key: String, _ value: Bool) {
        let other = key == Self.languageKey ? byArtist : byLanguage
        defaults.set(value, forKey: key)
        if !value && !other { defaults.set(false, forKey: Self.enabledKey) }
        changed()
    }

    init(defaults: UserDefaults, listed: [Listed]) {
        self.defaults = defaults
        channels = Set(listed.compactMap { $0.c }.filter { !$0.isEmpty })
        // A short Latin name belongs to too many people; the channel still matches.
        names = Set(listed.flatMap { $0.n ?? [] }.map(ArtistName.key).filter { $0.count >= 4 || Self.isCyrillic($0) })
        phrases = names.filter { ($0.contains(" ") && $0.count >= 7) || (Self.isCyrillic($0) && $0.count >= 6) }
            .map { " " + Self.spaced($0) + " " }
        storedRules = defaults.data(forKey: Self.rulesKey).flatMap { try? JSONDecoder().decode([Rule].self, from: $0) } ?? []
    }

    static func builtIn(_ bundle: Bundle = .main) -> [Listed] {
        guard let url = bundle.url(forResource: "ru-artists", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Listed].self, from: data)) ?? []
    }

    // MARK: Settings (changed on the main thread)

    var enabled: Bool {
        get { on }
        set {
            // Switching the filter on starts with both kinds of hiding.
            if newValue && !on {
                defaults.set(true, forKey: Self.languageKey)
                defaults.set(true, forKey: Self.artistsKey)
            }
            defaults.set(newValue, forKey: Self.enabledKey)
            changed()
        }
    }
    var languageOn: Bool {
        get { byLanguage }
        set { setPart(Self.languageKey, newValue) }
    }
    var artistsOn: Bool {
        get { byArtist }
        set { setPart(Self.artistsKey, newValue) }
    }
    var rules: [Rule] { lock.withLock { storedRules } }
    var counts: [Reason: Int] { lock.withLock { counted } }

    /// `hide` nil removes the exception.
    func setRule(_ key: String, title: String, hide: Bool?) {
        let updated: [Rule] = lock.withLock {
            storedRules.removeAll { $0.key == key }
            if let hide { storedRules.append(Rule(key: key, title: title, hide: hide)) }
            return storedRules
        }
        defaults.set(try? JSONEncoder().encode(updated), forKey: Self.rulesKey)
        changed()
    }

    private func changed() {
        lock.withLock { cache = [:]; counted = [:] }
        revision += 1
    }

    // MARK: Verdicts

    /// Why this song is hidden, or nil when it is allowed.
    func reason(_ song: Song) -> Reason? {
        judged("s:" + song.id) {
            judge(ownKey: "s:" + song.id, title: song.title, album: song.album?.name, artists: song.artists)
        }
    }

    func reason(_ track: Track) -> Reason? {
        let key = "s:" + (track.videoId ?? track.id)
        return judged(key) {
            var refs = track.artists ?? []
            if refs.isEmpty, let text = track.artist {
                refs = text.components(separatedBy: ", ").map { NameRef(name: $0, id: nil) }
                if refs.count == 1 { refs[0].id = track.artistID }
            }
            return judge(ownKey: key, title: track.title, album: track.album, artists: refs)
        }
    }

    func reason(_ item: Item) -> Reason? {
        switch item {
        case .song(let song):
            return reason(song)
        case .artist(let artist):
            return judged(item.id) {
                judge(ownKey: nil, title: "", album: nil, artists: [NameRef(name: artist.name, id: artist.browseId)])
            }
        case .album(let album):
            return judged(item.id) { collection(item.id, title: album.title, subtitle: album.subtitle) }
        case .playlist(let playlist):
            return judged(item.id) { collection(item.id, title: playlist.title, subtitle: playlist.subtitle) }
        }
    }

    func reason(_ artist: TasteArtist) -> Reason? {
        reason(.artist(ArtistItem(browseId: artist.browseID ?? "name:" + artist.id, name: artist.name, subtitle: "",
                                  thumbnail: nil)))
    }

    func blocks(_ song: Song) -> Bool { reason(song) != nil }
    func blocks(_ track: Track) -> Bool { reason(track) != nil }
    func blocks(_ item: Item) -> Bool { reason(item) != nil }
    func blocks(_ artist: TasteArtist) -> Bool { reason(artist) != nil }

    func allowed(_ songs: [Song]) -> [Song] { enabled ? songs.filter { !blocks($0) } : songs }

    /// A queue without the hidden songs. The one the person tapped stays: they chose it themselves.
    func queue(_ tracks: [Track], keeping start: Int?) -> (tracks: [Track], start: Int) {
        guard enabled else { return (tracks, start ?? 0) }
        var result: [Track] = []
        var newStart = 0
        for (i, track) in tracks.enumerated() {
            if i == start { newStart = result.count }
            else if blocks(track) { continue }
            result.append(track)
        }
        return (result, newStart)
    }

    private func judged(_ key: String, _ decide: () -> Reason?) -> Reason? {
        guard on else { return nil }
        let hit: Reason?? = lock.withLock { cache[key] }
        if let hit { return hit }
        let result = decide()
        lock.withLock {
            if cache.count >= Self.cacheLimit { cache = [:] }
            if cache.updateValue(result, forKey: key) == nil, let result { counted[result, default: 0] += 1 }
        }
        return result
    }

    private static func artistKey(_ name: String) -> String { "r:name:" + ArtistName.key(name) }

    /// The key an exception for this artist is stored under.
    static func key(artist name: String, channel: String?) -> String {
        if let channel, !channel.isEmpty, !channel.hasPrefix("name:") { return "r:" + channel }
        return artistKey(name)
    }

    private func matches(_ rule: Rule, _ ref: NameRef) -> Bool {
        guard rule.key.hasPrefix("r:") else { return false }
        if let id = ref.id, rule.key == "r:" + id { return true }
        return ArtistName.key(rule.title) == ArtistName.key(ref.name)
    }

    /// Letters and digits only, one space between words: names are found as whole words.
    private static func spaced(_ text: String) -> String {
        ArtistName.key(text).split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    private func namesListed(in title: String) -> Bool {
        let text = " " + Self.spaced(title) + " "
        return text.count > 8 && phrases.contains { text.contains($0) }
    }

    private func listed(_ ref: NameRef) -> Bool {
        if let id = ref.id, channels.contains(id) { return true }
        return names.contains(ArtistName.key(ref.name))
    }

    /// Order: the person's exception for this song, then for its artists, the list, the language.
    private func judge(ownKey: String?, title: String, album: String?, artists: [NameRef]) -> Reason? {
        let rules = lock.withLock { storedRules }
        let language = byLanguage, list = byArtist
        if let ownKey, let own = rules.first(where: { $0.key == ownKey }) { return own.hide ? .manual : nil }
        let about = rules.filter { rule in artists.contains { matches(rule, $0) } }
        if about.contains(where: \.hide) { return .manual }
        if !about.isEmpty { return nil }
        if list {
            let found = artists.filter(listed).count
            if found > 0 { return found == artists.count ? .list : .joint }
        }
        guard language else { return nil }
        let others = [album ?? ""] + artists.map(\.name)
        if ([title] + others).contains(where: Self.isRussian) { return .language }
        // Russian written in Latin letters says little on its own: only next to a Cyrillic album or artist.
        if Self.isTransliterated(title), others.contains(where: Self.isNeutralCyrillic) { return .language }
        return nil
    }

    private func collection(_ key: String, title: String, subtitle: String) -> Reason? {
        let rules = lock.withLock { storedRules }
        let language = byLanguage
        if let own = rules.first(where: { $0.key == key }) { return own.hide ? .manual : nil }
        // "Альбом • Artist • 2020": each part is judged alone, so a Ukrainian word does not hide a Russian name.
        let parts = subtitle.components(separatedBy: "•").flatMap { $0.components(separatedBy: ",") }
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let artists = parts.map { NameRef(name: $0, id: nil) }
        let about = rules.filter { rule in artists.contains { matches(rule, $0) } }
        if about.contains(where: \.hide) { return .manual }
        if !about.isEmpty { return nil }
        if byArtist, artists.contains(where: listed) || namesListed(in: title) { return .list }
        return language && ([title] + parts).contains(where: Self.isRussian) ? .language : nil
    }

    // MARK: Language

    /// Ukrainian and Belarusian (і ї є ґ ў), Kazakh and Serbian or Macedonian letters.
    private static let notRussian = Set("іїєґўәғқңөұүһјљњђћџѓќѕ")
    private static let russianLetters = Set("ыэё")
    private static let russianWords: Set<String> = [
        "тебя", "меня", "тобой", "мной", "что", "когда", "сегодня", "если", "любовь", "только", "ничего", "теперь",
        "сейчас", "вместе", "девочка", "сердце", "ночь", "мечта", "счастье", "жизнь", "песня", "навсегда",
        // Frequent words that are not Ukrainian, Belarusian, Bulgarian, Serbian or Macedonian (IMG_1028).
        "надо", "очень", "всегда", "никогда", "хорошо", "тоже", "опять", "сколько", "пусть", "была", "было",
        "были", "будет", "будем", "может", "можно", "нельзя", "говорю", "сказал", "сказала", "который", "которая",
        "почему", "потому", "зачем", "здесь", "еще", "лишь", "девушка", "парень", "звезды"
    ]
    /// Neighbours' words written without і ї є ў ј: a title with one of them is not guessed Russian by the recognizer.
    private static let neighbourWords: Set<String> = [
        // Ukrainian
        "де", "нема", "буде", "будеш", "коли", "майже", "дуже", "також", "щось", "чому", "тому", "якщо", "зараз",
        "разом", "завжди", "вона", "воно", "вони", "цей", "який", "яка", "яке", "добре", "несе", "хата", "садок",
        "вишневий", "коло", "мене", "тебе", "собою", "кохаю", "кохання", "сумую", "чекаю",
        // Bulgarian
        "сме", "ние", "вие", "ще", "обичам", "обичаш", "хубава", "горо", "излел", "хайдутин", "къде", "само",
        // Serbian
        "воли", "волим", "моје", "твоје", "ноћ", "срце"
    ]
    private static let translitWords: Set<String> = [
        "tebya", "tebja", "menya", "menja", "lyubov", "ljubov", "lyublyu", "moya", "tvoya", "chto", "eto", "segodnya",
        "devochka", "zvezda", "tolko", "nikogda", "serdce", "noch", "tvoy", "privet", "poka", "pesnya", "leto", "zima",
        "dusha", "nebo", "krasivaya", "malchik", "vremya", "schaste", "mechta", "ognem", "odin", "odna"
    ]

    static func isCyrillic(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x400...0x52F).contains($0.value) }
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter }.map(String.init)
    }

    /// Cyrillic with nothing that rules Russian out.
    static func isNeutralCyrillic(_ text: String) -> Bool {
        let lower = text.precomposedStringWithCanonicalMapping.lowercased()
        guard isCyrillic(lower), !lower.contains(where: { notRussian.contains($0) }) else { return false }
        // An apostrophe inside a word («м'ята») is Ukrainian or Belarusian spelling.
        return lower.range(of: "\\p{Cyrillic}['’ʼ]\\p{Cyrillic}", options: .regularExpression) == nil
    }

    /// Belarusian spelling that Russian never uses: чы шы жы, «э» after a consonant (Russian: loanwords only), -ць.
    /// Also: «й» before a consonant at the start of a word («Йвана»), and common Belarusian words that carry ы or ё.
    static func isBelarusianSpelling(_ lower: String) -> Bool {
        if lower.range(of: "[чшжщ]ы|[бвгджзклмнпрстфхцчшщ]э|ць|(^|[^\\p{L}])й[бвгджзклмнпрстфхцчшщ]",
                       options: .regularExpression) != nil { return true }
        return words(lower).contains(where: belarusianWords.contains)
    }
    private static let belarusianWords: Set<String> = [
        "магутны", "божа", "лявоны", "лявон", "перапёлачка", "перапёлка", "пагоня", "купалле", "зямля", "зямелька",
        "вясёлы", "вясёлая", "родны", "сонейка", "матуля", "бацька"
    ]

    static func isRussian(_ text: String) -> Bool {
        let lower = text.precomposedStringWithCanonicalMapping.lowercased()
        guard isNeutralCyrillic(lower), !isBelarusianSpelling(lower),
              // Bulgarian writes ъ before consonants (сърце, къде); Russian only before е ё ю я.
              lower.range(of: "ъ[^еёюя]", options: .regularExpression) == nil else { return false }
        if lower.contains(where: { russianLetters.contains($0) }) { return true }
        let parts = words(lower)
        if parts.contains(where: russianWords.contains) { return true }
        // «ночь», «хочешь»: a soft sign after ш ч щ ж is Russian spelling only (Belarusian writes these hard).
        if lower.range(of: "[шчщж]ь", options: .regularExpression) != nil { return true }
        // «оценочное»: the long adjective ending -ное/-кое (Ukrainian -не, Belarusian -нае, Bulgarian and Serbian -но).
        if parts.contains(where: { $0.count >= 6 && ($0.hasSuffix("ное") || $0.hasSuffix("кое")) }) { return true }
        // One or two neutral words are too little to guess from, and a neighbour's word rules the guess out.
        guard parts.count >= 3, !parts.contains(where: neighbourWords.contains) else { return false }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.russian, .ukrainian, NLLanguage(rawValue: "be"), .bulgarian,
                                          NLLanguage(rawValue: "sr"), NLLanguage(rawValue: "mk"), .kazakh]
        recognizer.processString(lower)
        let odds = recognizer.languageHypotheses(withMaximum: 7)
        let russian = odds[.russian] ?? 0
        return russian >= 0.8 && russian >= 3 * (odds[.ukrainian] ?? 0)
    }

    static func isTransliterated(_ text: String) -> Bool {
        !isCyrillic(text) && words(text).contains(where: translitWords.contains)
    }
}
