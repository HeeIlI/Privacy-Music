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
        PhonePage(title: T("Вміст")) {
            PhoneCard {
                PhoneRow(T("Без російської музики")) {
                    InfoTip(title: T("Без російської музики"),
                            text: T("Мову визначає сам iPhone за назвою, альбомом і виконавцем. Помилки можливі: у меню пісні є «Дозволити» і «Приховати як російське»."),
                            privacy: T("Налаштування й винятки лишаються тільки на цьому iPhone.")).inRow
                    Toggle(T("Без російської музики"), isOn: Binding(get: { filter.enabled }, set: { filter.enabled = $0 }))
                        .labelsHidden().tint(palette.switchTint)
                }
                if filter.enabled {
                    PhoneDivider()
                    PhoneToggleRow(title: T("Пісні російською мовою"),
                                   subtitle: T("Ховає пісні з російською назвою, хто б їх не співав"),
                                   isOn: Binding(get: { filter.languageOn }, set: { filter.languageOn = $0 }))
                    PhoneDivider()
                    PhoneToggleRow(title: T("Виконавці з Росії"),
                                   subtitle: T("Ховає російських виконавців, навіть з англійськими назвами"),
                                   isOn: Binding(get: { filter.artistsOn }, set: { filter.artistsOn = $0 }))
                }
            }
            if !filter.rules.isEmpty {
                PhoneCard(title: T("Винятки")) {
                    ForEach(filter.rules) { rule in
                        PhoneRow(rule.title, subtitle: rule.hide ? T("Приховано") : T("Дозволено")) {
                            Button(T("Повернути")) { filter.setRule(rule.key, title: rule.title, hide: nil) }
                                .font(.subheadline.weight(.semibold)).foregroundStyle(palette.tint)
                                .frame(minHeight: PD.hit)
                        }
                        PhoneDivider()
                    }
                }
            }
        }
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
