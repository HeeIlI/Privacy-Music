import SwiftUI

/// «Мікс переходів»: the switch, the coming pair and whether its mix will be heard, and the three settings.
/// A sheet as tall as what it holds, or (`page`) a screen of Settings.
struct MixSheet: View {
    var page = false
    @EnvironmentObject private var player: PlayerController
    @AppStorage(MixSettings.onKey) private var on = false
    @AppStorage(MixSettings.styleKey) private var style = "auto"
    @AppStorage(MixSettings.preferredKey) private var preferred = ""
    @AppStorage("phone.gapless") private var gapless = true
    @AppStorage(MixSettings.onlineKey) private var online = "next"
    @State private var editing: MixSummary?
    @State private var autoplay = false
    @State private var contentHeight: CGFloat = 0
    /// What a tap on the chip answers with while there is no plan to open.
    @State private var coming = false
    @State private var highlighted = false
    @Environment(\.dynamicTypeSize) private var type
    /// Large text, still without scrolling: the sheet's air gives way, so that its last row stays on the screen.
    private var dense: Bool { !page && type >= .xLarge }
    private var inset: CGFloat { dense ? 11 : 16 }
    private var spacing: CGFloat { dense ? 10 : 16 }
    @ScaledMetric(relativeTo: .subheadline) private var lineHeight: CGFloat = 20
    var palette = PhonePalette()

    var body: some View {
        Group {
            if page {
                PhonePage(title: T("Мікс переходів")) { content }
            } else {
                sheet
            }
        }
        // A sheet does not take the app's theme on its own: without these it came up plain white.
        .tint(palette.tint)
        .preferredColorScheme(palette.mode)
        .onAppear { player.mixWatched(true) }
        .onDisappear { player.mixWatched(false) }
        .fullScreenCover(item: $editing) { MixEditor(summary: $0, leaving: player.current, autoplay: autoplay) }
        .onChange(of: on) { _, _ in apply() }
        .onChange(of: style) { _, _ in applyAfterSlide() }
        .onChange(of: online) { _, _ in applyAfterSlide() }
        .onChange(of: gapless) { _, _ in apply() }
        // Not `apply()`: a transition being heard is not cut short for it.
        .onChange(of: preferred) { _, _ in
            player.mixPreferenceChanged()
            player.objectWillChange.send()
        }
    }

    private var sheet: some View {
        ScrollView {
            content
                .padding(.horizontal, PD.margin)
                .padding(.top, 22).padding(.bottom, 4) // optical: clear of the drag indicator
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        // The system adds about 45 pt under the height asked for (the home indicator's strip and a little more),
        // so a little less than the content is asked for: more was an empty band.
        .presentationDetents(contentHeight > 0
            ? [.height(min(contentHeight - 11, UIScreen.main.bounds.height * 0.92))]
            : [.medium])
        .presentationDragIndicator(.visible)
        .phoneChoiceHost()
    }

    /// Planning anew is main-thread work: in the frame the glass starts to slide it was seen as a jump.
    private func applyAfterSlide() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { apply() }
    }

    private func apply() {
        player.mixChanged()
        // The queue and the player's pill read the settings, which nothing observes.
        player.objectWillChange.send()
    }

    private var content: some View {
        VStack(spacing: spacing) {
            if page {
                PhoneCard { PhoneToggleRow(title: T("Мікс переходів"), isOn: $on) }
            } else {
                header
            }
            if on {
                if let current = player.current, player.queue.indices.contains(player.index + 1) {
                    pair(current, player.queue[player.index + 1])
                }
                settings
            } else {
                offCard
                PhoneCard { gaplessRow }
            }
            Color.clear.frame(height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("mix.bottom")
                .padding(.top, -spacing)
        }
    }

    private var header: some View {
        HStack(spacing: PD.gap) {
            PhoneGlyphTile(glyph: .mix, fixed: 40)
            Text(T("Мікс переходів")).font(PT.page).accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: PD.tight)
            Toggle(T("Мікс переходів"), isOn: $on).labelsHidden().tint(palette.switchTint)
                .accessibilityIdentifier("mix.switch")
        }
    }

    private var offCard: some View {
        PhoneCard {
            VStack(spacing: PD.gap) {
                Text(T("Зараз пісні просто плавно накладаються. З міксом телефон зводить їх, як діджей."))
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button { on = true } label: { Text(T("Увімкнути мікс")).frame(maxWidth: .infinity) }
                    .buttonStyle(.pmPrimary)
            }
            .padding(16)
        }
    }

    private func pair(_ current: Track, _ next: Track) -> some View {
        let status = player.mixStatus
        return PhoneCard(title: T("Наступний перехід")) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    song(current)
                    MixNextChip(opens: player.mixNext != nil) { tapChip(status) }
                    if coming, player.mixNext == nil {
                        Text(T("План з'явиться за кілька секунд")).font(.footnote).foregroundStyle(.secondary)
                            .accessibilityIdentifier("mix.coming")
                    }
                    song(next)
                }
                .padding(.horizontal, 16).padding(.vertical, inset)
                PhoneDivider()
                VStack(alignment: .leading, spacing: PD.gap) {
                    statusLine(status)
                    actions(status)
                }
                .padding(.horizontal, 16).padding(.vertical, inset)
            }
        }
    }

    /// The chip always answers: the editor, or the plan asked for, or the reason shown up.
    private func tapChip(_ status: MixStatus) {
        if let next = player.mixNext {
            autoplay = false
            editing = next
            return
        }
        player.planNow()
        if player.mixStatus == .pending {
            coming = true
        } else {
            // It stays: a mark gone after a second was missed, on a slow phone before it was even drawn.
            withAnimation(PM.quick) { highlighted = true }
        }
    }

    private func song(_ track: Track) -> some View {
        HStack(spacing: 12) {
            CoverView(track: track, size: PD.rowArt, corner: PD.rowArtRadius)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.displayTitle).font(PT.card).lineLimit(2)
                Text(track.displayArtist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func statusLine(_ status: MixStatus) -> some View {
        if let line = status.line {
            HStack(alignment: .top, spacing: PD.tight) {
                // As tall as the first line, so that the mark stands level with it: a spinner has no baseline.
                statusMark(status)
                    .frame(width: 22, height: lineHeight)
                    .accessibilityIdentifier("mix.status.icon")
                VStack(alignment: .leading, spacing: 2) {
                    Text(line).font(.subheadline.weight(.semibold)).accessibilityIdentifier("mix.status.text")
                    if let detail = status.detail {
                        Text(detail).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // The plate keeps to the card's own margins, under the covers; what it holds steps in from its edge.
            .padding(.horizontal, highlighted && player.mixNext == nil ? 10 : 0)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(palette.tint.opacity(highlighted && player.mixNext == nil ? 0.22 : 0)).padding(.vertical, -6))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(highlighted && player.mixNext == nil ? "mix.status.highlighted" : "mix.status")
        }
    }

    @ViewBuilder private func statusMark(_ status: MixStatus) -> some View {
        switch status {
        case .ready: Image(systemName: "checkmark.circle.fill").foregroundStyle(palette.tint)
        case .blocked: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .pending: ProgressView().controlSize(.small)
        case .later: Image(systemName: "clock")
        case .album: Image(systemName: "link")
        case .plain: Image(systemName: "waveform")
        case .off: EmptyView()
        }
    }

    /// One button that fixes what stops the mix, or else the way to the planned one.
    @ViewBuilder private func actions(_ status: MixStatus) -> some View {
        switch status {
        case .blocked(.noWifi):
            fix(T("Дозволити наступну мобільним")) { online = "next" }
        case .blocked(.repeatOne):
            fix(T("Вимкнути повтор")) { player.repeatOff() }
        default:
            if let next = player.mixNext {
                HStack(spacing: PD.tight) {
                    // The preview is the editor's own: both open it, the first one playing.
                    Button {
                        autoplay = true
                        editing = next
                    } label: { Text(T("Прослухати")).frame(maxWidth: .infinity) }
                    Button {
                        autoplay = false
                        editing = next
                    } label: { Text(T("Редагувати")).frame(maxWidth: .infinity) }
                }
                .buttonStyle(.pmSecondary)
            }
        }
    }

    private func fix(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).frame(maxWidth: .infinity) }.buttonStyle(.pmPrimary)
    }

    private var settings: some View {
        PhoneCard {
            VStack(alignment: .leading, spacing: PD.tight) {
                Text(T("Стиль")).font(.body)
                MixSegments(title: T("Стиль"), selection: $style, options: [("auto", T("Як діджей")), ("soft", T("Лише плавно"))])
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.vertical, inset)
            PhoneDivider()
            if style != "soft" {
                PhoneChoiceLine(title: T("Бажаний перехід"), selection: $preferred, options: preferredOptions)
                    .accessibilityIdentifier("mix.preferred")
                PhoneDivider()
            }
            VStack(alignment: .leading, spacing: PD.tight) {
                Text(T("Онлайн-пісні на мобільному")).font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                MixSegments(title: T("Онлайн-пісні на мобільному"), selection: $online,
                            options: [("wifi", T("Лише Wi‑Fi")), ("next", T("Наступну")), ("always", T("Завжди"))])
                Text(onlineNote).font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.vertical, inset)
            PhoneDivider()
            if MixModels.available && MixHealth.known != false && !MixHealth.gaveUp {
                prepareRow
                PhoneDivider()
            }
            gaplessRow
        }
    }

    /// The models' warm-up, by hand: no charger needed, but not beside music. Looked at once a second.
    private var prepareRow: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let state = MixPrepState.of(ready: MixModels.ready && MixHealth.known == true, warming: MixModels.warming,
                                        playing: player.isPlaying, thermal: ProcessInfo.processInfo.thermalState,
                                        lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
                                        progress: MixModels.progress())
            Button { MixModels.startNow() } label: {
                PhoneRow(T("Підготувати мікс"), value: state.text)
            }
            .buttonStyle(PhoneRowStyle())
            .disabled(state != .idle)
            .accessibilityIdentifier("mix.prepare")
        }
    }

    /// The editor's presets, in its order.
    private var preferredOptions: [PhoneOption<String>] {
        [PhoneOption("", T("Авто")), PhoneOption(MixStyle.soft.rawValue, MixStyle.soft.title),
         PhoneOption(MixStyle.rise.rawValue, MixStyle.rise.title), PhoneOption("voice.bOnA", T("Мешап")),
         PhoneOption("voice.aOnB", T("Голос на біті"))]
            + [MixStyle.beatMix, .echo, .filterDown, .cut].map { PhoneOption($0.rawValue, $0.title) }
    }

    private var onlineNote: String {
        switch online {
        case "wifi": return T("На мобільному мікс грає лише із завантаженими піснями.")
        case "always": return T("Пісні для міксу качаються будь-яким інтернетом.")
        default: return T("Наступна пісня качається мобільним інтернетом наприкінці поточної.")
        }
    }

    private var gaplessRow: some View {
        PhoneToggleRow(title: T("Без пауз в альбомах"), subtitle: T("Пісні одного альбому склеюються"), isOn: $gapless)
    }
}

/// The system's segments, as «Черга / Схожі» in the player: the glass slides to the choice, can be dragged, and
/// keeps still with «Зменшення руху». At the accessibility sizes the names do not fit side by side: a menu.
private struct MixSegments: View {
    let title: String
    @Binding var selection: String
    let options: [(value: String, title: String)]
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        if type >= .accessibility1 { picker.pickerStyle(.menu) } else { picker.pickerStyle(.segmented) }
    }

    private var picker: some View {
        Picker(title, selection: $selection) {
            ForEach(options, id: \.value) { Text($0.title).tag($0.value) }
        }
        .labelsHidden()
    }
}
