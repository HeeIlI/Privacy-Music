# Astra · Privacy Music iOS 0.7.3 · частина 1

Починай наступний сеанс із цього файлу. Закінчено кодову серію 10–16. Перехід до наступної частини тільки після «далі». Результат випробувань і прогалини в NOTES.md.

## Основа та передавання

- HeeIlI/Privacy-Music. Точна база 23980d765cb778203023ba75301551a96d457a1c із claude/ios-073-mix-stable. Під час старту вершина гілки вже була 5880c3c. Її не змінено.
- Гілка результатів codex/astra-073-part-1 створена за прямим доповненням власниці. Вершина патчів fccb6df95949a3c4a96e9b2485de902bacaa4d3c. Папка передавання ios/astra/chastyna-1 публікується окремим службовим комітом, він не входить до патчів.
- Для продовження взяти fccb6df або накласти 0010–0016 через git am за порядком на чистий 23980d7. Не накладати вдруге на гілку, де вже є ці коміти. Перенесення на новішу вершину Claude не перевірялося. На ній спершу порівняти власні правки.
- Змінено лише ios/. Немає змін у Player/Transitions, MixEditor, MixSheet, MixChip, MixWave, MixFacts, роботі звуку, каталогах перекладів і тестових очікуваннях наявних тестів. Нових залежностей застосунку немає.
- Патчі створено git format-patch із наскрізними номерами. Службові файли, старі звіти, архів власниці та скриншот не є вихідним кодом і не входять до серії.

## Карта коду

Відносно ios/PrivacyMusic. Номери рядків у TRANSITIONS.md та JANK.md після патча 16. Номери причин у NOTES.md від бази, коли не вказано інше.

| Патч | Коміт | Рішення та файли |
|---|---|---|
| 10 | 39cf0d1 | UI/PhoneDesign.swift задає PM. Стандартні виклики в Music/GenreArt, UI/BondMomentView, DevicesView, HomeEditMode, LibraryHome, LibraryMusicViews, MusicViews, PhoneAppearance, PhonePlayer, PhonePlayerLyrics, PhonePlayerTimeline, PhoneQueueReorder, PhoneSnow, PhoneTasteHome, PhoneTastePicker, PlayerCoverCarousel, PlayerHost, PlayerViews, SettingsKit. Зміни поза плеєром лише для кривих. |
| 11 | 1bb2a0d | UI/PlayerHost.swift тримає справжній вміст лише при shown або moving. PhonePlayer відкладає автотекст і підготовку списку до спокою. RootView володіє закритими презентаціями. |
| 12 | 65820a7 | UI/PlayerHost, RootView, PlayerViews, PhonePlayer, PhoneDesign. Один стан для телефона, пряме переміщення, обмежена швидкість доведення. Вкладки не зникають під плеєром. Показ планшета окремий. |
| 13 | abd6365 | UI/PlayerViews повідомляє рамки. PlayerHost.PlayerMatch і PhonePlayer застосовують їх до назви та транспорту. |
| 14 | cbf09c4 | UI/CoverView.key, PhonePlayer.currentPicture, PlayerCoverCarousel, PlayerViews.MiniCoverHandoff, PlayerHost.coverReady. Спільний ключ і масштаб фіксованої поверхні. |
| 15 | 90c93f0 | UI/PlayerHost.PlayerWindow, PlayerShape та PlayerBacking, PhonePlayer, RootView, PlayerViews. Підкладка згасає окремо, глобальна рамка переходить в координати маски. |
| 16 | fccb6df | UI/PhoneDesign, PlayerHost, PhonePlayer, PlayerViews. Назва й кнопки звільняють одна одній місце за функцією поточної позиції. |
| Тести | 11–16 | ios/PrivacyMusicTests/PlayerTransitionTests.swift та ios/PrivacyMusicUITests/BasicsUITests.swift. Фото окремо в UI/PhonePlayerArt.swift не потребувало змін для переходу міні. |

## Перевірки й межі

- Див. NOTES.md для кожного патча, підсумку GitHub Actions, локального відтворення та повної матриці пристрою. Запуск до 16 не є перевіркою фінального дерева.
- У TRANSITIONS.md зведено 361 шлях та стани. У JANK.md 84 рядки перевірки механізмів P1–P13 і окрема карта всіх 31 підписок EnvironmentObject PlayerController. Проведено пошук по 222 Swift-файлах у PrivacyMusic та читання релевантних функцій. Це статична карта, частина її пунктів спростовує старі підозри.
- Не підтверджені реальні fps, нагрів, Bluetooth, LTE, робота всіх комбінацій на iOS 27 та бездоганний кадр на кожному положенні. Окремо виміряти холодний вхід, захоплення під час доведення, кінцевий демонтаж черги, показ за наявності відкритої панелі, ціну маски й видимих під нею вкладок.
- Існують DiagOffer.diagTrace, DiagScroll і DiagWatch. До лічильників додано player.drag, player.open, player.close. Прибрано лічильник body гілки, яка тепер не монтується закритою. Для перевірки використовувати player і timeline.body разом із подіями відкриття й закриття. Наявність міток не є результатом замірів.

## Потрібен макет

У частині 1 змін дизайну не запитано. Розмір кнопок зі знахідки №15 REPORT-STABILITY не змінювати. Випадки переповнення на реальному xLarge фіксувати окремо з рамкою та скриншотом.

## Далі

1. Наступний номер 17. Частина 2 — PhonePager, PagerScroller, TabSwipe, RootView, PlayerArtist, ArtistAboutViews, CollectionHeader. Почати з T005–T026, JANK P10/P12. На iOS 26+ обидва режими вже використовують PhonePager і системний dock. На iOS 18–25 класичний режим і на iOS 17 запасний шлях із TabView. Врахувати зміну видимості під час руху плеєра, зокрема відкладене перенаправлення на сторінку.
2. Частина 3 — панелі плеєра, підготовка черги, список із повторними id, тексти, меню. Зберегти спільний образ поточної пісні. Не дублювати 11/14. Перевірити раніше наявні затримки для меню і списку.
3. Частина 4 — усі інші екрани, включно з редактором Головної, списками, пошуком і рівністю. Частина 5 — вимірювання фонової роботи, у тому числі вкладок і MiniClock під відкритим плеєром. Частина 6 — звіт стабільності в заданому порядку, зокрема ArtistName та I18n. Частина 7 — повна серія на чистій базі, регресії та статус кожного рядка.
4. Не правити мікс, не додавати тексти, не змінювати дані. Один причинний механізм на один патч. Після кожної частини оновити ці чотири документи й ZIP та зупинитися.


## Стан CI

### Помилка компіляції бази 23980d7

**ДОВЕДЕНО.** У [PlayerController.swift, рядки 2280–2306](https://github.com/HeeIlI/Privacy-Music/blob/23980d765cb778203023ba75301551a96d457a1c/ios/PrivacyMusic/Player/PlayerController.swift#L2280-L2306) ідентифікатор saved спочатку позначає перевірку збереженого аналізу, потім знову оголошується в тому ж замиканні для налаштувань пари. Xcode на 2306:17 повідомив «invalid redeclaration of 'saved'». Об’єкт Git цього файлу збігається в обох версіях (ebb3cc77b4e34a5862203e98b20646e82e7772fd). Запуск був на сумі патчів. Окремої збірки чистої бази не було.

Це ділянка планування міксу, яку за умовами дозволено лише описати. Її не змінено навіть для тимчасового запуску. Інженеру міксу варто розвести імена цих локальних змінних і повторити перевірку після інтеграції. Не переносити новішу основу в серію 10–16 автоматично.

### Збірка і тести на GitHub

[GitHub Actions №395](https://github.com/HeeIlI/Privacy-Music/actions/runs/52116777325) на fccb6df, Xcode 26.6, Apple Swift 6.3.3, мовний режим Swift 5 у project.yml. Попередній запуск 52115337384 для 90c93f0 автоматично скасовано новим. Його не враховано.

- [Збірка Release](https://github.com/HeeIlI/Privacy-Music/actions/runs/52116777325/job/161154015858) завершилась помилкою компіляції. IPA не створено.
- [Симулятор UI](https://github.com/HeeIlI/Privacy-Music/actions/runs/52116777325/job/161154015560) мав ширину 393 pt. Запитані BasicsUITests, AnimationFilmTests, HomeEditUITests і QueueUITests. У повному ui-test.log та сама помилка до старту XCTest. Виконано 0 тестів. Цифри failures у підсумку xcodebuild стосуються команд збірки.
- [Збірка unit-тестів](https://github.com/HeeIlI/Privacy-Music/actions/runs/52116777325/job/161154015704) теж зупинилась у PlayerController.swift:2306. У test.log виконано 0 тестів. Порівняно повні журнали build.log, test.log та ui-test.log. Унікальна діагностика рівня error у Swift-файлах одна.

В інших повідомленнях компілятора є попередження щодо Sendable у Music/StreamResolver.swift:457, Music/MusicLibrary.swift:472 та невикористаного значення в UI/OfflineMusicView.swift:146. Ці місця поза змінами серії. Зупинка компіляції могла приховати інші помилки. Немає підтвердження успішної збірки патчів, старту або проходження нових тестів.
