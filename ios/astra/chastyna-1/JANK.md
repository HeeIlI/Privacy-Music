# Причини можливих ривків

Рядки після патча 16, від ios/PrivacyMusic. ДОВЕДЕНО означає операцію в коді. Навіть у такому рядку її ціна на телефоні залишається припущенням. Помітність — пріоритет перевірки, без вимірів fps. Вказано також механізми, де початкову підозру спростовано. Рішення для частин 2–6 є завданнями на повторну перевірку.

| № | Код | Місце | Помітність | Доказ | Що відбувається | Частина або патч |
|---|---|---|---|---|---|---|
| J01 | P1 | Player/PlayerController:41–45,54–90,116–146,340–379 | висока | ДОВЕДЕНО | 17 @Published у PlayerController. Ще 2 у PlaybackClock, разом 19 у файлі. 31 точка підписки нижче | 1–5 |
| J02 | P1 | UI/PlayerHost:123–135 | висока | ДОВЕДЕНО | База утримувала NowPlayingView. mounted тепер залежить від shown або moving | 1 · 11 |
| J03 | P1 | UI/PlayerHost:140–163 | середня | ДОВЕДЕНО | PlayerDim і PlayerWindow читають частку окремо від вмісту. Хост читає лише mounted і shown | 1 · 12,15 |
| J04 | P2 | Player/PlayerController:22–24,46–51,696,1032 | середня | ДОВЕДЕНО | position і buffered публікує інший об’єкт. Не кожна підписка на PlayerController отримує цей такт | 5 |
| J05 | P2 | UI/PhonePlayerTimeline:23,39–50 | висока | ДОВЕДЕНО | Позиція й буфер міняють ширини смуг у GeometryReader. Під час руху шкала лишається живою | 1 · 11, далі 3 |
| J06 | P2 | UI/PlayerViews:437–442 | середня | ДОВЕДЕНО | MiniClock спостерігає позицію навіть під відкритим плеєром, коли присутній у dock | 5 |
| J07 | P2 | UI/PhonePlayerLyrics:265,284,396,423–426,505,513,631–653,678 | середня | ДОВЕДЕНО | Тривалість входить у перевірку відповідності тексту і розрахунок рядків. Посилання clock саме по собі не підписка | 3 |
| J08 | P2 | UI/PhonePlayerLyrics:733–749,771–783 | висока | ДОВЕДЕНО | LyricClock читає такт. ProgressiveLine має окрему TimelineView до 30 Гц та умову паузи | 3/5 |
| J09 | P2 | UI/PlayerViews:287–299,356 | середня | ДОВЕДЕНО | Планшет читає position через контролер без прямого спостереження clock. Перевірити також свіжість значень | 4 |
| J10 | P2 | UI/PhonePlayerPanels:530,554 | низька | ДОВЕДЕНО | Інформація читає duration, не position | 3 |
| J11 | P2 | UI/MixFixture:258–272 | низька | ДОВЕДЕНО | Вимірювач сценарію читає позицію та тривалість. Відокремлено від звичайного UI | довідка |
| J12 | P3 | Player/Transitions/MixFacts:20,41–43,112–116 | низька | ДОВЕДЕНО | Глобальна version залишилась в коментарі. Використано changed із фільтром ключа. Загальної публікації version тут немає | не чіпати |
| J13 | P3 | Music/MusicLibrary:46–48,84,111,541,563 | висока | ДОВЕДЕНО | playsVersion впливає на ключ StatsMemo та rankPlays. При зміні кількості записів оновлюється PlayLog.version, бібліотека має власну Published version. Різні джерела | 4/5 |
| J14 | P3 | UI/AccountView:13 · BondViews:12 · LibraryMusicViews:698 · LibraryHome:20 · PhoneTasteHome:6 · StatsView:31 | середня | ДОВЕДЕНО | Шість спостерігачів PlayLog. Обсяг повторних body треба виміряти | 4/5 |
| J15 | P3 | Music/RussianFilter:42 · UI/RootView:61 | середня | ДОВЕДЕНО | Ревізія викликає повторну фільтрацію контролера й HomeFeed | 4 |
| J16 | P4 | UI/PhoneTasteHome:58–73,109 | висока | ДОВЕДЕНО | Set з прихованих id, фільтри міксів і добірок та вилучення повторів у body | 4 |
| J17 | P4 | UI/LibraryMusicViews:23,152,204,460,645,710 | висока | ДОВЕДЕНО | Пошук і сортування списків, Set завантажених, map id та історії, сортування прогресу | 4 |
| J18 | P4 | UI/PlayerArtist:210–211 | середня | ДОВЕДЕНО | Фільтрує бібліотеку й відображає завантаження в треки під час побудови локальної сторінки | 2 |
| J19 | P4 | UI/PhonePlayerPanels:36–37,55,118,226,303,408 | висока | ДОВЕДЕНО | map черги, перевірка seed, ще один масив id, allSatisfy і Set усієї черги для Схожих | 3 |
| J20 | P4 | UI/PhoneQueueReorder:11,86 | висока | ДОВЕДЕНО | Фільтр рамок та матеріалізація Array із zip при побудові | 3 |
| J21 | P4 | UI/HomeEditMode:422,457–458,632 | висока | ДОВЕДЕНО | Масив id та повторні min/max координат у перетягуванні й layout | 4 |
| J22 | P4 | UI/PhonePlayerLyrics:257,287 · I18n/I18n:27,52 | середня | ДОВЕДЕНО | UserDefaults при ініціалізації і виборі режиму, читання мови на виклик T | 3/6 |
| J23 | P4 | UI/BondRing:131 · PhoneBackupView:47,55 | середня | ДОВЕДЕНО | Створення DateFormatter, форматування дат у рядках і список копій на появі | 4 |
| J24 | P4 | UI/StatsView:16,64,92,111 | низька | ДОВЕДЕНО | Сортування років у calc, не прямий доказ сортування в body. Є кеш | 4 · виміряти |
| J25 | P4 | UI/PhonePlayerPanels:645 · MusicViews:863 | середня | ДОВЕДЕНО | Фільтр переносів у короткому описі, вилучення запиту з підказок у побудові | 3/4 |
| J26 | P5 | Music/ArtistName:38–65 | висока | ДОВЕДЕНО | name бере lock, observe під тим самим lock кодує JSON, створює теку й пише Storage | 6 №10 |
| J27 | P5 | I18n/I18n:36–48,52–55 | висока | ДОВЕДЕНО | Перший запит мови читає й парсить JSON під lock, наступні повертають кеш. Для uk короткий шлях | 6 №10 |
| J28 | P5 | Music/TasteLog:31–32,71–94 | середня | ДОВЕДЕНО | save ставить запис у disk.async, але clear тримає lock під час disk.sync. Цикл очікування не доведено | 5/6 |
| J29 | P5 | UI/PhonePlayerPanels:358–373 | висока | ДОВЕДЕНО | PhoneQueueIDs під замком порівнює масиви і рахує повтори. Запису на диск тут немає | 3 |
| J30 | P5 | Music/SongLength:46,55,70,133–143 | середня | ДОВЕДЕНО | LengthBook читає словник під lock, snapshot відпускає lock до Storage.write. Не прирівнювати до ArtistName | 5 |
| J31 | P6 | UI/CoverView:16–19,43–52 · PhonePlayer:42–48 | висока | ДОВЕДЕНО | База шукала сирий thumbnail замість адреси з розміром. Тепер той самий ключ для локального та віддаленого треку | 1 · 14 |
| J32 | P6 | UI/PlayerCoverCarousel:20–38,52–74,127–137 · PhonePlayer:117–125 | висока | ДОВЕДЕНО | Центральна сторінка переймає надану картинку. Сусіди окремо. Раніше сторінка і батько окремо викликали load | 1 · 14 |
| J33 | P6 | UI/PlayerCoverCarousel:84–97 · Player/NowPlaying:49–60 | середня | ДОВЕДЕНО | Велике зображення до 1080, системний плеєр теж викликає load. Кеш декодера може об’єднати запити | 5 |
| J34 | P6 | UI/CoverView:121–160 · MusicViews:39–48 | середня | ДОВЕДЕНО | Кошики розмірів та різні ключі, локальний UIImage(contentsOfFile:) і fade preview. Синхронний виклик сам не доводить виконання в main | 4/5 |
| J35 | P6 | UI/PhonePlayerArt:20–42,89–129 | низька | ДОВЕДЕНО | Zoom використовує передане зображення, міняє UIScrollView. Окремий fullScreenCover, не шлях до міні | 1 · без змін |
| J36 | P7 | UI/PlayerHost:146–194 | висока | ДОВЕДЕНО | Маска лишається для safe area. Замість opacity усього шару під час звичайного руху згасає фон, окремо рухаються контроли | 1 · 15 |
| J37 | P7 | UI/PhonePlayer:169–199 | висока | ДОВЕДЕНО | Розмиття 96×96, drawingGroup до масштабу, градієнти і сніг під маскою. Вартість композиції за кадр невідома | 1/5 |
| J38 | P7 | UI/PlayerViews:12–17,43–62 · PhonePager:539–560 | середня | ДОВЕДЕНО | Системний accessory з тонованою підкладкою, старі шляхи з окремим склом. Подвійне скло в системному dock не підтверджене | 2 |
| J39 | P7 | UI/PhonePlayer:532–539,732–740 · PlayerCoverCarousel:195–209 | середня | ДОВЕДЕНО | Світіння міксу, тінь від фігури та масштаб. Немає підстав стверджувати перерахунок альфа-каналу фото | 1 · 14, далі 3 |
| J40 | P7 | UI/PhoneSnow:225–249,263–307 · HomeEditMode:652 | середня | ДОВЕДЕНО | Емітер та вітер у Core Animation, хитання кожної активної картки | 4/5 |
| J41 | P8 | UI/MusicViews:675,753,863,883,911 | висока | ДОВЕДЕНО | ForEach за рядком без гарантованого усунення дублів YT. Однакові підказки можуть дати однаковий id | 6 №14 |
| J42 | P8 | UI/PhonePlayerPanels:165–202 · PhoneQueueReorder:86 | висока | ДОВЕДЕНО | Побудова проміжних елементів перед малюванням і zip усієї черги. Lazy само по собі цього не усуває | 3 |
| J43 | P8 | UI/PlayerViews:411 · StatsView:258,287 · PhonePlayerPanels:674 | середня | ПРИПУЩЕННЯ | Індекс або offset ідентифікує позицію, при перестановці це може бути інший об’єкт | 3/4 |
| J44 | P8 | UI/LibraryMusicViews:271,629,658 · SearchSectionViews:56,112 | середня | ДОВЕДЕНО | AnyView для спільного заголовка. У ForEach id пісні та першого елемента, перевірити повтори | 4 |
| J45 | P8 | UI/HomeEditMode:133,159,507,548 | середня | ДОВЕДЕНО | id секцій та плиток, AnyView для іконки шторки. Немає доказу AnyView в кожній клітинці | 4 |
| J46 | P9 | UI/PhonePlayer:723–740 | висока | ДОВЕДЕНО | База міняла frame фото кожний крок. Тепер незмінний розмір та scaleEffect з якорем | 1 · 14 |
| J47 | P9 | UI/PlayerHost:168–186,228–244 · PlayerViews:54–68 | висока | ДОВЕДЕНО | Форма прив’язана до внутрішнього краю старого міні, текст і кнопки до глобальних рамок, шлях симетричний | 1 · 13,15,16 |
| J48 | P9 | UI/PhoneCompactSheet:12,36–41 | висока | ДОВЕДЕНО | Початкова висота 220 переходить у виміряну з обмеженням 60 відсотків екрана | 3 |
| J49 | P9 | UI/PhonePlayerTimeline:46–55 · PlayerViews:442 | середня | ДОВЕДЕНО | Ширина шкали і висота захоплення змінюють frame, зовнішня сенсорна зона фіксована | 3 |
| J50 | P9 | UI/HomeEditMode:632,675–685 | висока | ДОВЕДЕНО | Повторний розрахунок розкладки та автопрокрутка з 16 мс sleep замість синхронізації з екраном | 4 |
| J51 | P10 | UI/PlayerHost:34–95 · UI/PhoneDesign:78–112 | висока | ДОВЕДЕНО | Замість повторних spring за пальцем один стан і перериваний хід. Криві SwiftUI зведені до PM крім захищених файлів | 1 · 10,12 |
| J52 | P10 | UI/PhonePlayer:337–373,650–669 | висока | ДОВЕДЕНО | Анімації panel, flying, arriving і окремий heading працюють у вкладених транзакціях | 3 |
| J53 | P10 | UI/PhonePlayerPanels:200–202 · PhonePlayerLyrics:311–313 | середня | ДОВЕДЕНО | Кілька тригерів на рівні списку. Конфлікт для одночасної зміни потребує відтворення | 3 |
| J54 | P10 | UI/PhonePager:124–136,240–278,348–388 | висока | ПРИПУЩЕННЯ | Корекція позиції, зміна page та drag мають різні точки завершення. Перевірити перерваний довгий рух | 2 |
| J55 | P10 | UI/PhoneAppearance:438,522–528 · PhoneTasteHome:128,136 | середня | ДОВЕДЕНО | Глобальна заміна анімації в reduced не усуває зсув автоматично. Широкі зміни палітри та стану | 4 |
| J56 | P11 | UI/PlayerHost:59–95 · RootView:91–104 | висока | ДОВЕДЕНО | Видалено очікування TwoFrames та перемикання прозорості вкладок. Побудова свіжого дерева на відкритті залишилась | 1 · 11,12 |
| J57 | P11 | UI/PhonePlayer:117–142,155–157,229–233,376–383 | висока | ДОВЕДЕНО | Під час входу доступ до обкладинки й LyricOffsets. Відкладені покази 0,35 с та підготовка списків 700 мс успадковані, окремі причини | 2/3 |
| J58 | P11 | Player/PlayerController:587–614,1059,4318–4329,4362 · Player/NowPlaying:14–38 | висока | ДОВЕДЕНО | Активація сесії, завантаження, публікація стану і окреме збереження. Не кожна дія викликає все в одному кадрі | 3/5 |
| J59 | P11 | UI/PlayerCoverCarousel:187–191 · PhonePlayerPanels:69,419–420 | висока | ДОВЕДЕНО | Карусель розділяє select і load. Вибір у черзі напряму викликає jump, Схожі також playNext | 3 |
| J60 | P12 | UI/PlayerHost:73–103,123–135 | висока | ДОВЕДЕНО | DisplayLink тільки на доведенні. stop на завершенні й захопленні, слабкий власник. Від’єднання закритого прибирає його годинники й сніг | 1 · 11,12 |
| J61 | P12 | UI/RootView:91–104 · PhonePager:295–306 | висока | ДОВЕДЕНО | Справжні вкладки тепер лишаються під відкритим екраном. snowSeen обмежує сніг, не усі інші підписки | 2/5 |
| J62 | P12 | UI/PhonePlayer:312,348–362,376–383 | висока | ДОВЕДЕНО | Секундний countdown і змонтована після підготовки прихована черга на відкритому плеєрі | 3/5 |
| J63 | P12 | UI/PlayerViews:208–236 · PhonePlayerTimeline:90 · Player/DiagWatch:109,146–151 | середня | ДОВЕДЕНО | Повтор кільця буферизації, pulse та діагностичний display link. Перевірити час життя при блокуванні | 5 |
| J64 | P13 | App/PrivacyMusicApp:165–209 | висока | ДОВЕДЕНО | AppPhaseWork вибирає jobs, saveEverything об’єднує запис і flush кількох підсистем за умовою | 5 |
| J65 | P13 | Player/PlayerController:1917–1934 · UI/PhoneAppearance:530–534 · Music/Net:239–242 | висока | ДОВЕДЕНО | Очищення при зміні бюджету без буфера, memory warning або явному clear. Безумовне очищення на кожний foreground не знайдено | 5 |
| J66 | P9 | UI/PhoneDesign:84–100 · PlayerHost:202–244 | висока | ПРИПУЩЕННЯ | У моделі прямої інтерполяції межі довгої назви й Play перетинаються. Після 16 у двох тестових геометріях перетину немає. Потрібні реальні рамки. | 1 · 16 |
| J67 | P4 | UI/PhonePlayer:135–140 · PhonePlayerLyrics:207–220 | середня | ДОВЕДЕНО | Після повторного монтування початкова зміна id читає JSON зміщень. save перевіряє збіг перед записом. | 3 |
| J68 | P11 | UI/PhonePlayer:7,557–558 | середня | ДОВЕДЕНО | Початковий стан externalOutput читає currentRoute. Реальну ціну повторного входу перевірити разом з побудовою. | 3/5 |
| J69 | P4 | UI/LibraryMusicViews:619,707 | висока | ДОВЕДЕНО | Пошук завантажених по всіх піснях, фільтрація історії має обмеження 300 записів. | 4 |
| J70 | P4 | UI/HomeEditor:26 · MusicViews:697,1002 · PhoneTastePicker:127 | середня | ДОВЕДЕНО | Фільтрація плиток, плейлистів, пісень виконавця і сусідів добірки перед їх показом. | 4 |
| J71 | P4 | UI/PlaybackDiagnosticsView:73 · ProfilesView:55 · PhoneAppearance:418 | низька | ДОВЕДЕНО | Фільтрування зразків, профілів і тем у побудові UI. Вартість може бути малою. | 4 |
| J72 | P4 | UI/AccountView:604–607 · RootView:314 | середня | ДОВЕДЕНО | fileExists для двох зображень у задачі зміни каталогу та flatMap відповідей пошуку альтернатив. Це задачі, не прямі виклики під час кожного layout. | 4 |
| J73 | P6 | UI/AccountView:83,607,659,727,758,848 · PhoneAppearance:79 | середня | ДОВЕДЕНО | Локальні UIImage з файлів банера та шпалер. Перевірити момент декодування й повторне читання. | 4 |
| J74 | P6 | UI/PhonePlayerArt:66–67 · PlaylistArt:173 · Library/LibraryStore:54 · Player/LiveActivity:92 | середня | ДОВЕДЕНО | Читання UIImage з отриманого файлу або метаданих. Для профілювання відділити імпорт і Live Activity від першого кадру перегляду. | 4/5 |
| J75 | P6 | UI/MusicViews:33 · MenuPreview:19 · CoverView:154 | низька | ДОВЕДЕНО | Обидві синхронні спроби CoverMemory.now передають memoryOnly. За промаху диск у цій гілці не читається. | 4 · без виправлення |
| J76 | P7 | UI/AccountView:176 · BondMomentView:66 · MusicViews:43 · PhoneAppearance:147 | середня | ДОВЕДЕНО | Розмиття банера, фону нагороди, прев’ю та шпалер. Для шпалер є умова наявності обчисленого зображення. | 4 |
| J77 | P7 | UI/ImageCropSheet:117–118 · ArtistAboutViews:252 · ProfileShareCard:35 · BondShareSheet:32 | середня | ДОВЕДЕНО | Маска кадрування з compositingGroup і destinationOut, градієнтні маски фото та картки поширення. | 4 |
| J78 | P7 | UI/PhonePlayerLyrics:680,796–797 · PhonePlayerPanels:205,454 · PhoneQueueReorder:93 | висока | ДОВЕДЕНО | Маскуються краї списків та заповнення активного рядка. Окремо виміряти витрати під час скролу. | 3 |
| J79 | P7 | UI/LibraryHome:241,273,319,375,397 · MusicViews:616,1251 | середня | ДОВЕДЕНО | Для кількох карток тінь задана фігурі фону. Інші тіні на картках порівняти профайлером, не вважати всі однаково дорогими. | 4 |
| J80 | P7 | UI/HomeEditMode:71,232,251,475 · PhoneQueueReorder:197 | висока | ДОВЕДЕНО | Залежна від підняття тінь картки й окремі тіні елементів редагування. | 3/4 |
| J81 | P8 | UI/TrackColumns:45,54 | висока | ДОВЕДЕНО | В обох варіантах тривалості GeometryReader передає масив глобального maxX через preference на кожен змонтований рядок. | 4 |
| J82 | P8 | UI/PhoneQueueReorder:144–146 · PhonePlayerPanels:170 | висока | ДОВЕДЕНО | Рамки рядків у словнику preference та повна flatMap розгортка елементів черги зі вставками. | 3 |
| J83 | P12 | Player/DiagSystem:104–105,127–128 | середня | ДОВЕДЕНО | Два джерела DispatchSource з інтервалами 60 та 1 с, різні черги. Перевірити умови запуску та stop. | 5 |
| J84 | P12 | UI/RootView:91–94 · PhonePlayer:195 · PhoneSnow:142 | середня | ПРИПУЩЕННЯ | Під час підйому пальцем до відпускання shown ще false, підкладка і плеєр можуть одночасно мати активні емітери. | 5 |

## P1 · усі підписки EnvironmentObject PlayerController

ДОВЕДЕНО за деклараціями та місцями використання. Вказані читання в body, вкладених компонентах і прив’язках, окремо зазначено де дані потрібні лише діям. Методи кнопок не вважаються читанням під час побудови. Підписка на весь ObservableObject дає можливість широкої інвалідації. Фактичну кількість body треба вимірювати. Заміна типу спостереження в інших екранах відкладена до їхньої частини.

| Місце в UI | Компонент | Читання | Помітність | Частина | Рішення або межа |
|---|---|---|---|---|---|
| DevicesView.swift:7 | DevicesView | current != nil | середня | 4 | наявність пісні |
| EqualizerSheet.swift:5 | EqualizerSheet | current.id, videoId, current | середня | 4 | поточний ключ і трек |
| LibraryMusicViews.swift:699 | HistoryView | current.id | середня | 4 | передати id рядкам |
| LibraryView.swift:163 | ImportedTrackRows | current.id | середня | 4 | передати id списку |
| LibraryView.swift:280 | LibraryGroupPage | current.id | середня | 4 | передати id списку |
| MixChip.swift:94 | MixNextChip | mixCountdown, mixStatus | середня | — | поза межами |
| MixEditor.swift:51 | MixEditor | лише дії, isPlaying у процедурі прослуховування | середня | — | поза межами |
| MixSheet.swift:7 | MixSheet | current, index, queue, mixNext, mixStatus, repeatOff, objectWillChange | середня | — | поза межами |
| OfflineMusicView.swift:9 | OfflineMusicView | queue, index для upcoming | середня | 4 | зріз наступних треків |
| PhonePlayer.swift:18 | PhonePlayer | current, index, queue, isPlaying, mixing, mixStatus, mixingTitle, mixCountdown, clock, repeatMode, shuffled, canAdvance | висока | 1/3 | 11 від’єднує закритий, відкрите дерево ще широке |
| PhonePlayerActions.swift:54 | PhoneSleepRow | sleepMinutes, sleepAfterSong | середня | 3 | стан таймера |
| PhonePlayerActions.swift:164 | PhonePlayerActions | queue.count, shuffled, mixStatus | середня | 3 | стан дій |
| PhonePlayerLyrics.swift:235 | PhonePlayerLyrics | current, duration, isPlaying, isBuffering, clock окремо | середня | 3 | стан пісні, окремий годинник |
| PhonePlayerPanels.swift:4 | PhonePlayerQueue | queue, index, seedID, autoplayFrom, laterChip | висока | 3 | обчислювати рядки за зміною черги |
| PhonePlayerPanels.swift:297 | PhoneQueueActions | queue, index | середня | 3 | стан доступності команд |
| PhonePlayerPanels.swift:326 | PhoneQueueEndRow | queueEnd | середня | 3 | передати режим кінця |
| PhonePlayerPanels.swift:391 | PhonePlayerRelated | queue, index у дії, seedID під час load | середня | 3 | множина виключених id |
| PhonePlayerPanels.swift:505 | PhonePlayerInfo | duration | середня | 3 | передати тривалість |
| PhonePlayerTimeline.swift:22 | PhonePlayerTimeline | duration, isBuffering, clock окремо | висока | 3 | значення та команда seek |
| PhoneQueueReorder.swift:45 | PhoneQueueReorderList | queue, index, autoplayFrom | висока | 3 | сталі рядки, поточна позиція |
| PlayerArtist.swift:112 | PlayerCreditPage | current.id | середня | 2 | id у локальному списку |
| PlayerCoverCarousel.swift:104 | PlayerCoverCarousel | queue, index, wraps, current, isPlaying | висока | 1/3 | 14 звужує вікно руху, далі перевірити pages |
| PlayerViews.swift:22 | MiniPlayer | current, duration, canAdvance, clock | висока | 1/3 | міні лишається активним |
| PlayerViews.swift:190 | PlayPauseButton | isPlaying, isBuffering | середня | 3 | пара прапорців |
| PlayerViews.swift:243 | NowPlayingView | телефон лише передає керування, iPad читає current, position, duration, canAdvance, repeatMode | середня | 1/4 | 11 прибирає весь вузол закритого телефона |
| PlayerViews.swift:401 | QueueView | queue, index | середня | 4 | планшетний список |
| RootView.swift:4 | RootView | лише передає посилання у RootContent | висока | 2 | перевірити вхідну підписку |
| RootView.swift:235 | PlaybackFailureAlert | officialTrack, failure, notice, loadGeneration у діях | середня | 2/3 | ізолювати стан повідомлень |
| SettingsView.swift:330 | PlaybackOptions | sleepAfterSong, sleepMinutes | середня | 4 | стан таймера |
| StorageView.swift:7 | StorageSection | жодного поля при побудові, передає контролер в clean | середня | 4 | залишити команду |
| YouTubePlayback.swift:8 | YouTubePlayback | isPlaying у спостерігачі | середня | 4 | окреме спостереження |
