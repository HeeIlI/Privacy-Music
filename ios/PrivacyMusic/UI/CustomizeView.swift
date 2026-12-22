import SwiftUI

/// Settings → Appearance → Customization.
struct CustomizeView: View {
    @AppStorage(Customize.startTabKey) private var startTab = "home"
    @AppStorage(Customize.backgroundKey) private var background = "cover"
    @AppStorage(Customize.coverShapeKey) private var coverShape = "rounded"
    @AppStorage(Customize.lyricsSizeKey) private var lyricsSize = "m"
    @State private var icon: String?
    @State private var iconFailed = false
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
        Form {
            Section {
                NavigationLink { HomeSectionsView().phoneBack() } label: {
                    SettingsLabel(T("Секції головної"), "rectangle.grid.1x2.fill", .indigo)
                }
                PhoneChoiceRow(title: T("Стартова вкладка"), selection: $startTab,
                               options: [("home", T("Головна")), ("library", T("Медіатека")), ("search", T("Пошук"))])
            }.phoneRows()
            Section(T("Плеєр")) {
                PhoneChoiceRow(title: T("Фон плеєра"), selection: $background,
                               options: [("cover", T("Обкладинка")), ("gradient", T("Градієнт")), ("color", T("Колір теми"))])
                PhoneChoiceRow(title: T("Форма обкладинки"), selection: $coverShape,
                               options: [("rounded", T("Заокруглена")), ("square", T("Квадрат"))])
                PhoneChoiceRow(title: T("Розмір тексту пісні"), selection: $lyricsSize,
                               options: [("s", T("Малий")), ("m", T("Середній")), ("l", T("Великий"))])
            }.phoneRows()
            if UIApplication.shared.supportsAlternateIcons {
                Section(T("Іконка застосунку")) {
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
                    .padding(.vertical, PD.tight)
                }.phoneRows()
            }
        }
        .phoneSurface()
        .navigationTitle(T("Кастомізація")).phonePageTitle()
        .onAppear { icon = UIApplication.shared.alternateIconName }
        .alert(T("Не вдалося змінити іконку"), isPresented: $iconFailed) { Button(T("Готово")) {} }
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

/// Order and visibility of the blocks of Home.
struct HomeSectionsView: View {
    @AppStorage(Customize.sectionsKey) private var order = ""
    @AppStorage(Customize.hiddenKey) private var hidden = ""

    var body: some View {
        List {
            Section {
                ForEach(HomeSection.order(order), id: \.self) { section in
                    toggle(section.title, id: section.rawValue)
                }
                .onMove { from, to in
                    var sections = HomeSection.order(order)
                    sections.move(fromOffsets: from, toOffset: to)
                    order = sections.map(\.rawValue).joined(separator: ",")
                }
            }.phoneRows()
            Section {
                toggle(T("Добірки YouTube Music"), id: HomeSection.youtube)
            }.phoneRows()
            Section {
                Button(T("Повернути як було")) { order = ""; hidden = "" }
                    .disabled(order.isEmpty && hidden.isEmpty)
            }.phoneRows()
        }
        .environment(\.editMode, .constant(.active))
        .phoneSurface()
        .navigationTitle(T("Секції головної")).phonePageTitle()
    }

    private func toggle(_ title: String, id: String) -> some View {
        Toggle(title, isOn: Binding(get: { !HomeSection.hidden(hidden).contains(id) },
                                    set: { hidden = HomeSection.setting(id, shown: $0, in: hidden) }))
    }
}
