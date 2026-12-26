import SwiftUI

/// The mix in the player's «•••»: the switch, what comes next, and the way to everything else.
struct PhoneMixRows: View {
    @EnvironmentObject private var player: PlayerController
    @AppStorage(MixSettings.onKey) private var on = false
    var palette = PhonePalette()
    let open: () -> Void
    @State private var editing: MixSummary?

    var body: some View {
        Toggle(isOn: $on) { PhoneActionRow(title: T("Мікс переходів"), symbol: "waveform.path") }
            .tint(palette.tint)
            .padding(.trailing, 10)
            .onChange(of: on) { _, _ in player.mixChanged() }
        if on, let next = player.mixNext {
            Button { editing = next } label: {
                HStack {
                    PhoneActionRow(title: T("Наступний перехід"), symbol: "waveform")
                    Text(next.line).font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing).padding(.trailing, 10)
                }
            }
        } else if on, player.mixPending {
            HStack {
                PhoneActionRow(title: T("Аналізую…"), symbol: "waveform")
                ProgressView().padding(.trailing, 10)
            }
        }
        Button(action: open) { PhoneActionRow(title: T("Налаштувати мікс"), symbol: "slider.horizontal.3") }
            .fullScreenCover(item: $editing) { MixEditor(summary: $0, leaving: player.current) }
            .onAppear { player.mixWatched(true) }
            .onDisappear { player.mixWatched(false) }
    }
}

struct MixSheet: View {
    @EnvironmentObject private var player: PlayerController
    @Environment(\.dismiss) private var dismiss
    @AppStorage(MixSettings.onKey) private var on = false
    @AppStorage(MixSettings.styleKey) private var style = "auto"
    @AppStorage("phone.gapless") private var gapless = true
    @AppStorage(MixSettings.onlineKey) private var online = "next"
    @State private var editing: MixSummary?
    var palette = PhonePalette()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if on, let next = player.mixNext { card(next) }
                    else if on, player.mixPending {
                        PhoneCard(title: T("Наступний перехід")) {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text(T("Аналізую…")).font(.subheadline)
                                Spacer()
                            }
                            .padding(16)
                        }
                    }
                    PhoneCard {
                        PhoneToggleRow(title: T("Мікс"), isOn: $on)
                        if on {
                            PhoneDivider()
                            PhoneChoiceLine(title: T("Стиль переходів"), selection: $style,
                                            options: [PhoneOption("auto", T("Як діджей")),
                                                      PhoneOption("soft", T("Лише плавне перетікання"))])
                            PhoneDivider()
                            PhoneChoiceLine(title: T("Онлайн-пісні для міксу"), selection: $online,
                                            options: [PhoneOption("next", T("Наступну — і мобільним")),
                                                      PhoneOption("wifi", T("Лише через Wi‑Fi")),
                                                      PhoneOption("always", T("І мобільним інтернетом"))])
                        }
                        PhoneDivider()
                        PhoneToggleRow(title: T("Без пауз в альбомах"), isOn: $gapless)
                    }
                    Text(T("Пісні зводяться, як у діджея: у ритмі, на межі фрази, з обміном басів. Усе рахується на телефоні."))
                        .font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                }
                .padding(.horizontal, PD.margin).padding(.vertical, 12)
            }
            .phoneSurface()
            .navigationTitle(T("Мікс переходів"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel(T("Закрити"))
                }
            }
        }
        // The style row opens its menu in a host of its own: without one the sheet died on appearing.
        .phoneChoiceHost()
        // A sheet does not take the app's theme on its own: without these it came up plain white.
        .tint(palette.tint)
        .preferredColorScheme(palette.mode)
        .presentationDetents([.medium, .large])
        .onAppear { player.mixWatched(true) }
        .onDisappear { player.mixWatched(false) }
        .fullScreenCover(item: $editing) { MixEditor(summary: $0, leaving: player.current) }
        .onChange(of: on) { _, _ in player.mixChanged() }
        .onChange(of: style) { _, _ in player.mixChanged() }
        .onChange(of: online) { _, _ in player.mixChanged() }
    }

    private func card(_ next: MixSummary) -> some View {
        PhoneCard(title: T("Наступний перехід")) {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(player.current?.title ?? "") → \(next.next.title)").font(.headline).lineLimit(2)
                Text(next.line).font(.subheadline)
                if next.from > 0, next.to > 0 {
                    let tempo = T("{0} → {1} BPM", Int(next.from.rounded()), Int(next.to.rounded()))
                    Text(next.plan.bassSwapAt == nil ? tempo : "\(tempo) · \(T("баси міняються"))")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .accessibilityElement(children: .combine)
            PhoneDivider()
            Button { editing = next } label: { PhoneRow(T("Редагувати"), chevron: true) }
                .buttonStyle(PhoneRowStyle())
        }
    }
}
