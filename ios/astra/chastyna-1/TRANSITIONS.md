# Переходи iOS 0.7.3 · частина 1

Рядки після патча 16 на базі 23980d7. Шлях від ios/PrivacyMusic. Вказано функцію або обчислювану властивість. Один рядок описує один шлях, включно з поверненням тієї самої шторки. Для системного повернення і спільних компонентів механізм наведено один раз. Повторні використання компонента об’єднано.

**ДОВЕДЕНО** означає наявність тригера в коді. P позначає що перевіряти, помітність є оцінкою ризику. Статуси причин у JANK.md. Переривання, кадри й вартість Core Animation потребують пристрою.

- quick, standard, sheet, headingIn/Out, flight та ефекти належать PM. Для flight повний хід займає 0,42 с при звичайній швидкості, коротший залежить від залишку. Зменшення руху в хості дає згасання. Для інших компонентів діють їхні локальні перевірки.
- iOS означає системний перехід без заданої SwiftUI-кривої. SF означає ефект SF Symbols. Pager поєднує рух за пальцем та програмну прокрутку. PhoneFade задає прозорість і бере час із транзакції. Toast використовує PM.sheet, див. PlaybackIssueCard.swift, PhoneToastMessage.body. «Прямо» означає переміщення від жесту або частки.
- Системні меню, діалоги, кнопки, пошук і модальні вікна обліковано за шляхом відкриття. Довідкові рядки міксу поза межами патчів. Карта описує знайдені в коді шляхи. Динамічні комбінації можуть додати інші.


## Плеєр, кореневі екрани й вкладки

| № | Звідки → куди | Файл · функція | Запуск | Крива | Ризики | Помітність | ДОВЕДЕНО в коді |
|---|---|---|---|---|---|---|---|
| T001 | Запуск → вибір смаків | UI/RootView.swift:73 · RootContent.body | не завершено вступ | iOS | P4 P6 | висока | fullScreenCover не можна змахнути |
| T002 | iPad → плеєр | UI/RootView.swift:78 · RootContent.body | міні | iOS | P1 P2 | середня | окремий cover для планшета |
| T003 | Картка → додати до плейлиста | UI/RootView.swift:81 · RootContent.body | вибір | iOS | P4 P8 | середня | власник шторки залежить від показу плеєра |
| T004 | Live Activity → плеєр | UI/RootView.swift:84 · RootContent.body | URL | flight | P11 | висока | перевірка пісні до відкриття |
| T005 | Головна ↔ Медіатека | UI/RootView.swift:148 · RootContent.navigation | дотик, свайп | pager | P8 P10 | висока | вибір індексу 0/1 |
| T006 | Медіатека ↔ Пошук | UI/RootView.swift:148 · RootContent.navigation | дотик, свайп | pager | P8 P10 | висока | вибір 1/2 |
| T007 | Головна ↔ Пошук | UI/RootView.swift:148 · RootContent.navigation | дотик через сторінку | pager | P10 P12 | висока | перехід 0/2 |
| T008 | Системні вкладки ↔ сусідня | UI/RootView.swift:176 · RootContent.tabs | TabView, TabSwipe | iOS | P10 | висока | запасна гілка iOS 17 та класична до 26 |
| T009 | Головна → профіль | UI/RootView.swift:195 · RootContent.home | аватар | iOS | P1 P3 P4 P6 | середня | NavigationLink |
| T010 | Головна → налаштування | UI/RootView.swift:201 · RootContent.home | шестерня | iOS | P4 P7 | середня | NavigationLink |
| T011 | Будь-яка сторінка → назад або скасування | UI/RootView.swift:225 · PhoneBack.body | край, стрілка | iOS | P7 P10 | висока | toolbarRole editor, системний стек |
| T012 | Помилка → вбудоване відео | UI/RootView.swift:245 · PlaybackFailureAlert.body | вибір | iOS | P11 P12 | середня | шторка embedded |
| T013 | Пісня → офіційне відео | UI/RootView.swift:246 · PlaybackFailureAlert.body | officialTrack | iOS | P11 P12 | середня | показ лише активним власником |
| T014 | Помилка → інша версія | UI/RootView.swift:249 · PlaybackFailureAlert.body | вибір | iOS | P6 P11 | середня | шторка alternative |
| T015 | Екран ↔ повідомлення | UI/RootView.swift:263 · PlaybackFailureAlert.body | notice | standard | P10 | середня | накладка |
| T016 | Екран ↔ картка збою | UI/RootView.swift:264 · PlaybackFailureAlert.body | failure | sheet | P10 | висока | зміна id |
| T017 | Завантаження → сповіщення про збій | UI/RootView.swift:82 · RootContent.body | lastError | toast | P9 | середня | підйом над міні |
| T018 | Сховище → повідомлення | UI/RootView.swift:83 · RootContent.body | storageError | toast | P9 | середня | спільне зміщення |
| T019 | Незавершений свайп → найближча сторінка | UI/PhonePager.swift:131 · PhonePager.settle | спокій | standard | P10 | висока | scrollTo після перевірки положення |
| T020 | Вкладка → вибрана сторінка | UI/PhonePager.swift:246 · PhonePager.scroll | тап | standard / UIScrollView | P8 P10 | висока | програмна прокрутка |
| T021 | Індикатор → позиція пальця | UI/PhonePager.swift:348 · PhonePager.drag | перетягування | прямо, quick | P9 | середня | lifted і позиція |
| T022 | Індикатор → вкладка | UI/PhonePager.swift:368 · PhonePager.drag | відпускання | standard | P10 | середня | завершення drag |
| T023 | Закритий плеєр → виконавець | UI/PhonePager.swift:515 · CreditPush.body | router.credit | iOS | P6 P11 | висока | лише активний стек |
| T024 | Закритий плеєр → альбом | UI/PhonePager.swift:515 · CreditPush.body | router.credit | iOS | P6 P11 | висока | спільний маршрут |
| T025 | Класична iOS 26 ↔ сторінка | UI/PhonePager.swift:549 · SystemDock.tabs | тап або жест | pager | P10 P12 | висока | системний dock поверх стрічки |
| T026 | Класична старіша iOS → інша вкладка | UI/TabSwipe.swift:28 · Probe.panned | кінець pan | iOS | P10 | середня | працює на ended |
| T027 | Міні → великий | UI/PlayerHost.swift:59 · PlayerTransition.settle | дотик | flight | P6 P7 P9 P11 | висока | поточна частка → 1 |
| T028 | Великий → міні | UI/PlayerHost.swift:59 · PlayerTransition.settle | кнопка або Escape | flight | P6 P7 P9 P11 | висока | та сама частка → 0 |
| T029 | Міні → підйом пальцем | UI/PlayerHost.swift:34 · PlayerTransition.drag | вертикальний drag | прямо | P9 P10 | висока | відстань від захоплення |
| T030 | Великий → опускання пальцем | UI/PlayerHost.swift:34 · PlayerTransition.drag | вертикальний drag | прямо | P9 P10 | висока | віднімання dy |
| T031 | Жест → вибраний край | UI/PlayerHost.swift:50 · PlayerTransition.endDrag | відпускання | flight | P10 | висока | поріг і швидкість |
| T032 | Перерваний drag → вихідний стан | UI/PlayerHost.swift:55 · PlayerTransition.cancelDrag | скасування | flight | P10 | висока | збережено shown |
| T033 | Неповний хід → зворотний | UI/PlayerHost.swift:59 · PlayerTransition.settle | новий дотик | flight | P10 | висока | попередній link інвалідовано |
| T034 | Міні ↔ великий без зсуву | UI/PlayerHost.swift:151 · PlayerGrowth.body | Reduce Motion | згасання 0,2 | P7 | висока | форма стала, міняється alpha |
| T035 | Великий → від’єднаний | UI/PlayerHost.swift:123 · PlayerHost.body | кінець закриття | identity | P1 P2 P12 | висока | mounted керує всією гілкою |
| T036 | Міні ↔ назва та транспорт | UI/PlayerHost.swift:228 · PlayerMatch.body | частка | прямо | P7 P9 | висока | масштаб та зсув від глобальних рамок |
| T037 | Міні → сусідня пісня | UI/PlayerViews.swift:84 · MiniPlayer.swipe | свайп вбік | за станом | P6 P11 | висока | next / previous |
| T038 | Play ↔ pause | UI/PlayerViews.swift:199 · PlayPauseButton.body | стан плеєра | quick + SF | P1 | висока | заміна символу |
| T039 | Буферизація ↔ індикатор | UI/PlayerViews.swift:215 · PlayPauseButton.body | очікування | quick + spin | P12 | середня | стан loading |
| T040 | Планшет → черга | UI/PlayerViews.swift:262 · NowPlayingView.tablet | кнопка | iOS | P1 P8 | середня | showQueue |
| T041 | Планшет → текст | UI/PlayerViews.swift:263 · NowPlayingView.tablet | кнопка | iOS | P2 | середня | showLyrics |
| T042 | Планшет → еквалайзер | UI/PlayerViews.swift:264 · NowPlayingView.tablet | кнопка | iOS | P1 | середня | showEq |
| T043 | Планшет → плейлист | UI/PlayerViews.swift:265 · NowPlayingView.tablet | додавання | iOS | P4 | середня | addToPlaylist |
| T044 | Пісня → інша назва | UI/PhonePlayer.swift:95 · PhonePlayer.body | current.id | quick | P11 | висока | ідентичність блока за id |
| T045 | Старий фон → новий | UI/PhonePlayer.swift:198 · PhonePlayer.backdrop | готова картинка | standard | P6 P7 | висока | розмиття та градієнт |
| T046 | Мініобкладинка ↔ велика | UI/PhonePlayer.swift:212 · PhonePlayer.openingCover | рух хоста | прямо | P6 P7 P9 | висока | роль OpeningCover |
| T047 | Обкладинка → перегляд | UI/PhonePlayer.swift:147 · PhonePlayer.body | тап | iOS | P6 | середня | зафіксована картинка |
| T048 | Плеєр → дії | UI/PhonePlayer.swift:150 · PhonePlayer.body | три крапки | iOS | P11 | висока | окрема гілка actions |
| T049 | Плеєр → вибір виконавця | UI/PhonePlayer.swift:150 · PhonePlayer.body | натискання імені | iOS | P4 P6 | середня | гілка credit |
| T050 | Плеєр → додати до плейлиста | UI/PhonePlayer.swift:162 · PhonePlayer.body | вибір | iOS | P8 P10 | середня | прив’язка до активного власника |
| T051 | Плеєр → мікс | UI/PhonePlayer.swift:166 · PhonePlayer.body | пігулка | iOS | P11 | середня | показ MixSheet, без правок |
| T052 | Дії → виконавець або альбом у вкладці | UI/PhonePlayer.swift:232 · PhonePlayer.openInTab | вибір | iOS | P10 P11 | висока | закриття перед router, затримка для меню |
| T053 | Дії → інформація | UI/PhonePlayer.swift:154 · PhonePlayer.body | вибір | sheet | P10 P11 | середня | відкладений показ |
| T054 | Обкладинка ↔ черга | UI/PhonePlayer.swift:655 · PhonePlayer.show | кнопка | sheet | P1 P4 P8 P10 | висока | мала комірка і список |
| T055 | Обкладинка ↔ текст | UI/PhonePlayer.swift:655 · PhonePlayer.show | кнопка або авто | sheet | P2 P6 P10 | висока | заміна media |
| T056 | Обкладинка ↔ Схожі | UI/PhonePlayer.swift:655 · PhonePlayer.show | панель | sheet | P4 P10 | середня | спільна зміна panel |
| T057 | Черга ↔ Схожі | UI/PhonePlayer.swift:655 · PhonePlayer.show | сегмент | quick + heading | P4 P8 P10 | висока | обидва списки в ZStack |
| T058 | Текст ↔ черга | UI/PhonePlayer.swift:655 · PhonePlayer.show | кнопки | sheet + quick | P8 P10 | висока | зміна panel |
| T059 | Текст ↔ Схожі | UI/PhonePlayer.swift:655 · PhonePlayer.show | перемикання | sheet + quick | P4 P10 | середня | ідентичність за panel |
| T060 | Інформація ↔ інша панель | UI/PhonePlayer.swift:655 · PhonePlayer.show | кнопка | sheet | P4 P10 | середня | перемикання без польоту |
| T061 | Панель → велика обкладинка | UI/PhonePlayer.swift:415 · PhonePlayer.heading | свайп заголовка | sheet | P9 P10 | висока | show nil |
| T062 | Черга ↔ зміна порядку | UI/PhonePlayer.swift:493 · PhonePlayer.queueBar | кнопка, Готово | standard | P4 P8 | висока | queueEditing |
| T063 | Неактивний мікс ↔ активна рамка | UI/PhonePlayer.swift:539 · PhonePlayer.transport | mixing | standard | P7 | середня | обведення з тінню |
| T064 | Неактивна ↔ активна кнопка | UI/PhonePlayer.swift:606 · PhonePlayer.bottomIcon | вибір | quick | P10 | низька | стан active |
| T065 | Повтор → наступний режим | UI/PhonePlayer.swift:622 · PhonePlayer.repeatButton | тап | quick + SF | P1 | низька | repeatMode |
| T066 | Звичайний ↔ випадковий порядок | UI/PhonePlayer.swift:631 · PhonePlayer.shuffle | тап | quick | P1 P11 | середня | shuffled |
| T067 | Попередня якість → детальна | UI/PlayerCoverCarousel.swift:36 · PlayerPicture.body | готове фото | quick | P6 | висока | перехід за ідентичністю UIImage |
| T068 | Обкладинка ↔ сусідня | UI/PlayerCoverCarousel.swift:170 · PlayerCoverCarousel.swipe | drag / повернення | прямо + standard | P4 P6 P9 | висока | зсуви вікна |
| T069 | Обкладинка → нова пісня | UI/PlayerCoverCarousel.swift:187 · PlayerCoverCarousel.swipe | горизонтальний кидок | standard | P10 P11 | висока | select і відкладене load |
| T070 | Грає ↔ пауза | UI/PlayerCoverCarousel.swift:209 · PlayerCoverCarousel.cover | isPlaying | sheet | P6 P9 | висока | масштаб 1 або 0,86 |
| T071 | Шкала ↔ утримання | UI/PhonePlayerTimeline.swift:55 · PhonePlayerTimeline.body | drag | standard | P2 P9 | висока | висота 6 або 14 |
| T072 | Поточна позиція → обрана | UI/PhonePlayerTimeline.swift:97 · PhonePlayerTimeline.gesture | дотик, drag | прямо | P2 P11 | висока | відносна зміна, seek |
| T073 | Тиша ↔ пульсація | UI/PhonePlayerTimeline.swift:90 · PhonePlayerTimeline.track | буферизація | pulse | P12 | низька | phaseAnimator |
| T074 | Завантаження ↔ картинка або помилка | UI/PhonePlayerArt.swift:42 · PhonePlayerArt.body | відповідь | standard | P6 | середня | failed |
| T075 | Фото ↔ збільшення | UI/PhonePlayerArt.swift:129 · ArtworkScroller.zoomAtTap | подвійний тап, pinch | UIScrollView | P6 | середня | zoomAtTap |
| T076 | Збереження → Фото або помилка | UI/PhonePlayerArt.swift:35 · PhonePlayerArt.body | кнопка | opacity / iOS | P6 | низька | saved та alert |
| T077 | Оцінка ↔ знята оцінка | UI/PhonePlayerActions.swift:44 · PhonePlayerRating.body | дотик | quick + SF | P10 | низька | заміна символу |
| T078 | Таймер ↔ варіанти | UI/PhonePlayerActions.swift:60 · PhoneSleepRow.body | розкриття, вибір | standard | P1 P9 | середня | open |
| T079 | Дія → підтвердження | UI/PhonePlayerActions.swift:146 · PhoneDownloadButton.body | тап | iOS | P11 | середня | confirmationDialog |
| T080 | Дії → пристрої | UI/PhonePlayerActions.swift:219 · PhonePlayerActions.body | вибір | iOS | P11 | середня | NavigationLink |
| T081 | Дії → сторінка авторства | UI/PhonePlayerActions.swift:240 · PhonePlayerActions.body | вибір | iOS | P6 P10 | середня | credit |
| T082 | Дії → еквалайзер | UI/PhonePlayerActions.swift:241 · PhonePlayerActions.body | вибір | iOS | P1 | середня | equalizer |
| T083 | Дії → додавання | UI/PhonePlayerActions.swift:242 · PhonePlayerActions.body | вибір | iOS | P8 P10 | середня | sheet з Binding |
| T084 | Рядок → дії | UI/PhonePlayerPanels.swift:75 · PhonePlayerQueue.queueRow | утримання | iOS | P11 | середня | contextMenu |
| T085 | Пісня → видалена | UI/PhonePlayerPanels.swift:106 · PhonePlayerQueue.remove | свайп | standard | P4 P8 P10 | висока | remove і запам’ятовування |
| T086 | Список ↔ перестановка | UI/PhonePlayerPanels.swift:128 · PhonePlayerQueue.list | режим | standard | P4 P8 | висока | зміна списку |
| T087 | Черга → новий склад | UI/PhonePlayerPanels.swift:200 · PhonePlayerQueue.queueList | count, autoplayFrom | standard | P4 P8 P10 | висока | кілька animation |
| T088 | Попередній → активний рядок | UI/PhonePlayerPanels.swift:202 · PhonePlayerQueue.queueList | index | standard | P11 | висока | транзакція всього списку |
| T089 | Відкриття → збережена позиція | UI/PhonePlayerPanels.swift:210 · PhonePlayerQueue.queueList | поява | scrollTo | P4 P8 | середня | поточний або верхній рядок |
| T090 | Далеко → зараз грає | UI/PhonePlayerPanels.swift:228 · PhonePlayerQueue.queueList | кнопка | standard | P4 P5 | висока | повторна побудова id |
| T091 | Видалення → повернення | UI/PhonePlayerPanels.swift:250 · PhonePlayerQueue.body | кнопка | standard | P4 P8 P10 | висока | restore |
| T092 | Поточний поза екраном ↔ вказівник | UI/PhonePlayerPanels.swift:265 · PhonePlayerQueue.body | прокрутка | quick | P8 | середня | away |
| T093 | Черга → мікс | UI/PhonePlayerPanels.swift:277 · PhonePlayerQueue.body | вибір | iOS | P11 | середня | mixPanel |
| T094 | Черга → підтвердження очищення | UI/PhonePlayerPanels.swift:315 · PhoneQueueActions.body | тап | iOS | P4 P11 | середня | діапазон після поточної |
| T095 | Схожі → вибір або помилка | UI/PhonePlayerPanels.swift:450 · PhonePlayerRelated.body | відповідь, повтор | standard | P4 P8 | середня | failed і loading |
| T096 | Інформація → деталі | UI/PhonePlayerPanels.swift:569 · PhonePlayerInfo.body | відповідь | standard | P4 P9 | середня | details |
| T097 | Деталі → коментарі | UI/PhonePlayerPanels.swift:570 · PhonePlayerInfo.body | запит | standard | P8 P9 | середня | comments |
| T098 | Опис ↔ повністю | UI/PhonePlayerPanels.swift:646 · PhonePlayerInfo.remoteInfo | кнопка | standard | P4 P9 | середня | expanded |
| T099 | Рядок → піднята картка | UI/PhoneQueueReorder.swift:206 · PhoneQueueReorderList.dragGesture | утримання, drag | quick + прямо | P4 P8 P9 | висока | зсув поверх списку |
| T100 | Сусіди → нові місця | UI/PhoneQueueReorder.swift:135 · PhoneQueueReorderList.element | нова ціль | standard | P8 P10 | висока | зсуви й прозорість |
| T101 | Картка → місце або скасування | UI/PhoneQueueReorder.swift:224 · PhoneQueueReorderList.finish | відпускання | standard | P8 P10 | висока | finish, cancel |
| T102 | Край → наступний рядок | UI/PhoneQueueReorder.swift:265 · PhoneQueueReorderList.scroll | утримання | edgeScroll | P8 P10 | висока | scrollTo |
| T103 | Запит → слова або помилка | UI/PhonePlayerLyrics.swift:311 · PhonePlayerLyrics.body | відповідь | standard | P2 P4 P8 | висока | кілька тригерів |
| T104 | Запит дозволу → текст | UI/PhonePlayerLyrics.swift:313 · PhonePlayerLyrics.body | вибір | standard | P10 | середня | askLRCLib |
| T105 | Текст → імпорт або помилка | UI/PhonePlayerLyrics.swift:316 · PhonePlayerLyrics.body | файл | iOS | P4 | середня | fileImporter, alert |
| T106 | Текст → підтвердження | UI/PhonePlayerLyrics.swift:326 · PhonePlayerLyrics.body | меню | iOS | P4 | низька | confirmationDialog |
| T107 | Текст ↔ налаштування | UI/PhonePlayerLyrics.swift:546 · PhonePlayerLyrics.controls | кнопка | standard | P9 P10 | середня | show |
| T108 | Рядок → наступний | UI/PhonePlayerLyrics.swift:691 · PhonePlayerLyrics.lines | годинник | sheet / без руху | P2 P8 P10 | висока | транзакція scrollTo |
| T109 | Ручна прокрутка → слідування | UI/PhonePlayerLyrics.swift:702 · PhonePlayerLyrics.lines | тап | quick | P2 P8 | середня | follow |
| T110 | Слово → підсвічене | UI/PhonePlayerLyrics.swift:783 · ProgressiveLine.body | час | TimelineView | P2 P7 P12 | висока | пауза за станом |
| T111 | Мікс → редактор | UI/MixSheet.swift:35 · MixSheet.body | тап | iOS | P1 P11 | висока | лише інвентаризація |
| T112 | Рядок → виділений | UI/MixSheet.swift:159 · MixSheet.tapChip | вибір | quick | P10 | середня | highlighted |
| T113 | Хвиля ↔ масштаб | UI/MixEditor.swift:349 · MixEditor.stage | pinch | прямо | P7 P9 | висока | MagnifyGesture |
| T114 | Ручка → час | UI/MixEditor.swift:620 · MixEditor.dragGesture | drag | прямо | P7 P9 | висока | DragGesture |
| T115 | Панель ↔ повна | UI/MixEditor.swift:777 · MixEditor.folded | тап, drag | standard | P9 P10 | висока | expanded |
| T116 | Порожня колонка → факти | Player/Transitions/MixFacts.swift:110 · MixFactsColumn.body | зміна ключа | локальна easeOut | P3 | низька | виняток за межами дозволених правок |

## Вміст, списки та профіль

| № | Звідки → куди | Файл · функція | Запуск | Крива | Ризики | Помітність | ДОВЕДЕНО в коді |
|---|---|---|---|---|---|---|---|
| T117 | Заглушка → фото | UI/MusicViews.swift:48 · RemoteImage.body | завантаження | quick / standard | P6 | висока | picture з preview |
| T118 | Рядок ↔ активний | UI/MusicViews.swift:125 · SongRow.body | нова пісня | SF | P1 P3 | середня | variableColor |
| T119 | Картка → альбом | UI/MusicViews.swift:282 · ItemLink.body | тап | iOS | P4 P6 P8 | висока | MusicRoute.album |
| T120 | Картка → плейлист | UI/MusicViews.swift:284 · ItemLink.body | тап | iOS | P4 P6 P8 | висока | MusicRoute.playlist |
| T121 | Картка → виконавець | UI/MusicViews.swift:289 · ItemLink.body | тап | iOS | P4 P6 | висока | artist або performer |
| T122 | Головна ↔ ще полиці | UI/MusicViews.swift:488 · HomeView.phoneHome | тап | standard | P4 P8 | середня | showMore |
| T123 | Головна → дані або збій | UI/MusicViews.swift:500 · HomeView.phoneHome | відповідь | standard | P4 P6 P8 | висока | loading |
| T124 | Пошук ↔ історія | UI/MusicViews.swift:678 · SearchView.body | фокус, очищення | iOS | P4 P8 | середня | список запитів |
| T125 | Пошук → результати, порожньо або збій | UI/MusicViews.swift:731 · SearchView.body | відповідь | standard | P4 P8 P9 | висока | loading |
| T126 | Поле ↔ клавіатура | UI/MusicViews.swift:739 · SearchView.body | фокус або скасування | iOS | P9 P10 | висока | searchable |
| T127 | Результат → власний плейлист | UI/MusicViews.swift:807 · SearchView.localPlaylist | тап | iOS | P4 P8 | середня | UserPlaylistView |
| T128 | Запит → підказки | UI/MusicViews.swift:911 · SearchView.searchRows | введення | за станом | P4 P8 | висока | rows з id за текстом |
| T129 | Сторінка → дані або помилка | UI/MusicViews.swift:1051 · BrowsePageView.body | відповідь | standard | P4 P6 P9 | висока | перевірка page |
| T130 | Сторінка → повідомлення | UI/MusicViews.swift:1081 · BrowsePageView.body | notice | toast | P9 | низька | phoneToast |
| T131 | Дія сторінки → інший значок | UI/MusicViews.swift:1203 · BrowsePageView.circle | стан | quick + SF | P10 | низька | symbol |
| T132 | Пісня → меню з прев’ю | UI/MenuPreview.swift:54 · View.phoneSongMenu | утримання | iOS | P6 P11 | висока | SongMenu |
| T133 | Картка → меню з прев’ю | UI/MenuPreview.swift:61 · View.phoneItemMenu | утримання | iOS | P6 P11 | висока | ItemMenu |
| T134 | Головна ↔ редагування | UI/PhoneTasteHome.swift:128 · PhoneTasteHome.body | утримання, Готово | standard | P4 P7 P8 P10 | висока | editing |
| T135 | Завантаження → полиці або збій | UI/PhoneTasteHome.swift:136 · PhoneTasteHome.body | відповідь | standard | P4 P6 P8 | висока | loading |
| T136 | Полиці → нові рекомендації | UI/PhoneTasteHome.swift:220 · PhoneTasteHome.updateButton | оновлення | standard | P4 P8 P10 | висока | update |
| T137 | Мікс → меню | UI/PhoneTasteHome.swift:349 · PhoneTasteHome.mixCard | утримання | iOS | P6 P11 | середня | contextMenu |
| T138 | Плитка → меню | UI/PhoneTasteHome.swift:407 · PhoneTasteHome.quickAccess | утримання | iOS | P6 P11 | середня | contextMenu |
| T139 | Плитка → вподобані | UI/PhoneTasteHome.swift:426 · PhoneTasteHome.tileLink | тап | iOS | P4 P8 | середня | LikedSongs |
| T140 | Плитка → завантажені | UI/PhoneTasteHome.swift:428 · PhoneTasteHome.tileLink | тап | iOS | P4 P8 | середня | Downloads |
| T141 | Плитка → історія | UI/PhoneTasteHome.swift:430 · PhoneTasteHome.tileLink | тап | iOS | P3 P8 | середня | History |
| T142 | Плитка → плейлист | UI/PhoneTasteHome.swift:432 · PhoneTasteHome.tileLink | тап | iOS | P4 P8 | середня | UserPlaylist |
| T143 | Плитка → сторінка каталогу | UI/PhoneTasteHome.swift:434 · PhoneTasteHome.tileLink | тап | iOS | P4 P6 | середня | BrowsePage |
| T144 | Плитка → виконавець | UI/PhoneTasteHome.swift:436 · PhoneTasteHome.tileLink | тап | iOS | P4 P8 | середня | NavigationLink |
| T145 | Швидкий вибір → нові треки | UI/PhoneTasteHome.swift:524 · PhoneTasteHome.quickPicks | оновлення | без інтерполяції id | P4 P8 | висока | animation nil для tracks |
| T146 | Головна → виконавець | UI/PhoneTasteHome.swift:539 · PhoneTasteHome.artistRow | тап | iOS | P4 P6 | середня | MusicRoute |
| T147 | Чернетка → початкова | UI/HomeEditMode.swift:23 · HomeEditBar.body | скидання | standard | P4 P10 | середня | session.reset |
| T148 | Чернетка → збережена | UI/HomeEditMode.swift:33 · HomeEditBar.body | Готово | standard | P4 P11 | висока | session.finish |
| T149 | Видалене → повернене | UI/HomeEditMode.swift:62 · HomeEditUndoNote.body | кнопка | standard | P8 P10 | середня | restore |
| T150 | Дія ↔ примітка повернення | UI/HomeEditMode.swift:80 · HomeEditUndoNote.body | зміна сесії | standard | P9 | середня | перехід opacity |
| T151 | Плитка або секція → дії | UI/HomeEditMode.swift:151 · HomeEditContent.body | тап | iOS | P8 P9 | середня | selected |
| T152 | Редактор → нова плитка | UI/HomeEditMode.swift:152 · HomeEditContent.body | додати | iOS | P6 P9 | середня | HomePinSheet |
| T153 | Плитка → видалена | UI/HomeEditMode.swift:226 · HomeEditContent.minus | мінус | standard | P4 P8 | середня | action |
| T154 | Плитка ↔ інший розмір | UI/HomeEditMode.swift:244 · HomeEditContent.resize | вибір | standard | P8 P9 | висока | зміна draft |
| T155 | Приховане → видиме | UI/HomeEditMode.swift:372 · HomeEditContent.chip | чип | standard | P4 P8 | середня | зміна draft |
| T156 | Картка → піднята | UI/HomeEditMode.swift:406 · HomeEditContent.lift | утримання | quick | P7 P9 | висока | lift |
| T157 | Картка → позиція пальця | UI/HomeEditMode.swift:412 · HomeEditContent.move | drag | прямо | P4 P8 P9 | висока | move та retarget |
| T158 | Сусіди → перестановка | UI/HomeEditMode.swift:432 · HomeEditContent.retarget | нова комірка | standard | P4 P8 P10 | висока | retarget |
| T159 | Картка → відпущена | UI/HomeEditMode.swift:443 · HomeEditContent.drop | відпускання | standard | P7 P9 | висока | drop |
| T160 | Плитка → сусідня комірка | UI/HomeEditMode.swift:485 · HomeEditContent.step | крок | standard | P8 P9 | середня | step id |
| T161 | Секція → нова позиція | UI/HomeEditMode.swift:489 · HomeEditContent.step | крок | standard | P8 P9 | середня | step section |
| T162 | Спокій ↔ хитання | UI/HomeEditMode.swift:652 · HomeWobble.body | редагування | wobble | P7 P12 | висока | phaseAnimator |
| T163 | Варіант → закріплена плитка | UI/HomeEditor.swift:67 · HomePinSheet.row | вибір | standard | P4 P8 | середня | зміна стану |
| T164 | Медіатека → вподобані | UI/LibraryHome.swift:98 · LibraryHome.chips | тап | iOS | P4 P8 | середня | chip |
| T165 | Медіатека → завантажені | UI/LibraryHome.swift:99 · LibraryHome.chips | тап | iOS | P4 P8 | середня | chip |
| T166 | Медіатека → плейлисти | UI/LibraryHome.swift:100 · LibraryHome.chips | тап | iOS | P4 P8 | висока | chip |
| T167 | Медіатека → альбоми | UI/LibraryHome.swift:101 · LibraryHome.chips | тап | iOS | P4 P6 | висока | LibraryGroups |
| T168 | Медіатека → виконавці | UI/LibraryHome.swift:104 · LibraryHome.chips | тап | iOS | P4 P6 | висока | LibraryGroups |
| T169 | Медіатека → колекція | UI/LibraryHome.swift:105 · LibraryHome.chips | тап | iOS | P4 P8 | висока | LibraryGroupPage |
| T170 | Медіатека → на пристрої | UI/LibraryHome.swift:109 · LibraryHome.chips | тап | iOS | P4 P8 | середня | onDevice |
| T171 | Полиця → плейлист | UI/LibraryHome.swift:174 · LibraryHome.playlists | тап | iOS | P4 P8 | середня | UserPlaylist |
| T172 | Полиця → виконавець | UI/LibraryHome.swift:190 · LibraryHome.performers | тап | iOS | P4 P6 | середня | LibraryGroupPage |
| T173 | Чип → обчислений колір | UI/LibraryHome.swift:248 · LibraryChipLabel.body | фото | quick | P6 P7 | середня | tone |
| T174 | Виконавець → колір портрета | UI/LibraryHome.swift:405 · LibraryArtistCard.body | фото | quick | P6 P7 | середня | tone |
| T175 | Локальні → вибір файлів | UI/LibraryView.swift:27 · LibraryView.body | імпорт | iOS | P4 P11 | середня | fileImporter |
| T176 | Імпорт → результат | UI/LibraryView.swift:37 · LibraryView.body | бібліотека | standard | P4 P8 P9 | середня | накладка |
| T177 | Медіатека → налаштування | UI/LibraryView.swift:57 · LibraryView.phoneLibrary | тап | iOS | P4 | середня | SettingsView |
| T178 | Медіатека → історія | UI/LibraryView.swift:126 · LibraryView.historyLink | тап | iOS | P3 P8 | середня | History |
| T179 | Медіатека → статистика | UI/LibraryView.swift:132 · LibraryView.statisticsLink | тап | iOS | P3 P4 | середня | Stats |
| T180 | Медіатека → черга | UI/LibraryView.swift:138 · LibraryView.queueLink | тап | iOS | P1 P8 | середня | QueueView |
| T181 | Локальна пісня → дії зліва | UI/LibraryView.swift:172 · ImportedTrackRows.body | свайп | iOS | P11 | середня | leading |
| T182 | Локальна пісня → дії справа | UI/LibraryView.swift:176 · ImportedTrackRows.body | свайп | iOS | P11 | середня | trailing |
| T183 | Група → пісні | UI/LibraryView.swift:256 · LibraryGroups.body | тап | iOS | P4 P8 | висока | LibraryGroupPage |
| T184 | Група → каталог | UI/LibraryView.swift:287 · LibraryGroupPage.body | тап | iOS | P4 P6 | середня | BrowsePage |
| T185 | Плейлист → дії | UI/LibraryMusicViews.swift:41 · PlaylistsView.body | свайп | iOS | P4 P8 | середня | swipeActions |
| T186 | Плейлисти → відфільтровані | UI/LibraryMusicViews.swift:52 · PlaylistsView.body | введення | iOS | P4 P8 | середня | searchable |
| T187 | Плейлисти → копії | UI/LibraryMusicViews.swift:65 · PlaylistsView.body | вибір | iOS | P4 | середня | backups |
| T188 | Плейлист → підтвердження видалення | UI/LibraryMusicViews.swift:67 · PlaylistsView.body | тап | iOS | P11 | середня | alert |
| T189 | Список → власний плейлист | UI/LibraryMusicViews.swift:78 · PlaylistsView.link | тап | iOS | P4 P8 | висока | UserPlaylist |
| T190 | Список → нова назва | UI/LibraryMusicViews.swift:110 · PlaylistActionPresentation.body | створення | iOS | P9 | середня | naming |
| T191 | Список → імпорт | UI/LibraryMusicViews.swift:113 · PlaylistActionPresentation.body | вибір | iOS | P4 | середня | ImportPlaylist |
| T192 | Плейлист → стан завантаження | UI/LibraryMusicViews.swift:182 · UserPlaylistView.content | отримані дані | quick | P4 | середня | downloaded |
| T193 | Плейлист → перейменування | UI/LibraryMusicViews.swift:216 · UserPlaylistView.content | дія | iOS | P9 | середня | renaming |
| T194 | Плейлист → нова обкладинка | UI/LibraryMusicViews.swift:221 · UserPlaylistView.content | дія | iOS | P6 | середня | PlaylistArtPicker |
| T195 | Плейлист → експорт або збій | UI/LibraryMusicViews.swift:222 · UserPlaylistView.content | дія | iOS | P4 | середня | fileExporter |
| T196 | Плейлист → велика обкладинка | UI/LibraryMusicViews.swift:230 · UserPlaylistView.content | тап | iOS | P6 | середня | showArtwork |
| T197 | Список ↔ редагування | UI/LibraryMusicViews.swift:361 · UserPlaylistView.actions | тап | standard | P8 P10 | висока | editMode |
| T198 | Додавання ↔ поле назви | UI/LibraryMusicViews.swift:421 · AddToPlaylistSheet.newPlaylist | кнопка | standard | P9 | середня | naming |
| T199 | Імпорт → файл | UI/LibraryMusicViews.swift:534 · ImportPlaylistSheet.body | вибір | iOS | P4 | середня | fileImporter |
| T200 | Завантажені → видалення | UI/LibraryMusicViews.swift:660 · DownloadsView.body | свайп | iOS | P4 P8 | середня | swipeToRemove |
| T201 | Історія → видалення | UI/LibraryMusicViews.swift:718 · HistoryView.body | свайп | iOS | P3 P8 | середня | swipeToRemove |
| T202 | Історія → підтвердження | UI/LibraryMusicViews.swift:725 · HistoryView.body | очищення | iOS | P3 | середня | діалог |
| T203 | Список → завантаження або порожньо | UI/LibraryMusicViews.swift:764 · LyricsSheet.body | стан | standard | P8 P9 | середня | state |
| T204 | Статистика → підтвердження | UI/LibraryMusicViews.swift:788 · StatsUnavailableRow.body | дія | iOS | P3 | середня | діалог |
| T205 | Обкладинка → Фото | UI/PlaylistArt.swift:111 · PlaylistArtPicker.body | вибір | iOS | P6 | середня | PhotosPicker |
| T206 | Вибір обкладинки → пошук | UI/PlaylistArt.swift:146 · PlaylistArtPicker.body | введення | iOS | P4 P6 | середня | searchable |
| T207 | Пошук → настрій | UI/SearchSectionViews.swift:59 · MoodsSection.body | тап | iOS | P4 P6 P8 | середня | MoodPage |
| T208 | Пошук → чарти | UI/SearchSectionViews.swift:96 · ChartSection.body | тап | iOS | P4 P6 | середня | BrowsePage |
| T209 | Жанр → обкладинки | Music/GenreArt.swift:98 · GenreArt.publish | пакет даних | standard | P6 P10 | середня | merge |
| T210 | Виконавець → біографія | UI/ArtistAboutViews.swift:55 · ArtistAboutSection.body | тап | iOS | P4 P9 | середня | open |
| T211 | Фото → нова конфігурація | UI/ArtistAboutViews.swift:133 · ArtistAboutPress.makeBody | зміна | quick | P6 | середня | configuration |
| T212 | Виконавець → контекстні дії | UI/ArtistAboutViews.swift:167 · ArtistAboutLinks.body | утримання | iOS | P6 | середня | contextMenu |
| T213 | Заголовок → повний опис | UI/CollectionHeader.swift:71 · CollectionHeader.body | тап | iOS | P9 | середня | reading |
| T214 | Кнопка ↔ зайнята | UI/CollectionHeader.swift:93 · CollectionHeader.label | дія | quick + SF | P11 | середня | busy |
| T215 | Прокрутка ↔ компактний заголовок | UI/CollectionHeader.swift:231 · View.pinnedSearch | поріг | quick | P7 P9 | висока | shown |
| T216 | Профіль → подія | UI/AccountView.swift:63 · AccountView.body | досягнення | iOS | P3 P6 | середня | moment |
| T217 | Профіль → редагування | UI/AccountView.swift:67 · AccountView.body | тап | iOS | P6 | середня | editing |
| T218 | Профіль → список профілів | UI/AccountView.swift:70 · AccountView.body | тап | iOS | P4 | середня | profiles |
| T219 | Профіль → поділитися | UI/AccountView.swift:76 · AccountView.body | тап | iOS | P6 | середня | sharing |
| T220 | Велика шапка ↔ компактна | UI/AccountView.swift:142 · AccountView.head | прокрутка | quick | P7 P9 | висока | collapsed |
| T221 | Профіль → статистика | UI/AccountView.swift:280 · AccountView.topArtists | тап | iOS | P3 P4 | висока | StatsView |
| T222 | Профіль → виконавець | UI/AccountView.swift:318 · AccountView.artistCircle | тап | iOS | P4 P6 | середня | BrowsePage |
| T223 | Профіль → топ місяця | UI/AccountView.swift:360 · AccountView.monthlyRow | тап | iOS | P3 P4 | середня | MonthlyTop |
| T224 | Кнопка → відгук | UI/AccountView.swift:486 · AccountView.badgeRow | дія | SF | P7 | низька | bounce |
| T225 | Фото → кадрування | UI/AccountView.swift:611 · ProfileEditor.body | вибір | iOS | P6 | середня | cropping |
| T226 | Профіль → Фото | UI/AccountView.swift:655 · ProfileEditor.pictureCard | тап | iOS | P6 | середня | PhotosPicker |
| T227 | Зображення → зсув | UI/ImageCropSheet.swift:74 · ImageCropSheet.body | drag | прямо | P6 P9 | середня | одночасний жест |
| T228 | Зображення → масштаб | UI/ImageCropSheet.swift:80 · ImageCropSheet.body | pinch | прямо | P6 P9 | середня | MagnifyGesture |
| T229 | Подія → відкрите кільце | UI/BondMomentView.swift:54 · BondMomentView.appear | поява | quick + ring | P6 P7 | середня | reveal |
| T230 | Кільце → підсвічування | UI/BondMomentView.swift:58 · BondMomentView.appear | завершення | sheet | P7 | середня | glow |
| T231 | Подія → поділитися | UI/BondMomentView.swift:43 · BondMomentView.body | тап | iOS | P6 | середня | sharing |
| T232 | Кільце → деталі | UI/BondViews.swift:28 · ArtistBondLine.body | тап | iOS | P3 P9 | середня | BondSheet |
| T233 | Деталі → поділитися | UI/BondViews.swift:112 · BondSheet.body | тап | iOS | P6 | низька | sharing |
| T234 | Кільце → виконавець | UI/BondViews.swift:223 · MonthlyTopView.row | тап | iOS | P4 P6 | середня | BrowsePage |
| T235 | Профіль → дії | UI/ProfilesView.swift:33 · ProfilesView.body | утримання | iOS | P6 | середня | contextMenu |
| T236 | Профіль → підтвердження | UI/ProfilesView.swift:74 · ProfilesView.body | вибір | iOS | P4 P13 | висока | діалог |
| T237 | Профіль → ім’я | UI/ProfilesView.swift:91 · ProfilesView.body | тап | iOS | P9 | середня | naming |
| T238 | Профілі → результат або збій | UI/ProfilesView.swift:97 · ProfilesView.body | збереження | toast / iOS | P4 | середня | done, alert |
| T239 | Статистика → період | UI/StatsView.swift:161 · StatsView.periodBar | тап | quick | P3 P4 P8 | висока | days |
| T240 | Вік ↔ вибір | UI/StatsView.swift:394 · MusicAgeGame.body | кнопка | quick + numeric | P4 | низька | guess |
| T241 | Припущення ↔ відповідь | UI/StatsView.swift:399 · MusicAgeGame.body | кнопка | quick | P9 | низька | revealed |
| T242 | Видалення → відновлення | UI/RemovalUndo.swift:73 · UndoBar.body | тап | standard | P4 P8 | середня | Повернути |
| T243 | Видалення ↔ примітка | UI/RemovalUndo.swift:82 · UndoBar.body | кількість | standard | P9 | середня | count |

## Налаштування, спільні компоненти та життєвий цикл

| № | Звідки → куди | Файл · функція | Запуск | Крива | Ризики | Помітність | ДОВЕДЕНО в коді |
|---|---|---|---|---|---|---|---|
| T244 | Край екрана → автопрокрутка | UI/HomeEditMode.swift:675 · HomeAutoScroller.run | утримання | програмно | P8 P9 P12 | висока | HomeAutoScroller |
| T245 | Початкова → виміряна висота | UI/PhoneCompactSheet.swift:36 · PhoneCompactSheet.body | layout | iOS | P9 | висока | height від геометрії |
| T246 | Сторінка авторства → плейлист | UI/PlayerArtist.swift:153 · PlayerCreditPage.body | додати | iOS | P8 | середня | addToPlaylist |
| T247 | Завантаження → сторінка | UI/PlayerArtist.swift:175 · PlayerCreditPage.content | дані | phoneFade | P4 P6 | висока | стан запиту |
| T248 | Авторство → вибір виконавця | UI/PlayerArtist.swift:188 · PlayerCreditPage.chooser | кілька імен | iOS | P4 P9 | середня | PhoneCompactSheet |
| T249 | Вибір смаків ↔ відмітка | UI/PhoneTastePicker.swift:182 · PhoneTastePicker.artistButton | тап | quick | P6 P9 | середня | зміна choices |
| T250 | Вступ → оновлена добірка | UI/PhoneTastePicker.swift:173 · PhoneTastePicker.body | зміна | quick | P4 P6 | середня | із перевіркою Reduce Motion |
| T251 | Налаштування → профіль | UI/SettingsView.swift:52 · SettingsView.sections | тап | iOS | P3 P6 | середня | AccountView |
| T252 | Налаштування → звук | UI/SettingsView.swift:126 · SettingsView.destination | тап | iOS | P1 | середня | SoundOptions |
| T253 | Налаштування → відтворення | UI/SettingsView.swift:127 · SettingsView.destination | тап | iOS | P1 | середня | PlaybackOptions |
| T254 | Налаштування → мікс | UI/SettingsView.swift:128 · SettingsView.destination | тап | iOS | P1 | середня | MixSheet page |
| T255 | Налаштування → тексти | UI/SettingsView.swift:129 · SettingsView.destination | тап | iOS | P4 | середня | LyricsOptions |
| T256 | Налаштування → вигляд | UI/SettingsView.swift:130 · SettingsView.destination | тап | iOS | P7 | середня | CustomizeView |
| T257 | Налаштування → мова | UI/SettingsView.swift:131 · SettingsView.destination | тап | iOS | P4 P5 | середня | LanguageList |
| T258 | Налаштування → офлайн | UI/SettingsView.swift:132 · SettingsView.destination | тап | iOS | P1 P4 | середня | OfflineMusicView |
| T259 | Налаштування → рекомендації | UI/SettingsView.swift:133 · SettingsView.destination | тап | iOS | P3 P4 | середня | RecommendationOptions |
| T260 | Налаштування → комп’ютер | UI/SettingsView.swift:134 · SettingsView.destination | тап | iOS | P4 | середня | DevicesView |
| T261 | Налаштування → приватність | UI/SettingsView.swift:135 · SettingsView.destination | тап | iOS | P4 | середня | PrivacyOptions |
| T262 | Налаштування → про програму | UI/SettingsView.swift:136 · SettingsView.destination | тап | iOS | P4 | низька | AboutOptions |
| T263 | Планшет → пристрої | UI/SettingsView.swift:170 · SettingsView.tabletSettings | тап | iOS | P4 | середня | DevicesView |
| T264 | Планшет → імпорт | UI/SettingsView.swift:177 · SettingsView.tabletSettings | тап | iOS | P4 | середня | BackupImportView |
| T265 | Планшет → еквалайзер | UI/SettingsView.swift:192 · SettingsView.tabletSettings | кнопка | iOS | P1 | середня | showEq |
| T266 | Звук → еквалайзер | UI/SettingsView.swift:325 · SoundOptions.body | кнопка | iOS | P1 | середня | showEq |
| T267 | Відтворення → назва списку | UI/SettingsView.swift:423 · PlaybackOptions.body | вибір | iOS | P9 | низька | namingPlaylist |
| T268 | Рекомендації → фільтр | UI/SettingsView.swift:503 · RecommendationOptions.body | тап | iOS | P3 P4 | середня | ContentFilter |
| T269 | Рекомендації → приховані | UI/SettingsView.swift:507 · RecommendationOptions.body | тап | iOS | P4 P8 | середня | не цікавить |
| T270 | Рекомендації → підтвердження | UI/SettingsView.swift:531 · RecommendationOptions.body | тап | iOS | P4 | середня | діалог |
| T271 | Рекомендації → смаки | UI/SettingsView.swift:540 · RecommendationOptions.body | тап | iOS | P4 P6 | середня | picking |
| T272 | Приховане → повернути | UI/SettingsView.swift:569 · NotInterestedView.row | тап | standard | P4 P8 | середня | дія над списком |
| T273 | Приватність → сервіси | UI/SettingsView.swift:590 · PrivacyOptions.body | тап | iOS | P4 | низька | PrivacyServices |
| T274 | Приватність → підтвердження | UI/SettingsView.swift:625 · PrivacyOptions.body | тап | iOS | P11 | середня | діалог |
| T275 | Про програму → ліцензії | UI/SettingsView.swift:668 · AboutOptions.body | тап | iOS | P4 | низька | Licenses |
| T276 | Про програму → діагностика | UI/SettingsView.swift:670 · AboutOptions.body | тап | iOS | P4 | середня | PlaybackDiagnostics |
| T277 | Мова → вибрана | UI/SettingsView.swift:731 · TripPicker.body | тап | SF | P3 P5 | середня | зміна символу |
| T278 | Стиль → інші іконки | UI/SettingsKit.swift:299 · SettingsIconPicker.card | вибір | standard | P7 P10 | середня | stored |
| T279 | Поле → варіанти | UI/SettingsKit.swift:542 · PhoneChoice.show | тап | sheet | P7 P9 | середня | фіксація anchor |
| T280 | Варіанти → поле | UI/SettingsKit.swift:660 · PhoneChoiceHost.close | вибір або закриття | quick | P10 | середня | choice.open |
| T281 | Вигляд → теми | UI/CustomizeView.swift:36 · CustomizeView.body | тап | iOS | P7 | середня | PhoneSettings |
| T282 | Вигляд → помилка | UI/CustomizeView.swift:93 · CustomizeView.body | збій | iOS | P4 | низька | alert |
| T283 | Щільність ↔ інший стиль | UI/PhoneAppearance.swift:269 · PhoneSettings.body | вибір | quick | P7 P10 | висока | анімований стан |
| T284 | Насиченість → скинута | UI/PhoneAppearance.swift:286 · PhoneSettings.tuning | тап | standard | P7 P10 | середня | зміна палітри |
| T285 | Скло → інша прозорість | UI/PhoneAppearance.swift:295 · PhoneSettings.slider | повзунок | прямо | P7 | висока | Binding |
| T286 | Фон → Фото | UI/PhoneAppearance.swift:325 · PhoneSettings.extras | вибір | iOS | P6 | середня | PhotosPicker |
| T287 | Стара → нова палітра | UI/PhoneAppearance.swift:438 · ThemeStrip.card | тап | standard | P7 P10 | висока | ThemeStrip |
| T288 | Еквалайзер → назва | UI/EqualizerSheet.swift:48 · EqualizerSheet.body | зберегти | iOS | P9 | низька | naming |
| T289 | Пресет → дії | UI/EqualizerSheet.swift:161 · EqualizerSheet.presetShelf | утримання | iOS | P4 | середня | contextMenu |
| T290 | Вимкнено ↔ увімкнено | UI/EqualizerSheet.swift:198 · EqualizerSheet.tabletControls | перемикач | quick | P10 | середня | on |
| T291 | Смуги → рівні | UI/EqualizerSheet.swift:256 · EqualizerSheet.actions | скидання | standard | P9 | середня | flat |
| T292 | Регулятор → утримання | UI/EqualizerSheet.swift:394 · EqualizerGraph.body | довгий дотик | прямо | P9 | середня | LongPressGesture |
| T293 | Офлайн → звільнення місця | UI/OfflineMusicView.swift:66 · OfflineMusicView.freeSpaceLink | тап | iOS | P4 | середня | FreeSpace |
| T294 | Кількість → нова | UI/OfflineMusicView.swift:214 · OfflineMusicView.songPicker | вибір | numeric | P4 | середня | перехід тексту |
| T295 | Поїздка → пісні | UI/OfflineMusicView.swift:268 · OfflineMusicView.queuePicker | тап | iOS | P4 P8 | середня | TripPicker |
| T296 | Вибране → лічильник | UI/OfflineMusicView.swift:277 · OfflineMusicView.queuePicker | зміна | quick | P4 | середня | selection.count |
| T297 | Кеш → стан роботи | UI/OfflineMusicView.swift:296 · OfflineMusicView.queuePicker | оновлення | standard | P9 | середня | busy |
| T298 | Офлайн → завантажені | UI/OfflineMusicView.swift:372 · OfflineMusicView.settings | тап | iOS | P4 P8 | середня | Downloads |
| T299 | Очищення → результат | UI/StorageView.swift:66 · StorageSection.body | кінець | standard | P4 P9 | середня | done |
| T300 | Сховище → підтвердження | UI/StorageView.swift:89 · StorageSection.body | тап | iOS | P4 | середня | діалог |
| T301 | Сховище → розміри | UI/StorageView.swift:126 · StorageSection.ring | оновлення | standard | P4 P9 | висока | sizes |
| T302 | Категорії → вибрані | UI/StorageView.swift:127 · StorageSection.ring | тап | standard | P4 P9 | середня | chosen |
| T303 | Сховище → найбільші | UI/StorageView.swift:164 · StorageSection.row | тап | iOS | P4 P8 | середня | LargestDownloads |
| T304 | Завантажене → видалення | UI/StorageView.swift:333 · LargestDownloads.body | свайп | iOS | P4 P8 | середня | swipeActions |
| T305 | Місце → нове значення | UI/FreeSpaceView.swift:22 · FreeSpaceView.body | дані | numeric | P4 P9 | середня | contentTransition |
| T306 | Звільнення → підтвердження | UI/FreeSpaceView.swift:40 · FreeSpaceView.body | тап | iOS | P4 | середня | діалог |
| T307 | Звільнення → повідомлення | UI/FreeSpaceView.swift:44 · FreeSpaceView.body | результат | toast | P9 | низька | phoneToast |
| T308 | Пристрої → сканер | UI/DevicesView.swift:91 · DevicesView.body | тап | iOS | P11 | середня | QRScanner |
| T309 | Отримана копія → імпорт | UI/DevicesView.swift:92 · DevicesView.body | отримання | iOS | P4 | середня | fetchedBackup |
| T310 | Пристрої → немає копії | UI/DevicesView.swift:93 · DevicesView.body | відповідь | iOS | P4 | низька | alert |
| T311 | Пристрої → експорт на ПК | UI/DevicesView.swift:127 · DevicesView.backupSection | тап | iOS | P4 | середня | BackupExport |
| T312 | Пошук пристрою → стан зв’язку | UI/DevicesView.swift:316 · LinkHero.body | статус | standard + SF | P12 | середня | link.status |
| T313 | Копії → захищений експорт | UI/PhoneBackupView.swift:32 · BackupSections.body | вибір | iOS | P4 | середня | encrypted |
| T314 | Копії → JSON | UI/PhoneBackupView.swift:36 · BackupSections.body | вибір | iOS | P4 | середня | незашифрований експорт |
| T315 | Копії → відновлення з файлу | UI/PhoneBackupView.swift:42 · BackupSections.body | вибір | iOS | P4 | середня | BackupImport |
| T316 | Копії → локальний знімок | UI/PhoneBackupView.swift:47 · BackupSections.body | вибір | iOS | P4 | середня | snapshot |
| T317 | Експорт → вибір місця | UI/PhoneBackupView.swift:142 · BackupExportView.body | тап | iOS | P4 | середня | fileExporter |
| T318 | Експорт → готово | UI/PhoneBackupView.swift:151 · BackupExportView.body | завершення | iOS | P4 | низька | alert |
| T319 | Імпорт → очікування | UI/BackupImportView.swift:42 · BackupImportView.body | busy | phoneFade | P4 | середня | PhoneLoading |
| T320 | Відновлення → вибір файлу | UI/BackupImportView.swift:88 · BackupImportView.body | тап | iOS | P4 | середня | fileImporter |
| T321 | Підказка → спливне вікно | UI/InfoTip.swift:22 · InfoTip.body | тап | iOS | P9 | низька | popover |
| T322 | Підказка → компактна шторка | UI/InfoTip.swift:31 · InfoTip.body | тап | iOS | P9 | низька | sheet |
| T323 | Пропозиція → звіт | UI/DiagOffer.swift:107 · DiagOfferBanner.body | підтвердження | iOS | P4 | низька | report |
| T324 | Діагностика → звіт | UI/DiagSections.swift:22 · DiagSections.body | тап | iOS | P4 | низька | report |
| T325 | Кнопка ↔ натиснута | UI/PhoneButtons.swift:97 · View.pmPressed | дотик | quick | P9 | низька | pmPressed |
| T326 | Елемент ↔ проявлений | UI/PhoneDesign.swift:125 · View.phoneReveal | умова | quick | P10 | низька | phoneReveal |
| T327 | Очікування → індикатор | UI/PhoneLoading.swift:30 · PhoneLoading.body | late | standard | P12 | середня | спільний завантажувач |
| T328 | Сніг ↔ згасання | UI/PhoneSnow.swift:263 · SnowView.fade | видимість | Core Animation | P7 P12 | середня | opacity |
| T329 | Сніг → інша густота | UI/PhoneSnow.swift:272 · SnowView.change | налаштування | Core Animation | P7 P12 | середня | birthRate |
| T330 | Сніг ↔ вітер | UI/PhoneSnow.swift:301 · SnowView.makeEmitter | цикл | wind | P7 P12 | середня | зсув емітера |
| T331 | Активна → фон | App/PrivacyMusicApp.swift:165 · PrivacyMusicApp.appContent | scenePhase | iOS | P13 | висока | jobs і збереження |
| T332 | Фон → активна | App/PrivacyMusicApp.swift:170 · PrivacyMusicApp.appContent | scenePhase | iOS | P6 P13 | висока | оновлення ресурсів |
| T333 | Діагностика ↔ попередні версії | UI/DiagSections.swift:79 · DiagSummarySection.body | розкрити | iOS | P8 P9 | середня | showOlder |
| T334 | Пристрої ↔ ручна адреса | UI/DevicesView.swift:166 · DevicesView.findSection | розкрити | iOS | P9 | середня | DisclosureGroup |
| T335 | Еквалайзер ↔ точне налаштування | UI/EqualizerSheet.swift:87 · EqualizerSheet.phoneControls | розкрити | iOS | P9 | середня | fine |
| T336 | Плейлист → видалення пісні | UI/LibraryMusicViews.swift:184 · UserPlaylistView.content | свайп | iOS | P4 P8 | висока | swipeToRemove |
| T337 | Пісня → інше місце плейлиста | UI/LibraryMusicViews.swift:186 · UserPlaylistView.content | перетягування | iOS | P4 P8 | висока | onMove |
| T338 | Назва → створення плейлиста | UI/LibraryMusicViews.swift:439 · AddToPlaylistSheet.newPlaylist | ввід | iOS | P4 P11 | середня | onSubmit |
| T339 | Плейлисти → сортування | UI/LibraryMusicViews.swift:55 · PlaylistsView.body | тап | iOS | P4 P8 | середня | Picker |
| T340 | Плейлист → меню дій | UI/LibraryMusicViews.swift:213 · UserPlaylistView.content | тап | iOS | P11 | середня | actions |
| T341 | Пісні → сортування | UI/LibraryMusicViews.swift:285 · UserPlaylistView.sortRow | тап | iOS | P4 P8 | середня | order |
| T342 | Назва → підтвердження | UI/NameSheet.swift:33 · NameSheet.body | ввід | iOS | P9 | середня | commit |
| T343 | Введення → пошуковий запит | UI/MusicViews.swift:740 · SearchView.body | ввід | iOS | P4 P8 | висока | submit |
| T344 | Історія пошуку → змінений список | UI/MusicViews.swift:906 · SearchView.recentList | видалення | standard | P4 P8 | середня | recentList |
| T345 | Меню пісні → додаткові дії | UI/MusicViews.swift:187 · SongMenu.body | тап | iOS | P11 | середня | Menu |
| T346 | Каталог → меню збереження | UI/MusicViews.swift:1068 · BrowsePageView.body | тап | iOS | P4 P11 | середня | saveCopy |
| T347 | Смаки ↔ приховані елементи | UI/PhoneTastePicker.swift:89 · PhoneTastePicker.body | розкрити | iOS | P4 P8 | середня | showHidden |
| T348 | Смаки → поява виконавця | UI/PhoneTastePicker.swift:85 · PhoneTastePicker.body | оновлення | scale + opacity | P6 P9 | середня | transition |
| T349 | Планшетна черга → видалення | UI/PlayerViews.swift:417 · QueueView.body | свайп | iOS | P1 P8 | середня | onDelete |
| T350 | Планшетна черга → нове місце | UI/PlayerViews.swift:418 · QueueView.body | drag | iOS | P1 P8 | середня | onMove |
| T351 | Меню виконавця → фільтр | UI/ItemMenu.swift:31 · ItemMenu.body | тап | iOS | P3 | середня | FilterMenuButton |
| T352 | Меню колекції → дії з чергою | UI/ItemMenu.swift:54 · ItemMenu.collection | тап | iOS | P4 P11 | середня | завантаження та playNext |
| T353 | Пара → кількість тактів | UI/MixEditor.swift:433 · MixEditor.barsChip | тап | iOS | P10 | середня | barsChip |
| T354 | Рядок → ефекти | UI/MixEditor.swift:852 · MixEditor.rowView | тап | iOS | P10 | середня | Effect |
| T355 | Рядок → варіант налаштування | UI/MixEditor.swift:862 · MixEditor.rowView | тап | iOS | P10 | середня | Як є |
| T356 | Рядок → параметри | UI/MixEditor.swift:876 · MixEditor.rowView | тап | iOS | P10 | середня | розгалуження за row |
| T357 | Рядок вибору → системне меню | UI/PhoneDesign.swift:307 · PhoneChoiceRow.menu | тап | iOS | P9 | середня | Picker |
| T358 | Текст → меню налаштувань | UI/PhonePlayerLyrics.swift:535 · PhonePlayerLyrics.controls | тап | iOS | P9 | середня | controls |
| T359 | Черга → режим завершення | UI/PhonePlayerPanels.swift:334 · PhoneQueueEndRow.body | тап | iOS | P1 | середня | queueEnd |
| T360 | Одна пісня → меню | UI/PhoneTasteHome.swift:328 · PhoneTasteHome.singleMix | три крапки | iOS | P11 | середня | SongMenu |
| T361 | Збій → додаткові варіанти | UI/PlaybackIssueCard.swift:71 · PlaybackIssueCard.moreMenu | тап | iOS | P11 | середня | меню з відео |
