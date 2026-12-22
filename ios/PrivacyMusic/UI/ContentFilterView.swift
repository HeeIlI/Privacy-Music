import SwiftUI

/// "Hide as Russian" or "Allow" in a long-press menu, only while the filter is on.
struct FilterMenuButton: View {
    let key: String
    let title: String
    let hidden: Bool

    var body: some View {
        if RussianFilter.shared.enabled {
            Button { RussianFilter.shared.setRule(key, title: title, hide: !hidden) } label: {
                Label(hidden ? T("Дозволити") : T("Приховати як російське"), systemImage: hidden ? "checkmark.circle" : "nosign")
            }
        }
    }
}

/// "Hidden: N" under a list, with a tap to look at what the filter took out.
struct FilteredFooter: View {
    let count: Int
    @Binding var shown: Bool
    var palette = PhonePalette()

    var body: some View {
        HStack(spacing: PD.gap) {
            Text(T("Приховано: {0}", count)).font(.footnote).foregroundStyle(.secondary)
            Button(shown ? T("Згорнути") : T("Показати")) { shown.toggle() }
                .font(.footnote.weight(.semibold)).foregroundStyle(palette.tint)
        }
        .frame(maxWidth: .infinity, minHeight: PD.hit)
    }
}

/// Settings → Content.
struct ContentFilterView: View {
    @ObservedObject private var filter = RussianFilter.shared
    var palette = PhonePalette()

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { filter.enabled }, set: { filter.enabled = $0 })) {
                    HStack(spacing: 0) {
                        Text(T("Без російської музики"))
                        InfoTip(title: T("Без російської музики"),
                                text: T("Мову визначає сам iPhone за назвою, альбомом і виконавцем. Помилки можливі: у меню пісні є «Дозволити» і «Приховати як російське»."),
                                privacy: T("Налаштування й винятки лишаються тільки на цьому iPhone."))
                    }
                }
                if filter.enabled {
                    Toggle(T("Пісні російською мовою"), isOn: Binding(get: { filter.languageOn }, set: { filter.languageOn = $0 }))
                    Toggle(T("Виконавці з Росії"), isOn: Binding(get: { filter.artistsOn }, set: { filter.artistsOn = $0 }))
                }
            }.phoneRows()
            if !filter.rules.isEmpty {
                Section(T("Винятки")) {
                    ForEach(filter.rules) { rule in
                        LabeledContent {
                            Text(rule.hide ? T("Приховано") : T("Дозволено")).foregroundStyle(.secondary)
                        } label: { Text(rule.title).lineLimit(2) }
                    }
                    .onDelete { offsets in
                        let rules = filter.rules
                        for i in offsets where rules.indices.contains(i) {
                            filter.setRule(rules[i].key, title: rules[i].title, hide: nil)
                        }
                    }
                }.phoneRows()
            }
        }
        .phoneSurface()
        .navigationTitle(T("Вміст")).phonePageTitle()
    }
}

/// The row in Settings that leads there.
struct ContentFilterRow: View {
    @ObservedObject private var filter = RussianFilter.shared

    var body: some View {
        NavigationLink { ContentFilterView().phoneBack() } label: {
            LabeledContent {
                Text(filter.enabled ? T("Увімкнено") : T("Вимкнено"))
            } label: { SettingsLabel(T("Без російської музики"), "nosign", .indigo) }
        }
    }
}
