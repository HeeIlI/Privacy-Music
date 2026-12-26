import SwiftUI

/// Settings → Appearance → Customization.
struct CustomizeView: View {
    @AppStorage("phone.classicTabs") private var classicTabs = false
    @AppStorage(Customize.startTabKey) private var startTab = "home"
    @AppStorage(Haptics.key) private var haptics = true
    @AppStorage(Customize.backgroundKey) private var background = "cover"
    @AppStorage(Customize.coverShapeKey) private var coverShape = "rounded"
    @AppStorage(Customize.lyricsSizeKey) private var lyricsSize = "m"
    @State private var icon: String?
    @State private var iconFailed = false
    @AppStorage(SnowSettings.enabledKey) private var snow = false
    @AppStorage(SnowSettings.levelKey) private var snowLevel = SnowLevel.few.rawValue
    @AppStorage(SnowSettings.placeKey) private var snowPlace = "all"
    @AppStorage(SnowSettings.touchedKey) private var snowTouched = false
    var palette = PhonePalette()

    private struct Icon: Identifiable {
        /// nil is the built-in icon.
        let name: String?
        let preview: String
        let title: String
        var id: String { preview }
    }

    private var icons: [Icon] {
        [Icon(name: nil, preview: "IconPreviewRed", title: T("Червона")),
         Icon(name: "AppIconGraphite", preview: "IconPreviewGraphite", title: T("Графітова")),
         Icon(name: "AppIconViolet", preview: "IconPreviewViolet", title: T("Фіолетова"))]
    }

    var body: some View {
        PhonePage(title: T("Оформлення")) {
            PhoneCard {
                PhoneLinkRow(title: T("Теми й кольори")) { PhoneSettings() }
            }
            PhoneCard(title: T("Плеєр")) {
                PhoneChoiceLine(title: T("Фон плеєра"), selection: $background,
                                options: [PhoneOption("cover", T("Обкладинка")), PhoneOption("gradient", T("Градієнт")),
                                          PhoneOption("color", T("Колір теми"))])
                PhoneDivider()
                PhoneChoiceLine(title: T("Форма обкладинки"), selection: $coverShape,
                                options: [PhoneOption("rounded", T("Заокруглена")), PhoneOption("square", T("Квадрат"))])
                PhoneDivider()
                PhoneChoiceLine(title: T("Розмір тексту пісні"), selection: $lyricsSize,
                                options: [PhoneOption("s", T("Малий")), PhoneOption("m", T("Середній")), PhoneOption("l", T("Великий"))])
            }
            PhoneCard {
                PhoneChoiceLine(title: T("Стартова вкладка"), selection: $startTab,
                                options: [PhoneOption("home", T("Головна")), PhoneOption("library", T("Медіатека")),
                                          PhoneOption("search", T("Пошук"))])
                if #available(iOS 18.0, *), UIDevice.current.userInterfaceIdiom == .phone {
                    PhoneDivider()
                    PhoneToggleRow(title: T("Класична навігація"), isOn: $classicTabs)
                }
            }
            PhoneCard {
                PhoneToggleRow(title: T("Тактильний відгук"), isOn: $haptics)
            }
            VStack(alignment: .leading, spacing: PD.tight) {
                Text(T("Іконки в налаштуваннях")).font(.footnote.weight(.semibold)).foregroundStyle(palette.secondaryText)
                    .padding(.horizontal, 16).accessibilityAddTraits(.isHeader)
                SettingsIconPicker()
            }
            if UIApplication.shared.supportsAlternateIcons {
                PhoneCard(title: T("Іконка застосунку")) {
                    HStack(spacing: PD.gap) {
                        ForEach(icons) { item in
                            Button { choose(item.name) } label: {
                                VStack(spacing: PD.tight) {
                                    Image(item.preview).resizable().scaledToFit().frame(width: 64, height: 64)
                                        .clipShape(RoundedRectangle(cornerRadius: PD.heroRadius, style: .continuous))
                                        .overlay {
                                            RoundedRectangle(cornerRadius: PD.heroRadius, style: .continuous)
                                                .strokeBorder(icon == item.name ? palette.tint : .clear, lineWidth: 3)
                                        }
                                    Text(item.title).font(.footnote).lineLimit(1).minimumScaleFactor(0.8)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(item.title)
                            .accessibilityAddTraits(icon == item.name ? .isSelected : [])
                        }
                    }
                    .padding(PD.gap)
                }
            }
            snowCard
        }
        .onAppear { icon = UIApplication.shared.alternateIconName }
        .alert(T("Не вдалося змінити іконку"), isPresented: $iconFailed) { Button(T("Готово")) {} }
    }

    private var snowCard: some View {
        PhoneCard(title: T("Сніг")) {
            PhoneRow(T("Сніг")) {
                InfoTip(title: T("Сніг"),
                        text: T("Сніг малює система, він майже не витрачає батарею і сам зупиняється в режимі енергозбереження"))
                // A choice made by hand is kept: the season no longer switches it.
                Toggle(T("Сніг"), isOn: Binding(get: { snow }, set: { snowTouched = true; snow = $0 }))
                    .labelsHidden().tint(palette.switchTint)
            }
            if snow {
                PhoneDivider()
                PhoneChoiceLine(title: T("Інтенсивність"), selection: $snowLevel,
                                options: [PhoneOption(SnowLevel.few.rawValue, T("Мало")),
                                          PhoneOption(SnowLevel.medium.rawValue, T("Середньо")),
                                          PhoneOption(SnowLevel.more.rawValue, T("Більше"))])
                PhoneDivider()
                PhoneChoiceLine(title: T("Де"), selection: $snowPlace,
                                options: [PhoneOption("all", T("Усюди")), PhoneOption("player", T("Лише плеєр"))])
            }
        }
    }

    private func choose(_ name: String?) {
        guard name != icon else { return }
        UIApplication.shared.setAlternateIconName(name) { error in
            Task { @MainActor in
                if error == nil { icon = name } else { iconFailed = true }
            }
        }
    }
}
