import SwiftUI

/// Equalizer: for all songs or just this song, built-in presets and presets of one's own, ten bands.
struct EqualizerSheet: View {
    @EnvironmentObject private var player: PlayerController
    @ObservedObject private var eq = Equalizer.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var perSong = false
    @State private var naming = false
    @State private var fine = false
    var palette = PhonePalette()

    private var songID: String? { player.current.map { $0.videoId ?? $0.id } }
    private var hasOverride: Bool { songID.flatMap { eq.state.songs[$0] } != nil }
    private var songMode: Bool { perSong && songID != nil }
    private var gains: [Float] {
        let selected = songMode ? (songID.flatMap { eq.state.songs[$0] } ?? eq.generalGains) : eq.generalGains
        guard selected.count == Equalizer.freqs.count, selected.allSatisfy(\.isFinite) else { return Equalizer.flat }
        return selected.map { min(12, max(-12, $0)) }
    }
    private var on: Bool { songMode ? hasOverride : eq.generalOn }

    private func store(_ gains: [Float]) {
        if songMode, let id = songID {
            eq.setSong(id, gains)
        } else {
            eq.setGains(gains)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if UIDevice.current.userInterfaceIdiom == .phone {
                    phoneControls
                } else {
                    tabletControls
                }
            }
            .navigationTitle(T("Еквалайзер"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(T("Готово")) { dismiss() }
                }
            }
            .sheet(isPresented: $naming) {
                NameSheet(title: T("Назва пресета"), confirm: T("Зберегти"), limit: 30) { name, _ in eq.savePreset(name, gains) }.phoneSheet()
            }
            .onAppear { perSong = hasOverride }
        }
    }

    private var phoneControls: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PD.section) {
                VStack(alignment: .leading, spacing: PD.gap) {
                    HStack(spacing: PD.tight - 2) {
                        Image(systemName: outputIcon).foregroundStyle(palette.tint)
                        Text(verbatim: eq.route.name).lineLimit(1)
                    }
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, PD.gap).frame(minHeight: PD.chipHeight)
                    .phoneGlass(radius: PD.chipHeight / 2)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(T("Вихід: {0}", eq.route.name))
                    routePicker
                    if !songMode {
                        Toggle(eq.perRoute ? T("Увімкнено для {0}", eq.route.name) : T("Еквалайзер"),
                               isOn: Binding(get: { eq.generalOn }, set: { eq.setOn($0) }))
                            .tint(palette.switchTint)
                        if hasOverride { status(T("Для поточної пісні діє окреме налаштування."), icon: "music.note") }
                    }
                }
                .equalizerCard(palette)

                EqualizerGraph(gains: gains, tint: palette.tint, change: store)
                    .equalizerCard(palette)

                VStack(alignment: .leading, spacing: PD.tight) {
                    heading(T("Пресети"))
                    presetCards
                }

                VStack(alignment: .leading, spacing: PD.gap) {
                    DisclosureGroup(T("Точне налаштування"), isExpanded: $fine) {
                        VStack(spacing: PD.gap) {
                            ForEach(Equalizer.freqs.indices, id: \.self) { index in
                                VStack(spacing: 0) {
                                    HStack {
                                        frequency(index)
                                        Spacer()
                                        gainValue(index)
                                    }
                                    .accessibilityHidden(true)
                                    bandSlider(index).frame(minHeight: PD.hit)
                                }
                            }
                        }
                        .padding(.top, PD.gap)
                    }
                }
                .equalizerCard(palette)

                songRow

                HStack(spacing: PD.gap) { actions }
                    .buttonStyle(.pmSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(PD.margin)
        }
        .background { PhoneBackdrop() }
    }

    @ViewBuilder private var routePicker: some View {
        let picker = Picker(T("Вихід"), selection: Binding(get: { eq.perRoute }, set: { eq.setPerRoute($0) })) {
            Text(T("Один для всіх")).tag(false)
            Text(T("Для кожного виходу")).tag(true)
        }
        .accessibilityLabel(T("Окремо для кожного виходу"))
        if textSize.isAccessibilitySize { picker.pickerStyle(.menu) } else { picker.pickerStyle(.segmented) }
    }

    /// The setting of just this song, at the bottom instead of a main segment.
    @ViewBuilder private var songRow: some View {
        if let id = songID, let track = player.current {
            VStack(alignment: .leading, spacing: PD.tight) {
                Toggle(isOn: Binding(get: { perSong }, set: { on in
                    perSong = on
                    if on { if !hasOverride { eq.setSong(id, gains) } } else { eq.clearSong(id) }
                })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(T("Для цієї пісні"))
                        Text(track.displayTitle).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .tint(palette.switchTint)
            }
            .equalizerCard(palette)
        }
    }

    private var presetCards: some View {
        presetShelf
            // To the screen's edge, so no card is cut exactly at the page margin (F7.4).
            .contentMargins(.horizontal, PD.margin, for: .scrollContent)
            .padding(.horizontal, -PD.margin)
    }

    private var presetShelf: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: PD.gap) {
                ForEach(Equalizer.presets.indices, id: \.self) { index in
                    let preset = Equalizer.presets[index]
                    presetCard(T(preset.0), preset.1)
                }
                ForEach(eq.state.presets, id: \.self) { preset in
                    presetCard(preset.name, preset.gains)
                        .contextMenu {
                            Button(T("Видалити пресет"), role: .destructive) { eq.deletePreset(preset.name) }
                        }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func presetCard(_ name: String, _ values: [Float]) -> some View {
        let selected = on && gains == values
        return Button { store(values) } label: {
            VStack(spacing: PD.tight - 2) {
                EqualizerCurve(gains: values)
                    .stroke(selected ? palette.onTint : palette.tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .frame(width: 72, height: 30)
                Text(verbatim: name).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(selected ? palette.onTint : Color.primary)
            .frame(width: 96, height: 72)
            .background(selected ? palette.tint : palette.card,
                        in: RoundedRectangle(cornerRadius: PD.heroRadius, style: .continuous))
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var tabletControls: some View {
        Form {
            Section {
                outputControls
                scopePicker.pickerStyle(.segmented)
                if songMode {
                    Text(on ? T("Ця пісня звучить зі своїм налаштуванням.") : T("Змініть будь-яку смугу — і ця пісня завжди звучатиме саме так."))
                        .font(.footnote).foregroundStyle(.secondary).contentTransition(.opacity)
                        .animation(PM.quick, value: on)
                } else {
                    globalToggle
                }
            }.phoneRows()
            Section(T("Пресети")) {
                presets(minimumHeight: nil)
            }.phoneRows()
            Section {
                ForEach(Equalizer.freqs.indices, id: \.self) { index in
                    HStack {
                        frequency(index).frame(width: 34, alignment: .leading).accessibilityHidden(true)
                        bandSlider(index)
                        gainValue(index).frame(width: 30, alignment: .trailing).accessibilityHidden(true)
                    }
                }
            }.phoneRows()
            Section { actions }.phoneRows()
        }
    }

    @ViewBuilder private var outputControls: some View {
        Label(T("Вихід: {0}", eq.route.name), systemImage: outputIcon)
            .font(.subheadline)
        Toggle(T("Окремо для кожного виходу"), isOn: Binding(get: { eq.perRoute }, set: { eq.setPerRoute($0) }))
            .tint(palette.switchTint)
    }

    private var outputIcon: String {
        switch eq.route.key {
        case "speaker": return "speaker.wave.2"
        case "airplay": return "airplayaudio"
        case "car": return "car"
        default: return "headphones"
        }
    }

    private var scopePicker: some View {
        Picker(T("Еквалайзер"), selection: $perSong) {
            Text(T("Для всіх пісень")).tag(false)
            Text(T("Для цієї пісні")).tag(true)
        }
        .accessibilityLabel(T("Еквалайзер"))
        .disabled(songID == nil)
    }

    private var globalToggle: some View {
        Toggle(T("Еквалайзер"), isOn: Binding(get: { eq.generalOn }, set: { eq.setOn($0) }))
            .tint(palette.switchTint)
    }

    @ViewBuilder private var actions: some View {
        Button { naming = true } label: { actionLabel(T("Зберегти як пресет")) }
            .disabled(!gains.contains { abs($0) > 0.05 })
        if songMode && on, let id = songID {
            Button { eq.clearSong(id) } label: { actionLabel(T("Прибрати налаштування цієї пісні")) }
                .contentTransition(.opacity)
        } else {
            Button { store(Equalizer.flat) } label: { actionLabel(T("Скинути")) }.contentTransition(.opacity)
        }
    }

    private func actionLabel(_ text: String) -> some View {
        Text(text).font(.subheadline).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
    }

    private func status(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon).font(.footnote).foregroundStyle(.secondary)
    }

    private func presets(minimumHeight: CGFloat?) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: minimumHeight == nil ? 8 : 14) {
                ForEach(Equalizer.presets.indices, id: \.self) { index in
                    let preset = Equalizer.presets[index]
                    chip(T(preset.0), selected: on && gains == preset.1, minimumHeight: minimumHeight) {
                        store(preset.1)
                    }
                }
                ForEach(eq.state.presets, id: \.self) { preset in
                    chip(preset.name, selected: on && gains == preset.gains, minimumHeight: minimumHeight) {
                        store(preset.gains)
                    }
                    .contextMenu {
                        Button(T("Видалити пресет"), role: .destructive) { eq.deletePreset(preset.name) }
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func chip(_ title: String, selected: Bool, minimumHeight: CGFloat?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline).padding(.horizontal, 12).padding(.vertical, 7)
                .frame(minHeight: minimumHeight)
                .background(selected ? Color.accentColor : Color.secondary.opacity(0.15), in: Capsule())
                .foregroundStyle(selected ? palette.onTint : Color.primary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func frequency(_ index: Int) -> some View {
        let hz = Int(Equalizer.freqs[index])
        return Text(hz >= 1000 ? "\(hz / 1000)k" : "\(hz)")
            .font(.caption.monospacedDigit())
    }

    private func gainValue(_ index: Int) -> some View {
        Text(String(format: "%+.0f", gains[index]))
            .font(.caption.monospacedDigit())
            .foregroundStyle(abs(gains[index]) > 0.05 ? Color.accentColor : Color.secondary)
    }

    private func bandSlider(_ index: Int) -> some View {
        Slider(value: Binding(get: { Double(gains[index]) }, set: { value in
            var adjusted = gains
            adjusted[index] = Float(value.rounded())
            store(adjusted)
        }), in: -12...12, step: 1)
        .accessibilityLabel(T("Частота {0} Гц", Int(Equalizer.freqs[index])))
        .accessibilityValue(T("{0} децибелів", Int(gains[index].rounded())))
    }
}

private extension View {
    func equalizerCard(_ palette: PhonePalette) -> some View {
        padding(PD.margin - 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PhoneCardFill(palette: palette, radius: PD.panelRadius))
    }
}

/// A smooth line through the ten bands (Catmull-Rom), ±12 dB from bottom to top.
struct EqualizerCurve: Shape {
    var gains: [Float]

    func path(in rect: CGRect) -> Path {
        let points = EqualizerCurve.points(gains, in: rect)
        var path = Path()
        guard points.count > 1 else { return path }
        path.move(to: points[0])
        for i in 0..<(points.count - 1) {
            let p0 = points[max(0, i - 1)], p1 = points[i], p2 = points[i + 1], p3 = points[min(points.count - 1, i + 2)]
            path.addCurve(to: p2,
                          control1: CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6),
                          control2: CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6))
        }
        return path
    }

    nonisolated static func points(_ gains: [Float], in rect: CGRect) -> [CGPoint] {
        let step = rect.width / CGFloat(max(1, gains.count))
        return gains.enumerated().map { i, gain in
            CGPoint(x: rect.minX + step * (CGFloat(i) + 0.5),
                    y: rect.midY - CGFloat(min(12, max(-12, gain))) / 12 * rect.height / 2)
        }
    }

    /// The gain under a finger, in half-decibel steps.
    nonisolated static func gain(at y: CGFloat, height: CGFloat) -> Float {
        let value = Float((height / 2 - y) / max(1, height / 2)) * 12
        return min(12, max(-12, (value * 2).rounded() / 2))
    }
}

/// The curve with a point to drag on each band. The whole column of a band takes the finger.
private struct EqualizerGraph: View {
    let gains: [Float]
    let tint: Color
    let change: ([Float]) -> Void
    @State private var zeroed = 0

    var body: some View {
        VStack(spacing: PD.tight) {
            GeometryReader { geo in
                let size = geo.size
                let rect = CGRect(origin: .zero, size: size)
                let points = EqualizerCurve.points(gains, in: rect)
                ZStack(alignment: .topLeading) {
                    Path { p in p.move(to: CGPoint(x: 0, y: size.height / 2)); p.addLine(to: CGPoint(x: size.width, y: size.height / 2)) }
                        .stroke(Color.primary.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    EqualizerCurve(gains: gains)
                        .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    ForEach(points.indices, id: \.self) { i in
                        Circle().fill(tint).frame(width: 14, height: 14)
                            .position(points[i])
                    }
                }
                .contentShape(Rectangle())
                // A short hold first, so that a swipe over the graph still scrolls the page.
                .gesture(LongPressGesture(minimumDuration: 0.12).sequenced(before: DragGesture(minimumDistance: 0))
                    .onChanged { value in
                        guard case .second(true, let drag?) = value, gains.count > 0 else { return }
                        let i = min(gains.count - 1, max(0, Int(drag.startLocation.x / max(1, size.width / CGFloat(gains.count)))))
                        let gain = EqualizerCurve.gain(at: drag.location.y, height: size.height)
                        guard gain != gains[i] else { return }
                        var adjusted = gains
                        adjusted[i] = gain
                        if gain == 0 { zeroed += 1 }
                        change(adjusted)
                    })
            }
            .frame(height: 180)
            HStack(spacing: 0) {
                ForEach(Equalizer.freqs.indices, id: \.self) { i in
                    let hz = Int(Equalizer.freqs[i])
                    Text(verbatim: hz >= 1000 ? "\(hz / 1000)k" : "\(hz)")
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.large)
        }
        .sensoryFeedback(.selection, trigger: zeroed) { _, _ in Haptics.on }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(T("Смуги еквалайзера"))
    }
}
