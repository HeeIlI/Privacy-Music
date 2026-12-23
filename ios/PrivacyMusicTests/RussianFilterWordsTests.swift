import XCTest
@testable import PrivacyMusic

/// 0.7.3: the owner's search for «егор крид» (IMG_1028) and the neighbours that must never be hidden.
final class RussianFilterWordsTests: XCTestCase {
    private let suite = "russian-filter-words-tests"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func filter() -> RussianFilter {
        let filter = RussianFilter(defaults: defaults, listed: RussianFilter.builtIn(Bundle(for: PlayerController.self)))
        filter.enabled = true
        return filter
    }

    static let ukrainian: [String] = [
        "Стефанія", "Обійми", "Без бою", "Вона", "Там, де нас нема", "Плакала", "Шум", "Мало мені", "Сосни",
        "Квітка", "Зимова", "Червона рута", "Водограй", "Ой у лузі червона калина", "Ніч яка місячна", "Два кольори",
        "Чорнобривці", "Пливе кача", "Ти ж мене підманула", "Несе Галя воду", "Місяць на небі", "Козаки", "Щедрик",
        "Добрий вечір тобі", "Тиха вода", "Не твоя війна", "Я так хочу до тебе", "Відпусти", "Друг",
        "Коли тебе нема", "Майже весь час", "Все буде добре", "Моя мила", "Мовчати", "Знаю я", "Небо", "Весна",
        "Осінь", "Літо", "Зима", "Колискова", "Пісня про рушник", "Батьківська хата", "Мамо", "Тату", "Сину",
        "Доню моя", "Моя країна", "Україна", "Київ", "Львів", "Харків", "Одеса", "Дніпро", "Карпати", "Полонина",
        "Смерека", "Вітер", "Дощ", "Сонце", "Зорі", "Місяць", "Хмари", "Річка", "Море", "Ліс", "Поле", "Сад", "Хата",
        "Двір", "Вулиця", "Місто", "Село", "Дорога", "Шлях", "Дім", "Серце", "Душа", "Любов", "Кохання", "Мрія",
        "Надія", "Віра", "Пам'ять", "Слава", "Воля", "Сила", "Мир", "Свобода", "Перемога", "Героям слава",
        "Гей, соколи", "Ой, на горі два дубки", "Розпрягайте, хлопці, коні", "Марічка", "Черемшина", "Смерічка",
        "Ясени", "Мені однаково", "Заповіт", "Садок вишневий коло хати", "Тополя", "Катерина", "Наймичка",
        "Ой, чий то кінь стоїть", "Ой, там на горі", "Цвіте терен", "Ой, ти, дівчино, зарученая", "Іди, іди, дощику",
        "Веснянка", "Купала", "Гаївка", "Коляда", "Різдво", "Новий рік", "Вертеп", "Свят-вечір", "Тиша", "Спокій",
        "Рух", "Танець", "Вогонь", "Полум'я", "Попіл", "Дим", "Світло", "Тінь", "Ранок", "Вечір", "Опівночі",
        "Світанок", "Сутінки", "Зоряна ніч", "Біле небо", "Сині очі", "Карі очі", "Чорні брови", "Руки твої",
        "Твій голос", "Мій світ", "Наш час", "Ваш край", "Їхній дім", "Цей день", "Той вечір", "Ця ніч", "Моє серце",
        "Твоє ім'я", "Наше літо", "Без тебе", "З тобою", "Для тебе", "Про тебе", "Біля тебе", "Навколо", "Назавжди",
        "Ніколи", "Завжди", "Сьогодні", "Вчора", "Завтра", "Тепер", "Зараз", "Потім", "Колись", "Десь", "Тут", "Там",
        "Скрізь", "Нікуди", "Додому", "Повертайся", "Залишайся", "Не йди", "Почекай", "Пробач", "Дякую", "Привіт",
        "Бувай", "До зустрічі", "Обіцяю", "Вірю", "Чекаю", "Шукаю", "Знайду", "Люблю тебе", "Кохаю", "Сумую",
        "Радію", "Плачу", "Сміюся", "Співаю", "Танцюю", "Лечу", "Біжу", "Іду", "Стою", "Сиджу", "Лежу", "Сплю",
        "Мрію", "Живу", "Дихаю", "Горить", "Палає", "Світить", "Сяє", "Квітне", "Росте", "Тече", "Шумить", "Співає",
        "Говорить", "Мовчить", "Слухай", "Дивись", "Відчувай", "Пам'ятай", "Не забувай", "Будь собою", "Ти моя",
        "Я твій", "Ми разом", "Ви поруч", "Вони тут"
    ]
    static let belarusian: [String] = [
        "Магутны Божа", "Лявоны", "Перапёлачка", "Ой, рана на Йвана",
        "Купалінка", "Ўсё будзе добра", "Пагоня", "Зорка Венера", "Рэчанька", "Тры чарапахі", "Чырвоная ружа",
        "Мая зямля", "Беларусь", "Мінск", "Касіў Ясь канюшыну"
    ]
    static let bulgarian: [String] = [
        "Обичам те", "Моя страна, моя България", "Хубава си, моя горо", "Излел е Дельо хайдутин", "Тиха нощ",
        "Звезди", "Ние сме тук", "Сърце", "Любов", "Обичаш ли ме", "Сбогом", "Само ти", "Нощта", "Морето",
        "Планината"
    ]
    static let serbian: [String] = [
        "Љубав је све", "Ђурђевдан", "Тамо далеко", "Ој Србијо", "Миле воли диско", "Ноћас ми срце пати", "Казна",
        "Звезде", "Срце моје", "Волим те", "Бели град", "Кафана", "Јутро", "Ноћ", "Сунце"
    ]

    func testOwnersLeftoversAreHidden() {
        let filter = filter()
        XCTAssertEqual(filter.reason(Song(id: "w1", title: "Надо ли", artists: [])), .language)
        let podcast = Item.playlist(PlaylistItem(browseId: "VLw2", title: "Оценочное суждение", subtitle: "Подкаст", thumbnail: nil))
        XCTAssertEqual(filter.reason(podcast), .language)
        let presenting = Item.playlist(PlaylistItem(browseId: "VLw3", title: "Presenting Егор Крид",
                                                    subtitle: "YouTube Music • 26 пісень", thumbnail: nil))
        XCTAssertEqual(filter.reason(presenting), .list)
        XCTAssertEqual(filter.reason(Song(id: "w4", title: "Хочешь", artists: [NameRef(name: "Singer", id: nil)])), .language)
        // A listed name only as a whole name: «Егор» alone or a longer word stays.
        let other = Item.playlist(PlaylistItem(browseId: "VLw5", title: "Егорка і друзі", subtitle: "Плейлист", thumbnail: nil))
        XCTAssertNil(filter.reason(other))
    }

    func testNeighbourTitlesAreNeverHidden() {
        XCTAssertGreaterThanOrEqual(Self.ukrainian.count, 200)
        let filter = filter()
        for (i, title) in (Self.ukrainian + Self.belarusian + Self.bulgarian + Self.serbian).enumerated() {
            XCTAssertFalse(RussianFilter.isRussian(title), title)
            XCTAssertNil(filter.reason(Song(id: "n\(i)", title: title, artists: [NameRef(name: "Гурт", id: nil)])), title)
        }
    }

    /// The songs of an artist's top-result card come without the artist: they take the card's artist.
    func testArtistCardSongsTakeTheCardsArtist() {
        func textRuns(_ text: String, _ endpoint: [String: Any]? = nil) -> [String: Any] {
            var one: [String: Any] = ["text": text]
            if let endpoint { one["navigationEndpoint"] = endpoint }
            return ["runs": [one]]
        }
        let browse: [String: Any] = ["browseId": "UCW0m-ZQqxy4DgtiEZm7ryPg",
            "browseEndpointContextSupportedConfigs": ["browseEndpointContextMusicConfig": ["pageType": "MUSIC_PAGE_TYPE_ARTIST"]]]
        let artistLink: [String: Any] = ["browseEndpoint": browse]
        let column: [String: Any] = ["musicResponsiveListItemFlexColumnRenderer":
            ["text": textRuns("Coco L'Eau", ["watchEndpoint": ["videoId": "coco"]])]]
        let renderer: [String: Any] = ["playlistItemData": ["videoId": "coco"], "flexColumns": [column]]
        let row: [String: Any] = ["musicResponsiveListItemRenderer": renderer]
        let cardBody: [String: Any] = ["title": textRuns("Егор Крид", artistLink), "contents": [row]]
        let card: [String: Any] = ["musicCardShelfRenderer": cardBody]
        let shelves = YTParser.search(["contents": ["sectionListRenderer": ["contents": [card]]]])
        let song = shelves.flatMap(\.items).compactMap(\.song).first
        XCTAssertEqual(song?.artists.first?.id, "UCW0m-ZQqxy4DgtiEZm7ryPg")
        XCTAssertEqual(filter().reason(try! XCTUnwrap(song)), .list)
    }
}
