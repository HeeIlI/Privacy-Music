# Переходи iOS 0.7.3 · частина 7

Оригінальні координати й докази прив’язані до патча 16. Висновок стосується механізму в коді. Вимірів на пристрої немає. Нові координати див. у NOTES.

Рядки після патча 16 на базі 23980d7. Шлях від ios/PrivacyMusic. Вказано функцію або обчислювану властивість. Один рядок описує один шлях, включно з поверненням тієї самої шторки. Для системного повернення і спільних компонентів механізм наведено один раз. Повторні використання компонента об’єднано.

**ДОВЕДЕНО** означає наявність тригера в коді. P позначає що перевіряти, помітність є оцінкою ризику. Статуси причин у JANK.md. Переривання, кадри й вартість Core Animation потребують пристрою.

- quick, standard, sheet, headingIn/Out, flight та ефекти належать PM. Для flight повний хід займає 0,42 с при звичайній швидкості, коротший залежить від залишку. Зменшення руху в хості дає згасання. Для інших компонентів діють їхні локальні перевірки.
- iOS означає системний перехід без заданої SwiftUI-кривої. SF означає ефект SF Symbols. Pager поєднує рух за пальцем та програмну прокрутку. PhoneFade задає прозорість і бере час із транзакції. Toast використовує PM.sheet, див. PlaybackIssueCard.swift, PhoneToastMessage.body. «Прямо» означає переміщення від жесту або частки.
- Системні меню, діалоги, кнопки, пошук і модальні вікна обліковано за шляхом відкриття. Довідкові рядки міксу поза межами патчів. Карта описує знайдені в коді шляхи. Динамічні комбінації можуть додати інші.


## Плеєр, кореневі екрани й вкладки

| № | Звідки → куди | Файл · функція | Запуск | Крива | Ризики | Помітність | ДОВЕДЕНО в коді | Стан |
|---|---|---|---|---|---|---|---|---|
| T001 | Запуск → вибір смаків | UI/RootView.swift:73 · RootContent.body | не завершено вступ | iOS | P4 P6 | висока | fullScreenCover не можна змахнути | не зроблено, бо перший запуск і відновлення стану смаків потребують чистого профілю в симуляторі |
| T002 | iPad → плеєр | UI/RootView.swift:78 · RootContent.body | міні | iOS | P1 P2 | середня | окремий cover для планшета | не зроблено, бо потрібні розміри і жести iPad |
| T003 | Картка → додати до плейлиста | UI/RootView.swift:81 · RootContent.body | вибір | iOS | P4 P8 | середня | власник шторки залежить від показу плеєра | не зроблено, бо потрібна перевірка фокусу поля й висоти системної шторки |
| T004 | Live Activity → плеєр | UI/RootView.swift:84 · RootContent.body | URL | flight | P11 | висока | перевірка пісні до відкриття | не зроблено, бо для зовнішнього виклику з Live Activity потрібен пристрій |
| T005 | Головна ↔ Медіатека | UI/RootView.swift:148 · RootContent.navigation | дотик, свайп | pager | P8 P10 | висока | вибір індексу 0/1 | виправлено, патч 17, 18, 60 |
| T006 | Медіатека ↔ Пошук | UI/RootView.swift:148 · RootContent.navigation | дотик, свайп | pager | P8 P10 | висока | вибір 1/2 | виправлено, патч 17, 18, 60 |
| T007 | Головна ↔ Пошук | UI/RootView.swift:148 · RootContent.navigation | дотик через сторінку | pager | P10 P12 | висока | перехід 0/2 | виправлено, патч 17, 18, 60 |
| T008 | Системні вкладки ↔ сусідня | UI/RootView.swift:176 · RootContent.tabs | TabView, TabSwipe | iOS | P10 | висока | запасна гілка iOS 17 та класична до 26 | не зроблено, бо на старих iOS потрібна зміна системної панелі |
| T009 | Головна → профіль | UI/RootView.swift:195 · RootContent.home | аватар | iOS | P1 P3 P4 P6 | середня | NavigationLink | не зроблено, бо аватар у 33 не гарантує правильного першого кадру всієї шапки |
| T010 | Головна → налаштування | UI/RootView.swift:201 · RootContent.home | шестерня | iOS | P4 P7 | середня | NavigationLink | було добре · заголовок задано синхронно |
| T011 | Будь-яка сторінка → назад або скасування | UI/RootView.swift:225 · PhoneBack.body | край, стрілка | iOS | P7 P10 | висока | toolbarRole editor, системний стек | не зроблено, бо для перевірки краю екрана та скасування pop потрібен системний жест |
| T012 | Помилка → вбудоване відео | UI/RootView.swift:245 · PlaybackFailureAlert.body | вибір | iOS | P11 P12 | середня | шторка embedded | не зроблено, бо перехід на резервне відео потребує відтворення збою в iOS |
| T013 | Пісня → офіційне відео | UI/RootView.swift:246 · PlaybackFailureAlert.body | officialTrack | iOS | P11 P12 | середня | показ лише активним власником | не зроблено, бо перехід на резервне відео потребує відтворення збою в iOS |
| T014 | Помилка → інша версія | UI/RootView.swift:249 · PlaybackFailureAlert.body | вибір | iOS | P6 P11 | середня | шторка alternative | не зроблено, бо перехід на резервне відео потребує відтворення збою в iOS |
| T015 | Екран ↔ повідомлення | UI/RootView.swift:263 · PlaybackFailureAlert.body | notice | standard | P10 | середня | накладка | не зроблено, бо потрібні заміри висоти й кадри появи повторного повідомлення |
| T016 | Екран ↔ картка збою | UI/RootView.swift:264 · PlaybackFailureAlert.body | failure | sheet | P10 | висока | зміна id | не зроблено, бо потрібні заміри висоти й кадри появи повторного повідомлення |
| T017 | Завантаження → сповіщення про збій | UI/RootView.swift:82 · RootContent.body | lastError | toast | P9 | середня | підйом над міні | не зроблено, бо потрібні заміри висоти й кадри появи повторного повідомлення |
| T018 | Сховище → повідомлення | UI/RootView.swift:83 · RootContent.body | storageError | toast | P9 | середня | спільне зміщення | не зроблено, бо потрібні заміри висоти й кадри появи повторного повідомлення |
| T019 | Незавершений свайп → найближча сторінка | UI/PhonePager.swift:131 · PhonePager.settle | спокій | standard | P10 | висока | scrollTo після перевірки положення | виправлено, патч 17, 18, 60 |
| T020 | Вкладка → вибрана сторінка | UI/PhonePager.swift:246 · PhonePager.scroll | тап | standard / UIScrollView | P8 P10 | висока | програмна прокрутка | виправлено, патч 17, 18, 60 |
| T021 | Індикатор → позиція пальця | UI/PhonePager.swift:348 · PhonePager.drag | перетягування | прямо, quick | P9 | середня | lifted і позиція | не зроблено, бо синхронність капсули й сторінки під пальцем потребує запису кадрів |
| T022 | Індикатор → вкладка | UI/PhonePager.swift:368 · PhonePager.drag | відпускання | standard | P10 | середня | завершення drag | не зроблено, бо синхронність капсули й сторінки під пальцем потребує запису кадрів |
| T023 | Закритий плеєр → виконавець | UI/PhonePager.swift:515 · CreditPush.body | router.credit | iOS | P6 P11 | висока | лише активний стек | виправлено, патч 19, 20 |
| T024 | Закритий плеєр → альбом | UI/PhonePager.swift:515 · CreditPush.body | router.credit | iOS | P6 P11 | висока | спільний маршрут | виправлено, патч 19, 20 |
| T025 | Класична iOS 26 ↔ сторінка | UI/PhonePager.swift:549 · SystemDock.tabs | тап або жест | pager | P10 P12 | висока | системний dock поверх стрічки | виправлено, патч 17, 18, 60 |
| T026 | Класична старіша iOS → інша вкладка | UI/TabSwipe.swift:28 · Probe.panned | кінець pan | iOS | P10 | середня | працює на ended | не зроблено, бо на старих iOS потрібна зміна системної панелі |
| T027 | Міні → великий | UI/PlayerHost.swift:59 · PlayerTransition.settle | дотик | flight | P6 P7 P9 P11 | висока | поточна частка → 1 | виправлено, патч 12–16, 55, 59 |
| T028 | Великий → міні | UI/PlayerHost.swift:59 · PlayerTransition.settle | кнопка або Escape | flight | P6 P7 P9 P11 | висока | та сама частка → 0 | виправлено, патч 12–16, 55, 59 |
| T029 | Міні → підйом пальцем | UI/PlayerHost.swift:34 · PlayerTransition.drag | вертикальний drag | прямо | P9 P10 | висока | відстань від захоплення | виправлено, патч 12–16, 55, 59 |
| T030 | Великий → опускання пальцем | UI/PlayerHost.swift:34 · PlayerTransition.drag | вертикальний drag | прямо | P9 P10 | висока | віднімання dy | виправлено, патч 12–16, 55, 59 |
| T031 | Жест → вибраний край | UI/PlayerHost.swift:50 · PlayerTransition.endDrag | відпускання | flight | P10 | висока | поріг і швидкість | виправлено, патч 12–16, 55, 59 |
| T032 | Перерваний drag → вихідний стан | UI/PlayerHost.swift:55 · PlayerTransition.cancelDrag | скасування | flight | P10 | висока | збережено shown | виправлено, патч 12–16, 55, 59 |
| T033 | Неповний хід → зворотний | UI/PlayerHost.swift:59 · PlayerTransition.settle | новий дотик | flight | P10 | висока | попередній link інвалідовано | виправлено, патч 12–16, 55, 59 |
| T034 | Міні ↔ великий без зсуву | UI/PlayerHost.swift:151 · PlayerGrowth.body | Reduce Motion | згасання 0,2 | P7 | висока | форма стала, міняється alpha | виправлено, патч 12–16 |
| T035 | Великий → від’єднаний | UI/PlayerHost.swift:123 · PlayerHost.body | кінець закриття | identity | P1 P2 P12 | висока | mounted керує всією гілкою | виправлено, патч 11 |
| T036 | Міні ↔ назва та транспорт | UI/PlayerHost.swift:228 · PlayerMatch.body | частка | прямо | P7 P9 | висока | масштаб та зсув від глобальних рамок | виправлено, патч 13, 16, 59 |
| T037 | Міні → сусідня пісня | UI/PlayerViews.swift:84 · MiniPlayer.swipe | свайп вбік | за станом | P6 P11 | висока | next / previous | не зроблено, бо одночасність зміни звуку, фону й назви не виміряна |
| T038 | Play ↔ pause | UI/PlayerViews.swift:199 · PlayPauseButton.body | стан плеєра | quick + SF | P1 | висока | заміна символу | не зроблено, бо треба перевірити швидкий повтор та Зменшення руху в iOS |
| T039 | Буферизація ↔ індикатор | UI/PlayerViews.swift:215 · PlayPauseButton.body | очікування | quick + spin | P12 | середня | стан loading | не зроблено, бо треба перевірити швидкий повтор та Зменшення руху в iOS |
| T040 | Планшет → черга | UI/PlayerViews.swift:262 · NowPlayingView.tablet | кнопка | iOS | P1 P8 | середня | showQueue | не зроблено, бо потрібні розміри і жести iPad |
| T041 | Планшет → текст | UI/PlayerViews.swift:263 · NowPlayingView.tablet | кнопка | iOS | P2 | середня | showLyrics | не зроблено, бо потрібні розміри і жести iPad |
| T042 | Планшет → еквалайзер | UI/PlayerViews.swift:264 · NowPlayingView.tablet | кнопка | iOS | P1 | середня | showEq | не зроблено, бо потрібні розміри і жести iPad |
| T043 | Планшет → плейлист | UI/PlayerViews.swift:265 · NowPlayingView.tablet | додавання | iOS | P4 | середня | addToPlaylist | не зроблено, бо потрібні розміри і жести iPad |
| T044 | Пісня → інша назва | UI/PhonePlayer.swift:95 · PhonePlayer.body | current.id | quick | P11 | висока | ідентичність блока за id | не зроблено, бо одночасність зміни звуку, фону й назви не виміряна |
| T045 | Старий фон → новий | UI/PhonePlayer.swift:198 · PhonePlayer.backdrop | готова картинка | standard | P6 P7 | висока | розмиття та градієнт | не зроблено, бо одночасність зміни звуку, фону й назви не виміряна |
| T046 | Мініобкладинка ↔ велика | UI/PhonePlayer.swift:212 · PhonePlayer.openingCover | рух хоста | прямо | P6 P7 P9 | висока | роль OpeningCover | виправлено, патч 14 |
| T047 | Обкладинка → перегляд | UI/PhonePlayer.swift:147 · PhonePlayer.body | тап | iOS | P6 | середня | зафіксована картинка | було добре · перегляд використовує передане зображення, масштаб змінює UIScrollView |
| T048 | Плеєр → дії | UI/PhonePlayer.swift:150 · PhonePlayer.body | три крапки | iOS | P11 | висока | окрема гілка actions | виправлено, патч 24 |
| T049 | Плеєр → вибір виконавця | UI/PhonePlayer.swift:150 · PhonePlayer.body | натискання імені | iOS | P4 P6 | середня | гілка credit | виправлено, патч 19, 20 |
| T050 | Плеєр → додати до плейлиста | UI/PhonePlayer.swift:162 · PhonePlayer.body | вибір | iOS | P8 P10 | середня | прив’язка до активного власника | не зроблено, бо потрібна перевірка фокусу поля й висоти системної шторки |
| T051 | Плеєр → мікс | UI/PhonePlayer.swift:166 · PhonePlayer.body | пігулка | iOS | P11 | середня | показ MixSheet, без правок | виправлено, патч 19 |
| T052 | Дії → виконавець або альбом у вкладці | UI/PhonePlayer.swift:232 · PhonePlayer.openInTab | вибір | iOS | P10 P11 | висока | закриття перед router, затримка для меню | виправлено, патч 19, 20 |
| T053 | Дії → інформація | UI/PhonePlayer.swift:154 · PhonePlayer.body | вибір | sheet | P10 P11 | середня | відкладений показ | виправлено, патч 19 |
| T054 | Обкладинка ↔ черга | UI/PhonePlayer.swift:655 · PhonePlayer.show | кнопка | sheet | P1 P4 P8 P10 | висока | мала комірка і список | виправлено, патч 23, 56, 59 |
| T055 | Обкладинка ↔ текст | UI/PhonePlayer.swift:655 · PhonePlayer.show | кнопка або авто | sheet | P2 P6 P10 | висока | заміна media | виправлено, патч 23, 56, 59 |
| T056 | Обкладинка ↔ Схожі | UI/PhonePlayer.swift:655 · PhonePlayer.show | панель | sheet | P4 P10 | середня | спільна зміна panel | виправлено, патч 23, 56, 59 |
| T057 | Черга ↔ Схожі | UI/PhonePlayer.swift:655 · PhonePlayer.show | сегмент | quick + heading | P4 P8 P10 | висока | обидва списки в ZStack | виправлено, патч 23, 56, 59 |
| T058 | Текст ↔ черга | UI/PhonePlayer.swift:655 · PhonePlayer.show | кнопки | sheet + quick | P8 P10 | висока | зміна panel | виправлено, патч 23, 56, 59 |
| T059 | Текст ↔ Схожі | UI/PhonePlayer.swift:655 · PhonePlayer.show | перемикання | sheet + quick | P4 P10 | середня | ідентичність за panel | виправлено, патч 23, 56, 59 |
| T060 | Інформація ↔ інша панель | UI/PhonePlayer.swift:655 · PhonePlayer.show | кнопка | sheet | P4 P10 | середня | перемикання без польоту | виправлено, патч 23, 56, 59 |
| T061 | Панель → велика обкладинка | UI/PhonePlayer.swift:415 · PhonePlayer.heading | свайп заголовка | sheet | P9 P10 | висока | show nil | виправлено, патч 23, 56, 59 |
| T062 | Черга ↔ зміна порядку | UI/PhonePlayer.swift:493 · PhonePlayer.queueBar | кнопка, Готово | standard | P4 P8 | висока | queueEditing | виправлено, патч 21, 22 |
| T063 | Неактивний мікс ↔ активна рамка | UI/PhonePlayer.swift:539 · PhonePlayer.transport | mixing | standard | P7 | середня | обведення з тінню | не зроблено, бо логіка міксу захищена |
| T064 | Неактивна ↔ активна кнопка | UI/PhonePlayer.swift:606 · PhonePlayer.bottomIcon | вибір | quick | P10 | низька | стан active | не зроблено, бо треба перевірити швидкий повтор та Зменшення руху в iOS |
| T065 | Повтор → наступний режим | UI/PhonePlayer.swift:622 · PhonePlayer.repeatButton | тап | quick + SF | P1 | низька | repeatMode | не зроблено, бо треба перевірити швидкий повтор та Зменшення руху в iOS |
| T066 | Звичайний ↔ випадковий порядок | UI/PhonePlayer.swift:631 · PhonePlayer.shuffle | тап | quick | P1 P11 | середня | shuffled | не зроблено, бо треба перевірити швидкий повтор та Зменшення руху в iOS |
| T067 | Попередня якість → детальна | UI/PlayerCoverCarousel.swift:36 · PlayerPicture.body | готове фото | quick | P6 | висока | перехід за ідентичністю UIImage | не зроблено, бо треба перевірити швидкий повтор та Зменшення руху в iOS |
| T068 | Обкладинка ↔ сусідня | UI/PlayerCoverCarousel.swift:170 · PlayerCoverCarousel.swipe | drag / повернення | прямо + standard | P4 P6 P9 | висока | зсуви вікна | виправлено, патч 25, 54, 61 |
| T069 | Обкладинка → нова пісня | UI/PlayerCoverCarousel.swift:187 · PlayerCoverCarousel.swipe | горизонтальний кидок | standard | P10 P11 | висока | select і відкладене load | виправлено, патч 25, 54, 61 |
| T070 | Грає ↔ пауза | UI/PlayerCoverCarousel.swift:209 · PlayerCoverCarousel.cover | isPlaying | sheet | P6 P9 | висока | масштаб 1 або 0,86 | не зроблено, бо треба перевірити швидкий повтор та Зменшення руху в iOS |
| T071 | Шкала ↔ утримання | UI/PhonePlayerTimeline.swift:55 · PhonePlayerTimeline.body | drag | standard | P2 P9 | висока | висота 6 або 14 | виправлено, патч 26 |
| T072 | Поточна позиція → обрана | UI/PhonePlayerTimeline.swift:97 · PhonePlayerTimeline.gesture | дотик, drag | прямо | P2 P11 | висока | відносна зміна, seek | виправлено, патч 26 |
| T073 | Тиша ↔ пульсація | UI/PhonePlayerTimeline.swift:90 · PhonePlayerTimeline.track | буферизація | pulse | P12 | низька | phaseAnimator | не зроблено, бо треба перевірити швидкий повтор та Зменшення руху в iOS |
| T074 | Завантаження ↔ картинка або помилка | UI/PhonePlayerArt.swift:42 · PhonePlayerArt.body | відповідь | standard | P6 | середня | failed | не зроблено, бо потрібна перевірка Фото, дозволів і кадрування на iOS |
| T075 | Фото ↔ збільшення | UI/PhonePlayerArt.swift:129 · ArtworkScroller.zoomAtTap | подвійний тап, pinch | UIScrollView | P6 | середня | zoomAtTap | було добре · перегляд використовує передане зображення, масштаб змінює UIScrollView |
| T076 | Збереження → Фото або помилка | UI/PhonePlayerArt.swift:35 · PhonePlayerArt.body | кнопка | opacity / iOS | P6 | низька | saved та alert | не зроблено, бо потрібна перевірка Фото, дозволів і кадрування на iOS |
| T077 | Оцінка ↔ знята оцінка | UI/PhonePlayerActions.swift:44 · PhonePlayerRating.body | дотик | quick + SF | P10 | низька | заміна символу | не зроблено, бо треба перевірити швидкий повтор та Зменшення руху в iOS |
| T078 | Таймер ↔ варіанти | UI/PhonePlayerActions.swift:60 · PhoneSleepRow.body | розкриття, вибір | standard | P1 P9 | середня | open | не зроблено, бо пріоритет довгого натискання, фокус і згортання меню визначає iOS |
| T079 | Дія → підтвердження | UI/PhonePlayerActions.swift:146 · PhoneDownloadButton.body | тап | iOS | P11 | середня | confirmationDialog | не зроблено, бо пріоритет довгого натискання, фокус і згортання меню визначає iOS |
| T080 | Дії → пристрої | UI/PhonePlayerActions.swift:219 · PhonePlayerActions.body | вибір | iOS | P11 | середня | NavigationLink | не зроблено, бо пріоритет довгого натискання, фокус і згортання меню визначає iOS |
| T081 | Дії → сторінка авторства | UI/PhonePlayerActions.swift:240 · PhonePlayerActions.body | вибір | iOS | P6 P10 | середня | credit | виправлено, патч 19, 20 |
| T082 | Дії → еквалайзер | UI/PhonePlayerActions.swift:241 · PhonePlayerActions.body | вибір | iOS | P1 | середня | equalizer | не зроблено, бо пріоритет довгого натискання, фокус і згортання меню визначає iOS |
| T083 | Дії → додавання | UI/PhonePlayerActions.swift:242 · PhonePlayerActions.body | вибір | iOS | P8 P10 | середня | sheet з Binding | не зроблено, бо потрібна перевірка фокусу поля й висоти системної шторки |
| T084 | Рядок → дії | UI/PhonePlayerPanels.swift:75 · PhonePlayerQueue.queueRow | утримання | iOS | P11 | середня | contextMenu | не зроблено, бо пріоритет довгого натискання, фокус і згортання меню визначає iOS |
| T085 | Пісня → видалена | UI/PhonePlayerPanels.swift:106 · PhonePlayerQueue.remove | свайп | standard | P4 P8 P10 | висока | remove і запам’ятовування | не зроблено, бо позицію List при зміні видимих рядків треба перевірити в русі |
| T086 | Список ↔ перестановка | UI/PhonePlayerPanels.swift:128 · PhonePlayerQueue.list | режим | standard | P4 P8 | висока | зміна списку | виправлено, патч 22 |
| T087 | Черга → новий склад | UI/PhonePlayerPanels.swift:200 · PhonePlayerQueue.queueList | count, autoplayFrom | standard | P4 P8 P10 | висока | кілька animation | виправлено, патч 21 |
| T088 | Попередній → активний рядок | UI/PhonePlayerPanels.swift:202 · PhonePlayerQueue.queueList | index | standard | P11 | висока | транзакція всього списку | виправлено, патч 21 |
| T089 | Відкриття → збережена позиція | UI/PhonePlayerPanels.swift:210 · PhonePlayerQueue.queueList | поява | scrollTo | P4 P8 | середня | поточний або верхній рядок | виправлено, патч 38 |
| T090 | Далеко → зараз грає | UI/PhonePlayerPanels.swift:228 · PhonePlayerQueue.queueList | кнопка | standard | P4 P5 | висока | повторна побудова id | виправлено, патч 38 |
| T091 | Видалення → повернення | UI/PhonePlayerPanels.swift:250 · PhonePlayerQueue.body | кнопка | standard | P4 P8 P10 | висока | restore | не зроблено, бо позицію List при зміні видимих рядків треба перевірити в русі |
| T092 | Поточний поза екраном ↔ вказівник | UI/PhonePlayerPanels.swift:265 · PhonePlayerQueue.body | прокрутка | quick | P8 | середня | away | не зроблено, бо позицію List при зміні видимих рядків треба перевірити в русі |
| T093 | Черга → мікс | UI/PhonePlayerPanels.swift:277 · PhonePlayerQueue.body | вибір | iOS | P11 | середня | mixPanel | не зроблено, бо логіка міксу захищена |
| T094 | Черга → підтвердження очищення | UI/PhonePlayerPanels.swift:315 · PhoneQueueActions.body | тап | iOS | P4 P11 | середня | діапазон після поточної | не зроблено, бо позицію List при зміні видимих рядків треба перевірити в русі |
| T095 | Схожі → вибір або помилка | UI/PhonePlayerPanels.swift:450 · PhonePlayerRelated.body | відповідь, повтор | standard | P4 P8 | середня | failed і loading | не зроблено, бо для першого кадру і помилки відповіді потрібен сценарій з мережею та без неї |
| T096 | Інформація → деталі | UI/PhonePlayerPanels.swift:569 · PhonePlayerInfo.body | відповідь | standard | P4 P9 | середня | details | не зроблено, бо для першого кадру і помилки відповіді потрібен сценарій з мережею та без неї |
| T097 | Деталі → коментарі | UI/PhonePlayerPanels.swift:570 · PhonePlayerInfo.body | запит | standard | P8 P9 | середня | comments | не зроблено, бо для першого кадру і помилки відповіді потрібен сценарій з мережею та без неї |
| T098 | Опис ↔ повністю | UI/PhonePlayerPanels.swift:646 · PhonePlayerInfo.remoteInfo | кнопка | standard | P4 P9 | середня | expanded | не зроблено, бо для першого кадру і помилки відповіді потрібен сценарій з мережею та без неї |
| T099 | Рядок → піднята картка | UI/PhoneQueueReorder.swift:206 · PhoneQueueReorderList.dragGesture | утримання, drag | quick + прямо | P4 P8 P9 | висока | зсув поверх списку | виправлено, патч 22 |
| T100 | Сусіди → нові місця | UI/PhoneQueueReorder.swift:135 · PhoneQueueReorderList.element | нова ціль | standard | P8 P10 | висока | зсуви й прозорість | виправлено, патч 22 |
| T101 | Картка → місце або скасування | UI/PhoneQueueReorder.swift:224 · PhoneQueueReorderList.finish | відпускання | standard | P8 P10 | висока | finish, cancel | виправлено, патч 22 |
| T102 | Край → наступний рядок | UI/PhoneQueueReorder.swift:265 · PhoneQueueReorderList.scroll | утримання | edgeScroll | P8 P10 | висока | scrollTo | не зроблено, бо позицію List при зміні видимих рядків треба перевірити в русі |
| T103 | Запит → слова або помилка | UI/PhonePlayerLyrics.swift:311 · PhonePlayerLyrics.body | відповідь | standard | P2 P4 P8 | висока | кілька тригерів | не зроблено, бо для першого кадру і помилки відповіді потрібен сценарій з мережею та без неї |
| T104 | Запит дозволу → текст | UI/PhonePlayerLyrics.swift:313 · PhonePlayerLyrics.body | вибір | standard | P10 | середня | askLRCLib | не зроблено, бо для першого кадру і помилки відповіді потрібен сценарій з мережею та без неї |
| T105 | Текст → імпорт або помилка | UI/PhonePlayerLyrics.swift:316 · PhonePlayerLyrics.body | файл | iOS | P4 | середня | fileImporter, alert | не зроблено, бо для першого кадру і помилки відповіді потрібен сценарій з мережею та без неї |
| T106 | Текст → підтвердження | UI/PhonePlayerLyrics.swift:326 · PhonePlayerLyrics.body | меню | iOS | P4 | низька | confirmationDialog | не зроблено, бо для першого кадру і помилки відповіді потрібен сценарій з мережею та без неї |
| T107 | Текст ↔ налаштування | UI/PhonePlayerLyrics.swift:546 · PhonePlayerLyrics.controls | кнопка | standard | P9 P10 | середня | show | виправлено, патч 27 |
| T108 | Рядок → наступний | UI/PhonePlayerLyrics.swift:691 · PhonePlayerLyrics.lines | годинник | sheet / без руху | P2 P8 P10 | висока | транзакція scrollTo | було добре · окремий LyricClock та активний рядок |
| T109 | Ручна прокрутка → слідування | UI/PhonePlayerLyrics.swift:702 · PhonePlayerLyrics.lines | тап | quick | P2 P8 | середня | follow | не зроблено, бо треба звірити повернення до активного рядка з позицією звуку |
| T110 | Слово → підсвічене | UI/PhonePlayerLyrics.swift:783 · ProgressiveLine.body | час | TimelineView | P2 P7 P12 | висока | пауза за станом | виправлено, патч 35 |
| T111 | Мікс → редактор | UI/MixSheet.swift:35 · MixSheet.body | тап | iOS | P1 P11 | висока | лише інвентаризація | не зроблено, бо захищений мікс |
| T112 | Рядок → виділений | UI/MixSheet.swift:159 · MixSheet.tapChip | вибір | quick | P10 | середня | highlighted | не зроблено, бо захищений мікс |
| T113 | Хвиля ↔ масштаб | UI/MixEditor.swift:349 · MixEditor.stage | pinch | прямо | P7 P9 | висока | MagnifyGesture | не зроблено, бо захищений мікс |
| T114 | Ручка → час | UI/MixEditor.swift:620 · MixEditor.dragGesture | drag | прямо | P7 P9 | висока | DragGesture | не зроблено, бо захищений мікс |
| T115 | Панель ↔ повна | UI/MixEditor.swift:777 · MixEditor.folded | тап, drag | standard | P9 P10 | висока | expanded | не зроблено, бо захищений мікс |
| T116 | Порожня колонка → факти | Player/Transitions/MixFacts.swift:110 · MixFactsColumn.body | зміна ключа | локальна easeOut | P3 | низька | виняток за межами дозволених правок | не зроблено, бо захищений мікс |

## Вміст, списки та профіль

| № | Звідки → куди | Файл · функція | Запуск | Крива | Ризики | Помітність | ДОВЕДЕНО в коді | Стан |
|---|---|---|---|---|---|---|---|---|
| T117 | Заглушка → фото | UI/MusicViews.swift:48 · RemoteImage.body | завантаження | quick / standard | P6 | висока | picture з preview | виправлено, патч 20 |
| T118 | Рядок ↔ активний | UI/MusicViews.swift:125 · SongRow.body | нова пісня | SF | P1 P3 | середня | variableColor | не зроблено, бо частоту перемальовування variableColor потрібно виміряти на активному рядку |
| T119 | Картка → альбом | UI/MusicViews.swift:282 · ItemLink.body | тап | iOS | P4 P6 P8 | висока | MusicRoute.album | виправлено, патч 20 |
| T120 | Картка → плейлист | UI/MusicViews.swift:284 · ItemLink.body | тап | iOS | P4 P6 P8 | висока | MusicRoute.playlist | виправлено, патч 20 |
| T121 | Картка → виконавець | UI/MusicViews.swift:289 · ItemLink.body | тап | iOS | P4 P6 | висока | artist або performer | виправлено, патч 20 |
| T122 | Головна ↔ ще полиці | UI/MusicViews.swift:488 · HomeView.phoneHome | тап | standard | P4 P8 | середня | showMore | не зроблено, бо 29–31 не перевіряють висоту та хитання сусідніх карток |
| T123 | Головна → дані або збій | UI/MusicViews.swift:500 · HomeView.phoneHome | відповідь | standard | P4 P6 P8 | висока | loading | не зроблено, бо для першого кадру і помилки відповіді потрібен сценарій з мережею та без неї |
| T124 | Пошук ↔ історія | UI/MusicViews.swift:678 · SearchView.body | фокус, очищення | iOS | P4 P8 | середня | список запитів | виправлено, патч 34 |
| T125 | Пошук → результати, порожньо або збій | UI/MusicViews.swift:731 · SearchView.body | відповідь | standard | P4 P8 P9 | висока | loading | виправлено, патч 34 |
| T126 | Поле ↔ клавіатура | UI/MusicViews.swift:739 · SearchView.body | фокус або скасування | iOS | P9 P10 | висока | searchable | не зроблено, бо перехід фокусу клавіатури й її inset потребують симулятора |
| T127 | Результат → власний плейлист | UI/MusicViews.swift:807 · SearchView.localPlaylist | тап | iOS | P4 P8 | середня | UserPlaylistView | не зроблено, бо перехід фокусу клавіатури й її inset потребують симулятора |
| T128 | Запит → підказки | UI/MusicViews.swift:911 · SearchView.searchRows | введення | за станом | P4 P8 | висока | rows з id за текстом | виправлено, патч 53 |
| T129 | Сторінка → дані або помилка | UI/MusicViews.swift:1051 · BrowsePageView.body | відповідь | standard | P4 P6 P9 | висока | перевірка page | виправлено, патч 20 |
| T130 | Сторінка → повідомлення | UI/MusicViews.swift:1081 · BrowsePageView.body | notice | toast | P9 | низька | phoneToast | не зроблено, бо потрібні заміри висоти й кадри появи повторного повідомлення |
| T131 | Дія сторінки → інший значок | UI/MusicViews.swift:1203 · BrowsePageView.circle | стан | quick + SF | P10 | низька | symbol | не зроблено, бо 43 скасовує застарілу команду відтворення, зміна символу лишилася |
| T132 | Пісня → меню з прев’ю | UI/MenuPreview.swift:54 · View.phoneSongMenu | утримання | iOS | P6 P11 | висока | SongMenu | не зроблено, бо пріоритет довгого натискання, фокус і згортання меню визначає iOS |
| T133 | Картка → меню з прев’ю | UI/MenuPreview.swift:61 · View.phoneItemMenu | утримання | iOS | P6 P11 | висока | ItemMenu | не зроблено, бо пріоритет довгого натискання, фокус і згортання меню визначає iOS |
| T134 | Головна ↔ редагування | UI/PhoneTasteHome.swift:128 · PhoneTasteHome.body | утримання, Готово | standard | P4 P7 P8 P10 | висока | editing | не зроблено, бо 29–31 не перевіряють висоту та хитання сусідніх карток |
| T135 | Завантаження → полиці або збій | UI/PhoneTasteHome.swift:136 · PhoneTasteHome.body | відповідь | standard | P4 P6 P8 | висока | loading | виправлено, патч 31 |
| T136 | Полиці → нові рекомендації | UI/PhoneTasteHome.swift:220 · PhoneTasteHome.updateButton | оновлення | standard | P4 P8 P10 | висока | update | виправлено, патч 31 |
| T137 | Мікс → меню | UI/PhoneTasteHome.swift:349 · PhoneTasteHome.mixCard | утримання | iOS | P6 P11 | середня | contextMenu | не зроблено, бо логіка міксу захищена |
| T138 | Плитка → меню | UI/PhoneTasteHome.swift:407 · PhoneTasteHome.quickAccess | утримання | iOS | P6 P11 | середня | contextMenu | не зроблено, бо пріоритет довгого натискання, фокус і згортання меню визначає iOS |
| T139 | Плитка → вподобані | UI/PhoneTasteHome.swift:426 · PhoneTasteHome.tileLink | тап | iOS | P4 P8 | середня | LikedSongs | не зроблено, бо потрібна перевірка першого кадру для порожньої та великої бібліотеки |
| T140 | Плитка → завантажені | UI/PhoneTasteHome.swift:428 · PhoneTasteHome.tileLink | тап | iOS | P4 P8 | середня | Downloads | не зроблено, бо потрібна перевірка першого кадру для порожньої та великої бібліотеки |
| T141 | Плитка → історія | UI/PhoneTasteHome.swift:430 · PhoneTasteHome.tileLink | тап | iOS | P3 P8 | середня | History | не зроблено, бо потрібна перевірка першого кадру для порожньої та великої бібліотеки |
| T142 | Плитка → плейлист | UI/PhoneTasteHome.swift:432 · PhoneTasteHome.tileLink | тап | iOS | P4 P8 | середня | UserPlaylist | не зроблено, бо потрібна перевірка першого кадру для порожньої та великої бібліотеки |
| T143 | Плитка → сторінка каталогу | UI/PhoneTasteHome.swift:434 · PhoneTasteHome.tileLink | тап | iOS | P4 P6 | середня | BrowsePage | не зроблено, бо потрібна перевірка першого кадру для порожньої та великої бібліотеки |
| T144 | Плитка → виконавець | UI/PhoneTasteHome.swift:436 · PhoneTasteHome.tileLink | тап | iOS | P4 P8 | середня | NavigationLink | не зроблено, бо потрібна перевірка першого кадру для порожньої та великої бібліотеки |
| T145 | Швидкий вибір → нові треки | UI/PhoneTasteHome.swift:524 · PhoneTasteHome.quickPicks | оновлення | без інтерполяції id | P4 P8 | висока | animation nil для tracks | виправлено, патч 31 |
| T146 | Головна → виконавець | UI/PhoneTasteHome.swift:539 · PhoneTasteHome.artistRow | тап | iOS | P4 P6 | середня | MusicRoute | не зроблено, бо потрібна перевірка першого кадру для порожньої та великої бібліотеки |
| T147 | Чернетка → початкова | UI/HomeEditMode.swift:23 · HomeEditBar.body | скидання | standard | P4 P10 | середня | session.reset | не зроблено, бо 29–31 не перевіряють висоту та хитання сусідніх карток |
| T148 | Чернетка → збережена | UI/HomeEditMode.swift:33 · HomeEditBar.body | Готово | standard | P4 P11 | висока | session.finish | було добре · запис змінених ключів при завершенні |
| T149 | Видалене → повернене | UI/HomeEditMode.swift:62 · HomeEditUndoNote.body | кнопка | standard | P8 P10 | середня | restore | не зроблено, бо потрібні заміри висоти й кадри появи повторного повідомлення |
| T150 | Дія ↔ примітка повернення | UI/HomeEditMode.swift:80 · HomeEditUndoNote.body | зміна сесії | standard | P9 | середня | перехід opacity | не зроблено, бо потрібні заміри висоти й кадри появи повторного повідомлення |
| T151 | Плитка або секція → дії | UI/HomeEditMode.swift:151 · HomeEditContent.body | тап | iOS | P8 P9 | середня | selected | не зроблено, бо пріоритет довгого натискання, фокус і згортання меню визначає iOS |
| T152 | Редактор → нова плитка | UI/HomeEditMode.swift:152 · HomeEditContent.body | додати | iOS | P6 P9 | середня | HomePinSheet | не зроблено, бо 29–31 не перевіряють висоту та хитання сусідніх карток |
| T153 | Плитка → видалена | UI/HomeEditMode.swift:226 · HomeEditContent.minus | мінус | standard | P4 P8 | середня | action | не зроблено, бо 29–31 не перевіряють висоту та хитання сусідніх карток |
| T154 | Плитка ↔ інший розмір | UI/HomeEditMode.swift:244 · HomeEditContent.resize | вибір | standard | P8 P9 | висока | зміна draft | не зроблено, бо 29–31 не перевіряють висоту та хитання сусідніх карток |
| T155 | Приховане → видиме | UI/HomeEditMode.swift:372 · HomeEditContent.chip | чип | standard | P4 P8 | середня | зміна draft | не зроблено, бо 29–31 не перевіряють висоту та хитання сусідніх карток |
| T156 | Картка → піднята | UI/HomeEditMode.swift:406 · HomeEditContent.lift | утримання | quick | P7 P9 | висока | lift | виправлено, патч 29, 30 |
| T157 | Картка → позиція пальця | UI/HomeEditMode.swift:412 · HomeEditContent.move | drag | прямо | P4 P8 P9 | висока | move та retarget | виправлено, патч 29, 30 |
| T158 | Сусіди → перестановка | UI/HomeEditMode.swift:432 · HomeEditContent.retarget | нова комірка | standard | P4 P8 P10 | висока | retarget | виправлено, патч 29, 30 |
| T159 | Картка → відпущена | UI/HomeEditMode.swift:443 · HomeEditContent.drop | відпускання | standard | P7 P9 | висока | drop | виправлено, патч 29, 30 |
| T160 | Плитка → сусідня комірка | UI/HomeEditMode.swift:485 · HomeEditContent.step | крок | standard | P8 P9 | середня | step id | виправлено, патч 29, 30 |
| T161 | Секція → нова позиція | UI/HomeEditMode.swift:489 · HomeEditContent.step | крок | standard | P8 P9 | середня | step section | виправлено, патч 29, 30 |
| T162 | Спокій ↔ хитання | UI/HomeEditMode.swift:652 · HomeWobble.body | редагування | wobble | P7 P12 | висока | phaseAnimator | не зроблено, бо 29–31 не перевіряють висоту та хитання сусідніх карток |
| T163 | Варіант → закріплена плитка | UI/HomeEditor.swift:67 · HomePinSheet.row | вибір | standard | P4 P8 | середня | зміна стану | не зроблено, бо 29–31 не перевіряють висоту та хитання сусідніх карток |
| T164 | Медіатека → вподобані | UI/LibraryHome.swift:98 · LibraryHome.chips | тап | iOS | P4 P8 | середня | chip | не зроблено, бо 32 стосується початкового порядку плейлиста, час побудови окремих груп не виміряно |
| T165 | Медіатека → завантажені | UI/LibraryHome.swift:99 · LibraryHome.chips | тап | iOS | P4 P8 | середня | chip | не зроблено, бо потрібна перевірка першого кадру для порожньої та великої бібліотеки |
| T166 | Медіатека → плейлисти | UI/LibraryHome.swift:100 · LibraryHome.chips | тап | iOS | P4 P8 | висока | chip | не зроблено, бо потрібна перевірка першого кадру для порожньої та великої бібліотеки |
| T167 | Медіатека → альбоми | UI/LibraryHome.swift:101 · LibraryHome.chips | тап | iOS | P4 P6 | висока | LibraryGroups | не зроблено, бо потрібна перевірка першого кадру для порожньої та великої бібліотеки |
| T168 | Медіатека → виконавці | UI/LibraryHome.swift:104 · LibraryHome.chips | тап | iOS | P4 P6 | висока | LibraryGroups | не зроблено, бо потрібна перевірка першого кадру для порожньої та великої бібліотеки |
| T169 | Медіатека → колекція | UI/LibraryHome.swift:105 · LibraryHome.chips | тап | iOS | P4 P8 | висока | LibraryGroupPage | не зроблено, бо 32 стосується початкового порядку плейлиста, час побудови окремих груп не виміряно |
| T170 | Медіатека → на пристрої | UI/LibraryHome.swift:109 · LibraryHome.chips | тап | iOS | P4 P8 | середня | onDevice | не зроблено, бо потрібна перевірка першого кадру для порожньої та великої бібліотеки |
| T171 | Полиця → плейлист | UI/LibraryHome.swift:174 · LibraryHome.playlists | тап | iOS | P4 P8 | середня | UserPlaylist | виправлено, патч 32 |
| T172 | Полиця → виконавець | UI/LibraryHome.swift:190 · LibraryHome.performers | тап | iOS | P4 P6 | середня | LibraryGroupPage | не зроблено, бо потрібна перевірка першого кадру для порожньої та великої бібліотеки |
| T173 | Чип → обчислений колір | UI/LibraryHome.swift:248 · LibraryChipLabel.body | фото | quick | P6 P7 | середня | tone | не зроблено, бо потрібна оцінка вартості колірної вибірки |
| T174 | Виконавець → колір портрета | UI/LibraryHome.swift:405 · LibraryArtistCard.body | фото | quick | P6 P7 | середня | tone | не зроблено, бо потрібна оцінка вартості колірної вибірки |
| T175 | Локальні → вибір файлів | UI/LibraryView.swift:27 · LibraryView.body | імпорт | iOS | P4 P11 | середня | fileImporter | не зроблено, бо файловий діалог і відновлення з копії потребують iOS |
| T176 | Імпорт → результат | UI/LibraryView.swift:37 · LibraryView.body | бібліотека | standard | P4 P8 P9 | середня | накладка | не зроблено, бо файловий діалог і відновлення з копії потребують iOS |
| T177 | Медіатека → налаштування | UI/LibraryView.swift:57 · LibraryView.phoneLibrary | тап | iOS | P4 | середня | SettingsView | було добре · назву екрана задано до завершення асинхронного завантаження |
| T178 | Медіатека → історія | UI/LibraryView.swift:126 · LibraryView.historyLink | тап | iOS | P3 P8 | середня | History | не зроблено, бо потрібна перевірка першого кадру для порожньої та великої бібліотеки |
| T179 | Медіатека → статистика | UI/LibraryView.swift:132 · LibraryView.statisticsLink | тап | iOS | P3 P4 | середня | Stats | було добре · назву екрана задано до завершення асинхронного завантаження |
| T180 | Медіатека → черга | UI/LibraryView.swift:138 · LibraryView.queueLink | тап | iOS | P1 P8 | середня | QueueView | не зроблено, бо потрібна перевірка першого кадру для порожньої та великої бібліотеки |
| T181 | Локальна пісня → дії зліва | UI/LibraryView.swift:172 · ImportedTrackRows.body | свайп | iOS | P11 | середня | leading | не зроблено, бо скасування жесту чи підтвердження потребує перевірки в iOS |
| T182 | Локальна пісня → дії справа | UI/LibraryView.swift:176 · ImportedTrackRows.body | свайп | iOS | P11 | середня | trailing | не зроблено, бо скасування жесту чи підтвердження потребує перевірки в iOS |
| T183 | Група → пісні | UI/LibraryView.swift:256 · LibraryGroups.body | тап | iOS | P4 P8 | висока | LibraryGroupPage | не зроблено, бо потрібна перевірка першого кадру для порожньої та великої бібліотеки |
| T184 | Група → каталог | UI/LibraryView.swift:287 · LibraryGroupPage.body | тап | iOS | P4 P6 | середня | BrowsePage | не зроблено, бо потрібна перевірка першого кадру для порожньої та великої бібліотеки |
| T185 | Плейлист → дії | UI/LibraryMusicViews.swift:41 · PlaylistsView.body | свайп | iOS | P4 P8 | середня | swipeActions | не зроблено, бо пріоритет довгого натискання, фокус і згортання меню визначає iOS |
| T186 | Плейлисти → відфільтровані | UI/LibraryMusicViews.swift:52 · PlaylistsView.body | введення | iOS | P4 P8 | середня | searchable | не зроблено, бо перехід фокусу клавіатури й її inset потребують симулятора |
| T187 | Плейлисти → копії | UI/LibraryMusicViews.swift:65 · PlaylistsView.body | вибір | iOS | P4 | середня | backups | не зроблено, бо відображення копій потребує збережених знімків на iOS |
| T188 | Плейлист → підтвердження видалення | UI/LibraryMusicViews.swift:67 · PlaylistsView.body | тап | iOS | P11 | середня | alert | не зроблено, бо скасування жесту чи підтвердження потребує перевірки в iOS |
| T189 | Список → власний плейлист | UI/LibraryMusicViews.swift:78 · PlaylistsView.link | тап | iOS | P4 P8 | висока | UserPlaylist | не зроблено, бо потрібна перевірка першого кадру для порожньої та великої бібліотеки |
| T190 | Список → нова назва | UI/LibraryMusicViews.swift:110 · PlaylistActionPresentation.body | створення | iOS | P9 | середня | naming | не зроблено, бо перехід фокусу клавіатури й її inset потребують симулятора |
| T191 | Список → імпорт | UI/LibraryMusicViews.swift:113 · PlaylistActionPresentation.body | вибір | iOS | P4 | середня | ImportPlaylist | не зроблено, бо файловий діалог і відновлення з копії потребують iOS |
| T192 | Плейлист → стан завантаження | UI/LibraryMusicViews.swift:182 · UserPlaylistView.content | отримані дані | quick | P4 | середня | downloaded | не зроблено, бо 39 стосується рядків, а не перерахунку стану всього плейлиста |
| T193 | Плейлист → перейменування | UI/LibraryMusicViews.swift:216 · UserPlaylistView.content | дія | iOS | P9 | середня | renaming | не зроблено, бо перехід фокусу клавіатури й її inset потребують симулятора |
| T194 | Плейлист → нова обкладинка | UI/LibraryMusicViews.swift:221 · UserPlaylistView.content | дія | iOS | P6 | середня | PlaylistArtPicker | не зроблено, бо потрібна перевірка Фото, дозволів і кадрування на iOS |
| T195 | Плейлист → експорт або збій | UI/LibraryMusicViews.swift:222 · UserPlaylistView.content | дія | iOS | P4 | середня | fileExporter | не зроблено, бо файловий діалог і відновлення з копії потребують iOS |
| T196 | Плейлист → велика обкладинка | UI/LibraryMusicViews.swift:230 · UserPlaylistView.content | тап | iOS | P6 | середня | showArtwork | не зроблено, бо потрібна перевірка Фото, дозволів і кадрування на iOS |
| T197 | Список ↔ редагування | UI/LibraryMusicViews.swift:361 · UserPlaylistView.actions | тап | standard | P8 P10 | висока | editMode | виправлено, патч 32 |
| T198 | Додавання ↔ поле назви | UI/LibraryMusicViews.swift:421 · AddToPlaylistSheet.newPlaylist | кнопка | standard | P9 | середня | naming | не зроблено, бо потрібна перевірка фокусу поля й висоти системної шторки |
| T199 | Імпорт → файл | UI/LibraryMusicViews.swift:534 · ImportPlaylistSheet.body | вибір | iOS | P4 | середня | fileImporter | не зроблено, бо файловий діалог і відновлення з копії потребують iOS |
| T200 | Завантажені → видалення | UI/LibraryMusicViews.swift:660 · DownloadsView.body | свайп | iOS | P4 P8 | середня | swipeToRemove | не зроблено, бо скасування жесту чи підтвердження потребує перевірки в iOS |
| T201 | Історія → видалення | UI/LibraryMusicViews.swift:718 · HistoryView.body | свайп | iOS | P3 P8 | середня | swipeToRemove | не зроблено, бо скасування жесту чи підтвердження потребує перевірки в iOS |
| T202 | Історія → підтвердження | UI/LibraryMusicViews.swift:725 · HistoryView.body | очищення | iOS | P3 | середня | діалог | не зроблено, бо скасування жесту чи підтвердження потребує перевірки в iOS |
| T203 | Список → завантаження або порожньо | UI/LibraryMusicViews.swift:764 · LyricsSheet.body | стан | standard | P8 P9 | середня | state | не зроблено, бо для першого кадру і помилки відповіді потрібен сценарій з мережею та без неї |
| T204 | Статистика → підтвердження | UI/LibraryMusicViews.swift:788 · StatsUnavailableRow.body | дія | iOS | P3 | середня | діалог | не зроблено, бо скасування жесту чи підтвердження потребує перевірки в iOS |
| T205 | Обкладинка → Фото | UI/PlaylistArt.swift:111 · PlaylistArtPicker.body | вибір | iOS | P6 | середня | PhotosPicker | не зроблено, бо потрібна перевірка Фото, дозволів і кадрування на iOS |
| T206 | Вибір обкладинки → пошук | UI/PlaylistArt.swift:146 · PlaylistArtPicker.body | введення | iOS | P4 P6 | середня | searchable | не зроблено, бо потрібна перевірка Фото, дозволів і кадрування на iOS |
| T207 | Пошук → настрій | UI/SearchSectionViews.swift:59 · MoodsSection.body | тап | iOS | P4 P6 P8 | середня | MoodPage | не зроблено, бо для першого кадру і помилки відповіді потрібен сценарій з мережею та без неї |
| T208 | Пошук → чарти | UI/SearchSectionViews.swift:96 · ChartSection.body | тап | iOS | P4 P6 | середня | BrowsePage | не зроблено, бо для першого кадру і помилки відповіді потрібен сценарій з мережею та без неї |
| T209 | Жанр → обкладинки | Music/GenreArt.swift:98 · GenreArt.publish | пакет даних | standard | P6 P10 | середня | merge | не зроблено, бо потрібна перевірка Фото, дозволів і кадрування на iOS |
| T210 | Виконавець → біографія | UI/ArtistAboutViews.swift:55 · ArtistAboutSection.body | тап | iOS | P4 P9 | середня | open | не зроблено, бо для першого кадру і помилки відповіді потрібен сценарій з мережею та без неї |
| T211 | Фото → нова конфігурація | UI/ArtistAboutViews.swift:133 · ArtistAboutPress.makeBody | зміна | quick | P6 | середня | configuration | не зроблено, бо потрібна перевірка Фото, дозволів і кадрування на iOS |
| T212 | Виконавець → контекстні дії | UI/ArtistAboutViews.swift:167 · ArtistAboutLinks.body | утримання | iOS | P6 | середня | contextMenu | не зроблено, бо пріоритет довгого натискання, фокус і згортання меню визначає iOS |
| T213 | Заголовок → повний опис | UI/CollectionHeader.swift:71 · CollectionHeader.body | тап | iOS | P9 | середня | reading | не зроблено, бо для першого кадру і помилки відповіді потрібен сценарій з мережею та без неї |
| T214 | Кнопка ↔ зайнята | UI/CollectionHeader.swift:93 · CollectionHeader.label | дія | quick + SF | P11 | середня | busy | не зроблено, бо треба перевірити швидкий повтор та Зменшення руху в iOS |
| T215 | Прокрутка ↔ компактний заголовок | UI/CollectionHeader.swift:231 · View.pinnedSearch | поріг | quick | P7 P9 | висока | shown | не зроблено, бо потрібне вимірювання повторного переходу через поріг прокрутки |
| T216 | Профіль → подія | UI/AccountView.swift:63 · AccountView.body | досягнення | iOS | P3 P6 | середня | moment | не зроблено, бо 33 стосується аватарів, потрібні кадри відкриття подій і редактора |
| T217 | Профіль → редагування | UI/AccountView.swift:67 · AccountView.body | тап | iOS | P6 | середня | editing | не зроблено, бо 33 стосується аватарів, потрібні кадри відкриття подій і редактора |
| T218 | Профіль → список профілів | UI/AccountView.swift:70 · AccountView.body | тап | iOS | P4 | середня | profiles | виправлено, патч 33 |
| T219 | Профіль → поділитися | UI/AccountView.swift:76 · AccountView.body | тап | iOS | P6 | середня | sharing | не зроблено, бо потрібне системне вікно поширення або діагностична збірка |
| T220 | Велика шапка ↔ компактна | UI/AccountView.swift:142 · AccountView.head | прокрутка | quick | P7 P9 | висока | collapsed | не зроблено, бо аватар у 33 не гарантує правильного першого кадру всієї шапки |
| T221 | Профіль → статистика | UI/AccountView.swift:280 · AccountView.topArtists | тап | iOS | P3 P4 | висока | StatsView | не зроблено, бо потрібна перевірка першого кадру для порожньої та великої бібліотеки |
| T222 | Профіль → виконавець | UI/AccountView.swift:318 · AccountView.artistCircle | тап | iOS | P4 P6 | середня | BrowsePage | не зроблено, бо потрібна перевірка першого кадру для порожньої та великої бібліотеки |
| T223 | Профіль → топ місяця | UI/AccountView.swift:360 · AccountView.monthlyRow | тап | iOS | P3 P4 | середня | MonthlyTop | не зроблено, бо потрібна перевірка першого кадру для порожньої та великої бібліотеки |
| T224 | Кнопка → відгук | UI/AccountView.swift:486 · AccountView.badgeRow | дія | SF | P7 | низька | bounce | не зроблено, бо треба перевірити швидкий повтор та Зменшення руху в iOS |
| T225 | Фото → кадрування | UI/AccountView.swift:611 · ProfileEditor.body | вибір | iOS | P6 | середня | cropping | не зроблено, бо потрібна перевірка Фото, дозволів і кадрування на iOS |
| T226 | Профіль → Фото | UI/AccountView.swift:655 · ProfileEditor.pictureCard | тап | iOS | P6 | середня | PhotosPicker | не зроблено, бо потрібна перевірка Фото, дозволів і кадрування на iOS |
| T227 | Зображення → зсув | UI/ImageCropSheet.swift:74 · ImageCropSheet.body | drag | прямо | P6 P9 | середня | одночасний жест | не зроблено, бо потрібна перевірка Фото, дозволів і кадрування на iOS |
| T228 | Зображення → масштаб | UI/ImageCropSheet.swift:80 · ImageCropSheet.body | pinch | прямо | P6 P9 | середня | MagnifyGesture | не зроблено, бо потрібна перевірка Фото, дозволів і кадрування на iOS |
| T229 | Подія → відкрите кільце | UI/BondMomentView.swift:54 · BondMomentView.appear | поява | quick + ring | P6 P7 | середня | reveal | не зроблено, бо потрібна перевірка переходу на фактичних даних статистики |
| T230 | Кільце → підсвічування | UI/BondMomentView.swift:58 · BondMomentView.appear | завершення | sheet | P7 | середня | glow | не зроблено, бо потрібна перевірка переходу на фактичних даних статистики |
| T231 | Подія → поділитися | UI/BondMomentView.swift:43 · BondMomentView.body | тап | iOS | P6 | середня | sharing | не зроблено, бо потрібне системне вікно поширення або діагностична збірка |
| T232 | Кільце → деталі | UI/BondViews.swift:28 · ArtistBondLine.body | тап | iOS | P3 P9 | середня | BondSheet | не зроблено, бо потрібна перевірка переходу на фактичних даних статистики |
| T233 | Деталі → поділитися | UI/BondViews.swift:112 · BondSheet.body | тап | iOS | P6 | низька | sharing | не зроблено, бо потрібне системне вікно поширення або діагностична збірка |
| T234 | Кільце → виконавець | UI/BondViews.swift:223 · MonthlyTopView.row | тап | iOS | P4 P6 | середня | BrowsePage | не зроблено, бо потрібна перевірка першого кадру для порожньої та великої бібліотеки |
| T235 | Профіль → дії | UI/ProfilesView.swift:33 · ProfilesView.body | утримання | iOS | P6 | середня | contextMenu | не зроблено, бо 49 захищає запис даних, поведінку системного меню та діалогів треба перевірити окремо |
| T236 | Профіль → підтвердження | UI/ProfilesView.swift:74 · ProfilesView.body | вибір | iOS | P4 P13 | висока | діалог | не зроблено, бо 49 захищає запис даних, поведінку системного меню та діалогів треба перевірити окремо |
| T237 | Профіль → ім’я | UI/ProfilesView.swift:91 · ProfilesView.body | тап | iOS | P9 | середня | naming | не зроблено, бо 49 захищає запис даних, поведінку системного меню та діалогів треба перевірити окремо |
| T238 | Профілі → результат або збій | UI/ProfilesView.swift:97 · ProfilesView.body | збереження | toast / iOS | P4 | середня | done, alert | виправлено, патч 49 |
| T239 | Статистика → період | UI/StatsView.swift:161 · StatsView.periodBar | тап | quick | P3 P4 P8 | висока | days | не зроблено, бо потрібна перевірка переходу на фактичних даних статистики |
| T240 | Вік ↔ вибір | UI/StatsView.swift:394 · MusicAgeGame.body | кнопка | quick + numeric | P4 | низька | guess | не зроблено, бо потрібна перевірка переходу на фактичних даних статистики |
| T241 | Припущення ↔ відповідь | UI/StatsView.swift:399 · MusicAgeGame.body | кнопка | quick | P9 | низька | revealed | не зроблено, бо потрібна перевірка переходу на фактичних даних статистики |
| T242 | Видалення → відновлення | UI/RemovalUndo.swift:73 · UndoBar.body | тап | standard | P4 P8 | середня | Повернути | не зроблено, бо потрібні заміри висоти й кадри появи повторного повідомлення |
| T243 | Видалення ↔ примітка | UI/RemovalUndo.swift:82 · UndoBar.body | кількість | standard | P9 | середня | count | не зроблено, бо потрібні заміри висоти й кадри появи повторного повідомлення |

## Налаштування, спільні компоненти та життєвий цикл

| № | Звідки → куди | Файл · функція | Запуск | Крива | Ризики | Помітність | ДОВЕДЕНО в коді | Стан |
|---|---|---|---|---|---|---|---|---|
| T244 | Край екрана → автопрокрутка | UI/HomeEditMode.swift:675 · HomeAutoScroller.run | утримання | програмно | P8 P9 P12 | висока | HomeAutoScroller | виправлено, патч 30 |
| T245 | Початкова → виміряна висота | UI/PhoneCompactSheet.swift:36 · PhoneCompactSheet.body | layout | iOS | P9 | висока | height від геометрії | не зроблено, бо 28 обмежує лише повторні виміри |
| T246 | Сторінка авторства → плейлист | UI/PlayerArtist.swift:153 · PlayerCreditPage.body | додати | iOS | P8 | середня | addToPlaylist | не зроблено, бо для першого кадру і помилки відповіді потрібен сценарій з мережею та без неї |
| T247 | Завантаження → сторінка | UI/PlayerArtist.swift:175 · PlayerCreditPage.content | дані | phoneFade | P4 P6 | висока | стан запиту | виправлено, патч 20 |
| T248 | Авторство → вибір виконавця | UI/PlayerArtist.swift:188 · PlayerCreditPage.chooser | кілька імен | iOS | P4 P9 | середня | PhoneCompactSheet | не зроблено, бо для першого кадру і помилки відповіді потрібен сценарій з мережею та без неї |
| T249 | Вибір смаків ↔ відмітка | UI/PhoneTastePicker.swift:182 · PhoneTastePicker.artistButton | тап | quick | P6 P9 | середня | зміна choices | не зроблено, бо перший запуск і відновлення стану смаків потребують чистого профілю в симуляторі |
| T250 | Вступ → оновлена добірка | UI/PhoneTastePicker.swift:173 · PhoneTastePicker.body | зміна | quick | P4 P6 | середня | із перевіркою Reduce Motion | не зроблено, бо перший запуск і відновлення стану смаків потребують чистого профілю в симуляторі |
| T251 | Налаштування → профіль | UI/SettingsView.swift:52 · SettingsView.sections | тап | iOS | P3 P6 | середня | AccountView | не зроблено, бо аватар у 33 не гарантує правильного першого кадру всієї шапки |
| T252 | Налаштування → звук | UI/SettingsView.swift:126 · SettingsView.destination | тап | iOS | P1 | середня | SoundOptions | не зроблено, бо потрібно звірити навігаційні заголовки й повернення в обох режимах |
| T253 | Налаштування → відтворення | UI/SettingsView.swift:127 · SettingsView.destination | тап | iOS | P1 | середня | PlaybackOptions | не зроблено, бо потрібно звірити навігаційні заголовки й повернення в обох режимах |
| T254 | Налаштування → мікс | UI/SettingsView.swift:128 · SettingsView.destination | тап | iOS | P1 | середня | MixSheet page | не зроблено, бо логіка міксу захищена |
| T255 | Налаштування → тексти | UI/SettingsView.swift:129 · SettingsView.destination | тап | iOS | P4 | середня | LyricsOptions | не зроблено, бо потрібно звірити навігаційні заголовки й повернення в обох режимах |
| T256 | Налаштування → вигляд | UI/SettingsView.swift:130 · SettingsView.destination | тап | iOS | P7 | середня | CustomizeView | не зроблено, бо потрібно звірити навігаційні заголовки й повернення в обох режимах |
| T257 | Налаштування → мова | UI/SettingsView.swift:131 · SettingsView.destination | тап | iOS | P4 P5 | середня | LanguageList | не зроблено, бо потрібно звірити навігаційні заголовки й повернення в обох режимах |
| T258 | Налаштування → офлайн | UI/SettingsView.swift:132 · SettingsView.destination | тап | iOS | P1 P4 | середня | OfflineMusicView | не зроблено, бо потрібно звірити навігаційні заголовки й повернення в обох режимах |
| T259 | Налаштування → рекомендації | UI/SettingsView.swift:133 · SettingsView.destination | тап | iOS | P3 P4 | середня | RecommendationOptions | не зроблено, бо потрібно звірити навігаційні заголовки й повернення в обох режимах |
| T260 | Налаштування → комп’ютер | UI/SettingsView.swift:134 · SettingsView.destination | тап | iOS | P4 | середня | DevicesView | не зроблено, бо потрібно звірити навігаційні заголовки й повернення в обох режимах |
| T261 | Налаштування → приватність | UI/SettingsView.swift:135 · SettingsView.destination | тап | iOS | P4 | середня | PrivacyOptions | не зроблено, бо потрібно звірити навігаційні заголовки й повернення в обох режимах |
| T262 | Налаштування → про програму | UI/SettingsView.swift:136 · SettingsView.destination | тап | iOS | P4 | низька | AboutOptions | не зроблено, бо потрібно звірити навігаційні заголовки й повернення в обох режимах |
| T263 | Планшет → пристрої | UI/SettingsView.swift:170 · SettingsView.tabletSettings | тап | iOS | P4 | середня | DevicesView | не зроблено, бо потрібні розміри і жести iPad |
| T264 | Планшет → імпорт | UI/SettingsView.swift:177 · SettingsView.tabletSettings | тап | iOS | P4 | середня | BackupImportView | не зроблено, бо потрібні розміри і жести iPad |
| T265 | Планшет → еквалайзер | UI/SettingsView.swift:192 · SettingsView.tabletSettings | кнопка | iOS | P1 | середня | showEq | не зроблено, бо потрібні розміри і жести iPad |
| T266 | Звук → еквалайзер | UI/SettingsView.swift:325 · SoundOptions.body | кнопка | iOS | P1 | середня | showEq | не зроблено, бо перевірка керування під час звуку потребує пристрою |
| T267 | Відтворення → назва списку | UI/SettingsView.swift:423 · PlaybackOptions.body | вибір | iOS | P9 | низька | namingPlaylist | не зроблено, бо перехід фокусу клавіатури й її inset потребують симулятора |
| T268 | Рекомендації → фільтр | UI/SettingsView.swift:503 · RecommendationOptions.body | тап | iOS | P3 P4 | середня | ContentFilter | не зроблено, бо потрібно звірити навігаційні заголовки й повернення в обох режимах |
| T269 | Рекомендації → приховані | UI/SettingsView.swift:507 · RecommendationOptions.body | тап | iOS | P4 P8 | середня | не цікавить | не зроблено, бо потрібно звірити навігаційні заголовки й повернення в обох режимах |
| T270 | Рекомендації → підтвердження | UI/SettingsView.swift:531 · RecommendationOptions.body | тап | iOS | P4 | середня | діалог | не зроблено, бо скасування жесту чи підтвердження потребує перевірки в iOS |
| T271 | Рекомендації → смаки | UI/SettingsView.swift:540 · RecommendationOptions.body | тап | iOS | P4 P6 | середня | picking | не зроблено, бо потрібно звірити навігаційні заголовки й повернення в обох режимах |
| T272 | Приховане → повернути | UI/SettingsView.swift:569 · NotInterestedView.row | тап | standard | P4 P8 | середня | дія над списком | не зроблено, бо потрібно звірити навігаційні заголовки й повернення в обох режимах |
| T273 | Приватність → сервіси | UI/SettingsView.swift:590 · PrivacyOptions.body | тап | iOS | P4 | низька | PrivacyServices | не зроблено, бо потрібно звірити навігаційні заголовки й повернення в обох режимах |
| T274 | Приватність → підтвердження | UI/SettingsView.swift:625 · PrivacyOptions.body | тап | iOS | P11 | середня | діалог | не зроблено, бо скасування жесту чи підтвердження потребує перевірки в iOS |
| T275 | Про програму → ліцензії | UI/SettingsView.swift:668 · AboutOptions.body | тап | iOS | P4 | низька | Licenses | не зроблено, бо потрібно звірити навігаційні заголовки й повернення в обох режимах |
| T276 | Про програму → діагностика | UI/SettingsView.swift:670 · AboutOptions.body | тап | iOS | P4 | середня | PlaybackDiagnostics | не зроблено, бо потрібне системне вікно поширення або діагностична збірка |
| T277 | Мова → вибрана | UI/SettingsView.swift:731 · TripPicker.body | тап | SF | P3 P5 | середня | зміна символу | не зроблено, бо перерисовку всього дерева при зміні оформлення чи мови треба виміряти |
| T278 | Стиль → інші іконки | UI/SettingsKit.swift:299 · SettingsIconPicker.card | вибір | standard | P7 P10 | середня | stored | не зроблено, бо перерисовку всього дерева при зміні оформлення чи мови треба виміряти |
| T279 | Поле → варіанти | UI/SettingsKit.swift:542 · PhoneChoice.show | тап | sheet | P7 P9 | середня | фіксація anchor | не зроблено, бо перехід фокусу клавіатури й її inset потребують симулятора |
| T280 | Варіанти → поле | UI/SettingsKit.swift:660 · PhoneChoiceHost.close | вибір або закриття | quick | P10 | середня | choice.open | не зроблено, бо перехід фокусу клавіатури й її inset потребують симулятора |
| T281 | Вигляд → теми | UI/CustomizeView.swift:36 · CustomizeView.body | тап | iOS | P7 | середня | PhoneSettings | не зроблено, бо перерисовку всього дерева при зміні оформлення чи мови треба виміряти |
| T282 | Вигляд → помилка | UI/CustomizeView.swift:93 · CustomizeView.body | збій | iOS | P4 | низька | alert | не зроблено, бо перерисовку всього дерева при зміні оформлення чи мови треба виміряти |
| T283 | Щільність ↔ інший стиль | UI/PhoneAppearance.swift:269 · PhoneSettings.body | вибір | quick | P7 P10 | висока | анімований стан | не зроблено, бо перерисовку всього дерева при зміні оформлення чи мови треба виміряти |
| T284 | Насиченість → скинута | UI/PhoneAppearance.swift:286 · PhoneSettings.tuning | тап | standard | P7 P10 | середня | зміна палітри | не зроблено, бо перерисовку всього дерева при зміні оформлення чи мови треба виміряти |
| T285 | Скло → інша прозорість | UI/PhoneAppearance.swift:295 · PhoneSettings.slider | повзунок | прямо | P7 | висока | Binding | не зроблено, бо перерисовку всього дерева при зміні оформлення чи мови треба виміряти |
| T286 | Фон → Фото | UI/PhoneAppearance.swift:325 · PhoneSettings.extras | вибір | iOS | P6 | середня | PhotosPicker | не зроблено, бо потрібна перевірка Фото, дозволів і кадрування на iOS |
| T287 | Стара → нова палітра | UI/PhoneAppearance.swift:438 · ThemeStrip.card | тап | standard | P7 P10 | висока | ThemeStrip | не зроблено, бо перерисовку всього дерева при зміні оформлення чи мови треба виміряти |
| T288 | Еквалайзер → назва | UI/EqualizerSheet.swift:48 · EqualizerSheet.body | зберегти | iOS | P9 | низька | naming | не зроблено, бо перехід фокусу клавіатури й її inset потребують симулятора |
| T289 | Пресет → дії | UI/EqualizerSheet.swift:161 · EqualizerSheet.presetShelf | утримання | iOS | P4 | середня | contextMenu | не зроблено, бо пріоритет довгого натискання, фокус і згортання меню визначає iOS |
| T290 | Вимкнено ↔ увімкнено | UI/EqualizerSheet.swift:198 · EqualizerSheet.tabletControls | перемикач | quick | P10 | середня | on | не зроблено, бо перевірка керування під час звуку потребує пристрою |
| T291 | Смуги → рівні | UI/EqualizerSheet.swift:256 · EqualizerSheet.actions | скидання | standard | P9 | середня | flat | не зроблено, бо перевірка керування під час звуку потребує пристрою |
| T292 | Регулятор → утримання | UI/EqualizerSheet.swift:394 · EqualizerGraph.body | довгий дотик | прямо | P9 | середня | LongPressGesture | не зроблено, бо перевірка керування під час звуку потребує пристрою |
| T293 | Офлайн → звільнення місця | UI/OfflineMusicView.swift:66 · OfflineMusicView.freeSpaceLink | тап | iOS | P4 | середня | FreeSpace | не зроблено, бо вимір зміни лічильників залежить від стану кешу й диска |
| T294 | Кількість → нова | UI/OfflineMusicView.swift:214 · OfflineMusicView.songPicker | вибір | numeric | P4 | середня | перехід тексту | не зроблено, бо вимір зміни лічильників залежить від стану кешу й диска |
| T295 | Поїздка → пісні | UI/OfflineMusicView.swift:268 · OfflineMusicView.queuePicker | тап | iOS | P4 P8 | середня | TripPicker | не зроблено, бо вимір зміни лічильників залежить від стану кешу й диска |
| T296 | Вибране → лічильник | UI/OfflineMusicView.swift:277 · OfflineMusicView.queuePicker | зміна | quick | P4 | середня | selection.count | не зроблено, бо вимір зміни лічильників залежить від стану кешу й диска |
| T297 | Кеш → стан роботи | UI/OfflineMusicView.swift:296 · OfflineMusicView.queuePicker | оновлення | standard | P9 | середня | busy | не зроблено, бо вимір зміни лічильників залежить від стану кешу й диска |
| T298 | Офлайн → завантажені | UI/OfflineMusicView.swift:372 · OfflineMusicView.settings | тап | iOS | P4 P8 | середня | Downloads | не зроблено, бо вимір зміни лічильників залежить від стану кешу й диска |
| T299 | Очищення → результат | UI/StorageView.swift:66 · StorageSection.body | кінець | standard | P4 P9 | середня | done | не зроблено, бо вимір зміни лічильників залежить від стану кешу й диска |
| T300 | Сховище → підтвердження | UI/StorageView.swift:89 · StorageSection.body | тап | iOS | P4 | середня | діалог | не зроблено, бо скасування жесту чи підтвердження потребує перевірки в iOS |
| T301 | Сховище → розміри | UI/StorageView.swift:126 · StorageSection.ring | оновлення | standard | P4 P9 | висока | sizes | було добре · до виміру ProgressView |
| T302 | Категорії → вибрані | UI/StorageView.swift:127 · StorageSection.ring | тап | standard | P4 P9 | середня | chosen | не зроблено, бо вимір зміни лічильників залежить від стану кешу й диска |
| T303 | Сховище → найбільші | UI/StorageView.swift:164 · StorageSection.row | тап | iOS | P4 P8 | середня | LargestDownloads | не зроблено, бо вимір зміни лічильників залежить від стану кешу й диска |
| T304 | Завантажене → видалення | UI/StorageView.swift:333 · LargestDownloads.body | свайп | iOS | P4 P8 | середня | swipeActions | не зроблено, бо скасування жесту чи підтвердження потребує перевірки в iOS |
| T305 | Місце → нове значення | UI/FreeSpaceView.swift:22 · FreeSpaceView.body | дані | numeric | P4 P9 | середня | contentTransition | не зроблено, бо вимір зміни лічильників залежить від стану кешу й диска |
| T306 | Звільнення → підтвердження | UI/FreeSpaceView.swift:40 · FreeSpaceView.body | тап | iOS | P4 | середня | діалог | не зроблено, бо скасування жесту чи підтвердження потребує перевірки в iOS |
| T307 | Звільнення → повідомлення | UI/FreeSpaceView.swift:44 · FreeSpaceView.body | результат | toast | P9 | низька | phoneToast | не зроблено, бо потрібні заміри висоти й кадри появи повторного повідомлення |
| T308 | Пристрої → сканер | UI/DevicesView.swift:91 · DevicesView.body | тап | iOS | P11 | середня | QRScanner | не зроблено, бо 52 захищає стан сполучення, а презентацію сканера й розгортання поля треба перевірити окремо |
| T309 | Отримана копія → імпорт | UI/DevicesView.swift:92 · DevicesView.body | отримання | iOS | P4 | середня | fetchedBackup | виправлено, патч 51 |
| T310 | Пристрої → немає копії | UI/DevicesView.swift:93 · DevicesView.body | відповідь | iOS | P4 | низька | alert | виправлено, патч 51 |
| T311 | Пристрої → експорт на ПК | UI/DevicesView.swift:127 · DevicesView.backupSection | тап | iOS | P4 | середня | BackupExport | виправлено, патч 51 |
| T312 | Пошук пристрою → стан зв’язку | UI/DevicesView.swift:316 · LinkHero.body | статус | standard + SF | P12 | середня | link.status | виправлено, патч 52 |
| T313 | Копії → захищений експорт | UI/PhoneBackupView.swift:32 · BackupSections.body | вибір | iOS | P4 | середня | encrypted | не зроблено, бо файловий діалог і відновлення з копії потребують iOS |
| T314 | Копії → JSON | UI/PhoneBackupView.swift:36 · BackupSections.body | вибір | iOS | P4 | середня | незашифрований експорт | не зроблено, бо файловий діалог і відновлення з копії потребують iOS |
| T315 | Копії → відновлення з файлу | UI/PhoneBackupView.swift:42 · BackupSections.body | вибір | iOS | P4 | середня | BackupImport | не зроблено, бо файловий діалог і відновлення з копії потребують iOS |
| T316 | Копії → локальний знімок | UI/PhoneBackupView.swift:47 · BackupSections.body | вибір | iOS | P4 | середня | snapshot | не зроблено, бо файловий діалог і відновлення з копії потребують iOS |
| T317 | Експорт → вибір місця | UI/PhoneBackupView.swift:142 · BackupExportView.body | тап | iOS | P4 | середня | fileExporter | не зроблено, бо файловий діалог і відновлення з копії потребують iOS |
| T318 | Експорт → готово | UI/PhoneBackupView.swift:151 · BackupExportView.body | завершення | iOS | P4 | низька | alert | не зроблено, бо файловий діалог і відновлення з копії потребують iOS |
| T319 | Імпорт → очікування | UI/BackupImportView.swift:42 · BackupImportView.body | busy | phoneFade | P4 | середня | PhoneLoading | не зроблено, бо файловий діалог і відновлення з копії потребують iOS |
| T320 | Відновлення → вибір файлу | UI/BackupImportView.swift:88 · BackupImportView.body | тап | iOS | P4 | середня | fileImporter | не зроблено, бо файловий діалог і відновлення з копії потребують iOS |
| T321 | Підказка → спливне вікно | UI/InfoTip.swift:22 · InfoTip.body | тап | iOS | P9 | низька | popover | не зроблено, бо потрібні заміри висоти й кадри появи повторного повідомлення |
| T322 | Підказка → компактна шторка | UI/InfoTip.swift:31 · InfoTip.body | тап | iOS | P9 | низька | sheet | не зроблено, бо потрібні заміри висоти й кадри появи повторного повідомлення |
| T323 | Пропозиція → звіт | UI/DiagOffer.swift:107 · DiagOfferBanner.body | підтвердження | iOS | P4 | низька | report | не зроблено, бо потрібне системне вікно поширення або діагностична збірка |
| T324 | Діагностика → звіт | UI/DiagSections.swift:22 · DiagSections.body | тап | iOS | P4 | низька | report | не зроблено, бо потрібне системне вікно поширення або діагностична збірка |
| T325 | Кнопка ↔ натиснута | UI/PhoneButtons.swift:97 · View.pmPressed | дотик | quick | P9 | низька | pmPressed | не зроблено, бо треба перевірити швидкий повтор та Зменшення руху в iOS |
| T326 | Елемент ↔ проявлений | UI/PhoneDesign.swift:125 · View.phoneReveal | умова | quick | P10 | низька | phoneReveal | не зроблено, бо треба перевірити швидкий повтор та Зменшення руху в iOS |
| T327 | Очікування → індикатор | UI/PhoneLoading.swift:30 · PhoneLoading.body | late | standard | P12 | середня | спільний завантажувач | не зроблено, бо треба перевірити швидкий повтор та Зменшення руху в iOS |
| T328 | Сніг ↔ згасання | UI/PhoneSnow.swift:263 · SnowView.fade | видимість | Core Animation | P7 P12 | середня | opacity | було добре · обмеження SnowPlan |
| T329 | Сніг → інша густота | UI/PhoneSnow.swift:272 · SnowView.change | налаштування | Core Animation | P7 P12 | середня | birthRate | було добре · обмеження SnowPlan |
| T330 | Сніг ↔ вітер | UI/PhoneSnow.swift:301 · SnowView.makeEmitter | цикл | wind | P7 P12 | середня | зсув емітера | було добре · обмеження SnowPlan |
| T331 | Активна → фон | App/PrivacyMusicApp.swift:165 · PrivacyMusicApp.appContent | scenePhase | iOS | P13 | висока | jobs і збереження | було добре · AppPhaseWork обмежує роботу за фазою, автопрокрутку доповнено патчем 30 |
| T332 | Фон → активна | App/PrivacyMusicApp.swift:170 · PrivacyMusicApp.appContent | scenePhase | iOS | P6 P13 | висока | оновлення ресурсів | було добре · AppPhaseWork обмежує роботу за фазою, автопрокрутку доповнено патчем 30 |
| T333 | Діагностика ↔ попередні версії | UI/DiagSections.swift:79 · DiagSummarySection.body | розкрити | iOS | P8 P9 | середня | showOlder | не зроблено, бо потрібне системне вікно поширення або діагностична збірка |
| T334 | Пристрої ↔ ручна адреса | UI/DevicesView.swift:166 · DevicesView.findSection | розкрити | iOS | P9 | середня | DisclosureGroup | не зроблено, бо 52 захищає стан сполучення, а презентацію сканера й розгортання поля треба перевірити окремо |
| T335 | Еквалайзер ↔ точне налаштування | UI/EqualizerSheet.swift:87 · EqualizerSheet.phoneControls | розкрити | iOS | P9 | середня | fine | не зроблено, бо перевірка керування під час звуку потребує пристрою |
| T336 | Плейлист → видалення пісні | UI/LibraryMusicViews.swift:184 · UserPlaylistView.content | свайп | iOS | P4 P8 | висока | swipeToRemove | не зроблено, бо скасування жесту чи підтвердження потребує перевірки в iOS |
| T337 | Пісня → інше місце плейлиста | UI/LibraryMusicViews.swift:186 · UserPlaylistView.content | перетягування | iOS | P4 P8 | висока | onMove | не зроблено, бо скасування жесту чи підтвердження потребує перевірки в iOS |
| T338 | Назва → створення плейлиста | UI/LibraryMusicViews.swift:439 · AddToPlaylistSheet.newPlaylist | ввід | iOS | P4 P11 | середня | onSubmit | не зроблено, бо потрібна перевірка фокусу поля й висоти системної шторки |
| T339 | Плейлисти → сортування | UI/LibraryMusicViews.swift:55 · PlaylistsView.body | тап | iOS | P4 P8 | середня | Picker | не зроблено, бо 32 зберігає швидкий шлях для початкового порядку, а інші сортування потребують профілювання |
| T340 | Плейлист → меню дій | UI/LibraryMusicViews.swift:213 · UserPlaylistView.content | тап | iOS | P11 | середня | actions | не зроблено, бо пріоритет довгого натискання, фокус і згортання меню визначає iOS |
| T341 | Пісні → сортування | UI/LibraryMusicViews.swift:285 · UserPlaylistView.sortRow | тап | iOS | P4 P8 | середня | order | не зроблено, бо 32 зберігає швидкий шлях для початкового порядку, а інші сортування потребують профілювання |
| T342 | Назва → підтвердження | UI/NameSheet.swift:33 · NameSheet.body | ввід | iOS | P9 | середня | commit | не зроблено, бо потрібна перевірка фокусу поля й висоти системної шторки |
| T343 | Введення → пошуковий запит | UI/MusicViews.swift:740 · SearchView.body | ввід | iOS | P4 P8 | висока | submit | виправлено, патч 34 |
| T344 | Історія пошуку → змінений список | UI/MusicViews.swift:906 · SearchView.recentList | видалення | standard | P4 P8 | середня | recentList | не зроблено, бо перехід фокусу клавіатури й її inset потребують симулятора |
| T345 | Меню пісні → додаткові дії | UI/MusicViews.swift:187 · SongMenu.body | тап | iOS | P11 | середня | Menu | не зроблено, бо пріоритет довгого натискання, фокус і згортання меню визначає iOS |
| T346 | Каталог → меню збереження | UI/MusicViews.swift:1068 · BrowsePageView.body | тап | iOS | P4 P11 | середня | saveCopy | не зроблено, бо пріоритет довгого натискання, фокус і згортання меню визначає iOS |
| T347 | Смаки ↔ приховані елементи | UI/PhoneTastePicker.swift:89 · PhoneTastePicker.body | розкрити | iOS | P4 P8 | середня | showHidden | не зроблено, бо перший запуск і відновлення стану смаків потребують чистого профілю в симуляторі |
| T348 | Смаки → поява виконавця | UI/PhoneTastePicker.swift:85 · PhoneTastePicker.body | оновлення | scale + opacity | P6 P9 | середня | transition | не зроблено, бо перший запуск і відновлення стану смаків потребують чистого профілю в симуляторі |
| T349 | Планшетна черга → видалення | UI/PlayerViews.swift:417 · QueueView.body | свайп | iOS | P1 P8 | середня | onDelete | не зроблено, бо потрібні розміри і жести iPad |
| T350 | Планшетна черга → нове місце | UI/PlayerViews.swift:418 · QueueView.body | drag | iOS | P1 P8 | середня | onMove | не зроблено, бо потрібні розміри і жести iPad |
| T351 | Меню виконавця → фільтр | UI/ItemMenu.swift:31 · ItemMenu.body | тап | iOS | P3 | середня | FilterMenuButton | не зроблено, бо пріоритет довгого натискання, фокус і згортання меню визначає iOS |
| T352 | Меню колекції → дії з чергою | UI/ItemMenu.swift:54 · ItemMenu.collection | тап | iOS | P4 P11 | середня | завантаження та playNext | не зроблено, бо пріоритет довгого натискання, фокус і згортання меню визначає iOS |
| T353 | Пара → кількість тактів | UI/MixEditor.swift:433 · MixEditor.barsChip | тап | iOS | P10 | середня | barsChip | не зроблено, бо захищений мікс |
| T354 | Рядок → ефекти | UI/MixEditor.swift:852 · MixEditor.rowView | тап | iOS | P10 | середня | Effect | не зроблено, бо захищений мікс |
| T355 | Рядок → варіант налаштування | UI/MixEditor.swift:862 · MixEditor.rowView | тап | iOS | P10 | середня | Як є | не зроблено, бо захищений мікс |
| T356 | Рядок → параметри | UI/MixEditor.swift:876 · MixEditor.rowView | тап | iOS | P10 | середня | розгалуження за row | не зроблено, бо захищений мікс |
| T357 | Рядок вибору → системне меню | UI/PhoneDesign.swift:307 · PhoneChoiceRow.menu | тап | iOS | P9 | середня | Picker | не зроблено, бо пріоритет довгого натискання, фокус і згортання меню визначає iOS |
| T358 | Текст → меню налаштувань | UI/PhonePlayerLyrics.swift:535 · PhonePlayerLyrics.controls | тап | iOS | P9 | середня | controls | не зроблено, бо пріоритет довгого натискання, фокус і згортання меню визначає iOS |
| T359 | Черга → режим завершення | UI/PhonePlayerPanels.swift:334 · PhoneQueueEndRow.body | тап | iOS | P1 | середня | queueEnd | не зроблено, бо пріоритет довгого натискання, фокус і згортання меню визначає iOS |
| T360 | Одна пісня → меню | UI/PhoneTasteHome.swift:328 · PhoneTasteHome.singleMix | три крапки | iOS | P11 | середня | SongMenu | не зроблено, бо пріоритет довгого натискання, фокус і згортання меню визначає iOS |
| T361 | Збій → додаткові варіанти | UI/PlaybackIssueCard.swift:71 · PlaybackIssueCard.moreMenu | тап | iOS | P11 | середня | меню з відео | не зроблено, бо перехід на резервне відео потребує відтворення збою в iOS |
