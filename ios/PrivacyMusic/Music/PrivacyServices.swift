import Foundation

/// Everything the app sends outside and to whom (C1). The screen «Що бачать інші сервіси» draws this list, and
/// docs/IOS_PRIVACY.md holds the same; PrivacyServicesTests compares the hosts in the code with that file.
struct PrivacyService: Identifiable {
    let id: String
    let title: String
    let hosts: [String]
    let sends: String
    let when: String
    let control: String
    /// Where it goes when no address of our own is behind it.
    var place: String? = nil

    static var all: [PrivacyService] {
        [
            PrivacyService(id: "catalogue", title: T("Каталог і пошук"), hosts: ["music.youtube.com"],
                           sends: T("Пошукові запити, відкриті сторінки, мова, регіон, тимчасова гостьова мітка та IP-адреса."),
                           when: T("Коли ви відкриваєте Головну, пошук або сторінку."),
                           control: T("Вимикається лише «Повною приватністю».")),
            PrivacyService(id: "mixes", title: T("Добірки й радіо"), hosts: ["music.youtube.com"],
                           sends: T("Виконавці й пісні, з яких будується добірка."),
                           when: T("На Головній і коли черга продовжується схожими піснями."),
                           control: T("«Коли черга закінчилась» → «Зупинитись» або «Повна приватність».")),
            PrivacyService(id: "playback", title: T("Відтворення й завантаження"), hosts: ["www.youtube.com", "*.googlevideo.com"],
                           sends: T("Яка пісня та IP-адреса. YouTube знає, що ви слухаєте."),
                           when: T("Коли грає або завантажується пісня з інтернету."),
                           control: T("Завантажені пісні й файли грають без запитів.")),
            PrivacyService(id: "ahead", title: T("Підготовка наперед"), hosts: ["www.youtube.com", "*.googlevideo.com"],
                           sends: T("YouTube бачить і пісні, які ви, ймовірно, увімкнете."),
                           when: T("Під час слухання."),
                           control: T("Вимикається: «Завантажувати наперед» → «Нічого».")),
            PrivacyService(id: "artwork", title: T("Обкладинки й фото"),
                           hosts: ["i.ytimg.com", "*.googleusercontent.com", "*.ggpht.com"],
                           sends: T("IP-адреса й те, які картинки ви дивитесь."),
                           when: T("Коли картинка з'являється на екрані."),
                           control: T("Вимикається лише «Повною приватністю».")),
            PrivacyService(id: "details", title: T("Коментарі до пісні"), hosts: ["www.youtube.com"],
                           sends: T("Яка пісня та IP-адреса."),
                           when: T("Лише коли ви їх відкриваєте."),
                           control: T("Не відкривайте їх.")),
            PrivacyService(id: "lyrics", title: T("Синхронізовані тексти (LRCLIB)"), hosts: ["lrclib.net"],
                           sends: T("Назва, виконавець, тривалість пісні та IP-адреса."),
                           when: T("Коли відкрито текст пісні."),
                           control: T("Вимикається в «Текстах пісень».")),
            PrivacyService(id: "wordLyrics", title: T("Текст слово в слово (Better Lyrics, NetEase)"),
                           hosts: ["api.betterlyrics.org", "music.163.com"],
                           sends: T("Назва, виконавець, альбом, тривалість пісні та IP-адреса."),
                           when: T("Коли відкрито текст пісні."),
                           control: T("Вимикається в «Текстах пісень».")),
            PrivacyService(id: "wordModel", title: T("Модель розпізнавання слів"), hosts: ["huggingface.co", "*.hf.co"],
                           sends: T("Лише IP-адреса. Пісні й тексти не надсилаються."),
                           when: T("Один раз, коли ви вмикаєте розпізнавання слів."),
                           control: T("Вимикається в «Текстах пісень».")),
            PrivacyService(id: "player", title: T("Плеєр YouTube"), hosts: ["www.youtube.com", "www.youtube-nocookie.com"],
                           sends: T("Те саме, що вбудований плеєр на будь-якому сайті. Він може звертатися й до інших серверів Google."),
                           when: T("Коли ви його увімкнули або відкрили."),
                           control: T("Вимикається у «Відтворенні».")),
            PrivacyService(id: "nearby", title: T("Пристрої поруч"), hosts: [],
                           sends: T("Вподобані, плейлисти, еквалайзер і керування музикою — тільки на ваш комп'ютер, із шифруванням."),
                           when: T("Коли зв'язок увімкнено."),
                           control: T("Вимикається в «Пристроях поруч».")),
            PrivacyService(id: "links", title: T("Посилання й «Поділитися»"), hosts: ["www.youtube.com", "music.youtube.com"],
                           sends: T("Адреса пісні, альбому чи плейлиста."),
                           when: T("Лише коли ви натискаєте."),
                           control: T("Не натискайте.")),
            PrivacyService(id: "about", title: T("Посилання «Про виконавця»"), hosts: [],
                           sends: T("Сайт бачить вашу IP-адресу, як у браузері."),
                           when: T("Лише коли ви натискаєте."),
                           control: T("Не натискайте."), place: T("Сайт за посиланням")),
            PrivacyService(id: "translation", title: T("Переклад тексту"), hosts: [],
                           sends: T("Текст перекладає сам iPhone. iOS може завантажити мову з Apple."),
                           when: T("Коли увімкнено переклад тексту."),
                           control: T("Вимикається в «Текстах пісень»."), place: T("Apple (завантаження мови)")),
        ]
    }

    /// What never leaves through the app.
    static var local: [String] {
        [
            T("Статистика зберігається на iPhone, зашифрована."),
            T("Журнал діагностики. Нікуди не надсилається, доки ви самі не поділитеся звітом."),
            T("Історія для рекомендацій — щонайбільше 90 днів на цьому iPhone."),
            T("Профіль, оформлення й налаштування фільтра."),
            T("Резервна копія самого iPhone (iCloud або комп'ютер) може містити медіатеку застосунку, але не статистику."),
        ]
    }
}
