import AVFoundation
import SwiftUI

private enum Look {
    static func hex(_ value: Int, _ opacity: Double = 1) -> Color {
        Color(.sRGB, red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255,
              blue: Double(value & 255) / 255, opacity: opacity)
    }
    static let back = hex(0x1E1915)
    static let text = hex(0xF4ECE4)
    static let secondary = hex(0xF4ECE4, 0.55)
    static let sand = hex(0xE9D6BF)
    static let onSand = hex(0x2A1D14)
    static let light = hex(0xF4ECE4)
    static let playhead = hex(0xA9DE6E)
    static let voice = hex(0xF39BB0)
    static func curve(_ kind: MixOverride.Kind) -> Color {
        switch kind {
        case .volume: return hex(0x7CC6EA)
        case .bass: return hex(0xF5B82E)
        case .mid: return hex(0x8DE3C4)
        case .high: return hex(0xFF8E7A)
        case .effect: return hex(0xB7A6F5)
        }
    }
    static func width(_ kind: MixOverride.Kind) -> CGFloat { kind == .volume ? 1.5 : 2 }
}

private extension View {
    /// The glass of the rows that slide up over the lower song.
    @ViewBuilder func mixPanel() -> some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24, style: .continuous)
        let tint = LinearGradient(colors: [Look.hex(0x342A23, 0.86), Look.hex(0x241D18, 0.94)],
                                  startPoint: .top, endPoint: .bottom)
        if #available(iOS 26.0, *) {
            background(tint, in: shape).glassEffect(.regular, in: shape)
        } else {
            background(tint, in: shape).background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(.white.opacity(0.16), lineWidth: 0.5))
        }
    }
}

/// «Перехід»: both songs on one time line, their curves to drag, the styles and a preview (PLAN-ios-mix2 E).
struct MixEditor: View {
    let summary: MixSummary
    let leaving: Track?
    /// «Прослухати» in the panel: the preview starts as the editor opens.
    private let autoplay: Bool
    @State private var played = false
    @EnvironmentObject private var player: PlayerController
    @Environment(\.dismiss) private var dismiss
    @State private var change: MixOverride
    private let initial: MixOverride
    @State private var kind = MixOverride.Kind.volume
    /// The row whose points can be dragged; nil until one is tapped.
    @State private var picked: Row?
    /// The learned transition behind a chosen voice: the stage shows its window.
    @State private var voicePlan: MixPlan4?
    /// Why the voice cannot be had, or that it is being made ready.
    @State private var note: String?
    @State private var expanded = false
    /// The presets this pair cannot carry, and why.
    @State private var refused: [String: MixEdit.Refusal] = [:]
    @State private var hot = PhonePolicy.hot
    @State private var bandsA: MixBands?
    @State private var bandsB: MixBands?
    /// Only read when the bands could not be counted.
    @State private var outlineA: [Float] = []
    @State private var outlineB: [Float] = []
    /// Counted when the plan or the width changes, never while a frame is drawn.
    @State private var columnsA: [MixWave.Column] = []
    @State private var columnsB: [MixWave.Column] = []
    /// The view as it was when the finger went down, so that the waves do not rescale under it.
    @State private var frozen: Span?
    @State private var pinch: Int?
    @State private var drag: Drag?
    /// What is being dragged, for the small label beside the finger.
    @State private var reading: (at: CGPoint, text: String)?
    @State private var sound: AVAudioPlayer?
    @State private var soundFrom = 0.0
    @State private var preparing: Task<Void, Never>?
    @State private var resumeAfter = false

    private enum Row: String, CaseIterable { case volume, bass, mid, high, effect, voice }

    /// What of the leaving song's clock the stage shows, from its left edge to its right one.
    private struct Span: Equatable {
        var start: Double
        var window: Double
    }

    /// Room left and right of the frame, as in the mockup: 59 + 56 of 390.
    private static let leftInset: CGFloat = 59
    private static let rightInset: CGFloat = 56
    /// The stage is 330 high; the lanes are placed in it.
    private static let stageHeight: CGFloat = 330
    private static let laneTopA: CGFloat = 19
    private static let laneTopB: CGFloat = 174
    private static let laneHeight: CGFloat = 136

    private enum Drag {
        case point(MixOverride.Lane, Int)
        case frame(shift: Int)
        case left(shift: Int, bars: Int)
        case right(shift: Int, bars: Int)
        case nothing
    }

    init(summary: MixSummary, leaving: Track?, autoplay: Bool = false) {
        self.summary = summary
        self.leaving = leaving
        self.autoplay = autoplay
        // What will be heard: the pair's own choice, else the preferred transition.
        let saved = MixEdit.effective(saved: MixOverrides.shared[summary.pair, in: summary.playlist],
                                      preferred: MixSettings.preferred, a: summary.a, b: summary.b)
        initial = saved
        _change = State(initialValue: saved)
        _expanded = State(initialValue: Self.asked("-uiTestMixRows"))
    }

    /// Frames of states a UI test cannot reach without sound.
    private static func asked(_ argument: String) -> Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains(argument)
        #else
        return false
        #endif
    }

    private let posed = MixEditor.asked("-uiTestMixPlaying")

    private var plan: MixPlan2 {
        if change.voice != nil, let voicePlan { return drawn(voicePlan) }
        return MixEdit.apply(change, to: summary.automatic, a: summary.a, b: summary.b)
    }

    /// The learned window on the stage: both songs at their own speed, the coming one from where it is entered.
    private func drawn(_ learned: MixPlan4) -> MixPlan2 {
        var plan = summary.automatic
        plan.style = .beatMix
        plan.aStart = learned.aStart
        plan.aEnd = learned.aEnd
        plan.bStart = learned.aStart
        plan.bEntry = learned.bFrom
        plan.aRate = 1
        plan.bRate = 1
        plan.bassSwapAt = nil
        return plan
    }
    private var bar: Double {
        MixGrid.bar(summary.a) ?? (summary.a.bpm > 0 ? 240 / summary.a.bpm : MixEdit.span(summary.automatic) / 8)
    }
    private var overlapping: Bool { plan.style != .echo && plan.style != .cut }
    private var barCount: Int { max(1, Int((MixEdit.span(plan) / bar).rounded())) }

    /// The frame holds the transition; an echo or a cut is shorter than two bars and sits in its middle.
    private func shown(_ plan: MixPlan2, width: CGFloat) -> Span {
        if let frozen { return frozen }
        let inner = max(1, width - Self.leftInset - Self.rightInset)
        let length = max(MixEdit.span(plan), 2 * bar)
        let window = length * Double(width / inner)
        let start = plan.aStart - (length - MixEdit.span(plan)) / 2 - window * Double(Self.leftInset / max(1, width))
        return Span(start: start, window: window)
    }

    private func x(_ clock: Double, _ view: Span, _ width: CGFloat) -> CGFloat {
        CGFloat((clock - view.start) / view.window) * width
    }

    private func clock(_ x: CGFloat, _ view: Span, _ width: CGFloat) -> Double {
        view.start + Double(x / max(1, width)) * view.window
    }

    var body: some View {
        let plan = self.plan
        VStack(spacing: 0) {
            header
            gap(37)
            trackCard(leaving, summary.a)
            gap(35)
            stage(plan)
            gap(39)
            trackCard(summary.next, summary.b)
            gap(28)
            divider
            gap(14)
            presets
            Spacer(minLength: 0)
            // In the column itself, not over it: whatever the screen and the text size, it cannot cover the presets.
            folded.opacity(expanded ? 0 : 1).disabled(expanded).accessibilityHidden(expanded)
        }
        .padding(.top, 9)
        .foregroundStyle(Look.text)
        // The stack has to reach the safe edges, or the backdrop stops there and leaves black strips.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .bottom) {
            if expanded { panel(plan) }
        }
        .background(Look.back.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .onAppear { refused = refusals() }
        .task {
            // The plan is read afresh: a saved voice has been planned by now.
            if autoplay && !played {
                played = true
                preview(self.plan)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
            hot = PhonePolicy.hot
        }
        .task(id: hot) {
            if bandsA == nil && outlineA.isEmpty {
                let a = await MixBandsStore.bands(summary.aFile)
                guard !Task.isCancelled else { return }
                bandsA = a
                if a == nil && !hot {
                    let wave = await MixSound.outline(summary.aFile)
                    guard !Task.isCancelled else { return }
                    outlineA = wave
                }
            }
            guard !Task.isCancelled else { return }
            if bandsB == nil && outlineB.isEmpty {
                let b = await MixBandsStore.bands(summary.bFile)
                guard !Task.isCancelled else { return }
                bandsB = b
                if b == nil && !hot {
                    let wave = await MixSound.outline(summary.bFile)
                    guard !Task.isCancelled else { return }
                    outlineB = wave
                }
            }
        }
        .onDisappear { stop() }
        .onChange(of: change) { _, _ in stop() }
        .onChange(of: change.voice, initial: true) { _, voice in planVoice(voice) }
        .sensoryFeedback(.selection, trigger: "\(change.shift) \(change.bars ?? 0)")
    }

    private func gap(_ height: CGFloat) -> some View {
        Spacer(minLength: 6).frame(maxHeight: height)
    }

    private var header: some View {
        ZStack {
            VStack(spacing: 2) {
                Text(T("Перехід")).font(.headline.weight(.bold)).accessibilityAddTraits(.isHeader)
                Text(T("Бета")).font(.caption2.weight(.bold)).foregroundStyle(Look.onSand)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Look.sand, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            HStack {
                Button { dismiss() } label: { Text(T("Скасувати")).frame(minHeight: 44) }
                Spacer()
                Button { save() } label: {
                    Text(T("Зберегти")).foregroundStyle(Look.sand.opacity(change == initial ? 0.38 : 1))
                        .frame(minHeight: 44)
                }
                .disabled(change == initial)
                .accessibilityIdentifier("mix.editor.save")
            }
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
        }
        .padding(.horizontal, PD.margin)
        .buttonStyle(.plain)
    }

    private func trackCard(_ track: Track?, _ map: TrackMap) -> some View {
        HStack(spacing: 12) {
            CoverView(track: track, size: 47, corner: 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(track?.title ?? "").font(.subheadline.weight(.medium)).lineLimit(1)
                Text(track?.displayArtist ?? "").font(.footnote).foregroundStyle(Look.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                if map.bpm > 0 { Text(T("{0} BPM", Int(map.bpm.rounded()))).font(.subheadline) }
                HStack(spacing: 6) {
                    if let key = map.key {
                        Text("\(Camelot.number(key))\(key < 12 ? "B" : "A")").font(.caption.weight(.bold))
                            .foregroundStyle(Look.onSand).padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Look.sand, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    Text(time(map.duration)).font(.subheadline).foregroundStyle(Look.secondary) // length-ok: the analysed file
                }
            }
            .monospacedDigit().lineLimit(1)
        }
        .padding(.horizontal, PD.margin)
        .accessibilityElement(children: .combine)
    }

    private func time(_ seconds: Double) -> String {
        let whole = max(0, Int(seconds.rounded()))
        return "\(whole / 60):" + String(format: "%02d", whole % 60)
    }

    // MARK: - The two lanes

    private var waveNotice: String? {
        guard hot, (bandsA == nil && outlineA.isEmpty) || (bandsB == nil && outlineB.isEmpty) else { return nil }
        return T("Хвиля з'явиться, коли телефон охолоне")
    }

    private func stage(_ plan: MixPlan2) -> some View {
        GeometryReader { proxy in
            let width = proxy.size.width, scale = proxy.size.height / Self.stageHeight
            let view = shown(plan, width: width)
            let lane = Self.laneHeight * scale
            let inner = max(0, width - Self.leftInset - Self.rightInset)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Look.hex(0xFFF0E1, 0.065))
                    .frame(width: inner, height: proxy.size.height).offset(x: Self.leftInset)
                grid(plan, view: view)
                MixWave(columns: columnsA).frame(width: width, height: lane).offset(y: Self.laneTopA * scale)
                MixWave(columns: columnsB).frame(width: width, height: lane).offset(y: Self.laneTopB * scale)
                curves(plan, .a, view: view, size: CGSize(width: width, height: lane)).offset(y: Self.laneTopA * scale)
                curves(plan, .b, view: view, size: CGSize(width: width, height: lane)).offset(y: Self.laneTopB * scale)
                if change.voice != nil, voicePlan != nil { voiceLine(view: view, width: width, scale: scale) }
                if sound != nil { playhead(view: view, size: proxy.size) }
                if posed {
                    Rectangle().fill(Look.playhead).frame(width: 2, height: proxy.size.height)
                        .offset(x: Self.leftInset + inner * 0.4)
                        .allowsHitTesting(false)
                }
                if let note = note ?? waveNotice {
                    Text(note).font(.footnote.weight(.medium)).multilineTextAlignment(.center)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Look.hex(0x342C26), in: Capsule())
                        .accessibilityIdentifier("mix.editor.note")
                        .frame(width: width).offset(y: 2)
                        .allowsHitTesting(false)
                }
                if let reading {
                    Text(reading.text).font(.subheadline.weight(.medium)).monospacedDigit()
                        .padding(.horizontal, 12).frame(height: 34)
                        .background(Look.hex(0x342C26), in: Capsule()).fixedSize()
                        .position(x: min(max(reading.at.x + 80, 70), width - 70), y: max(17, reading.at.y))
                        .allowsHitTesting(false)
                }
            }
            .frame(width: width, height: proxy.size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(dragGesture(width: width, scale: scale))
            .simultaneousGesture(MagnifyGesture()
                .onChanged { value in
                    let from = pinch ?? barCount
                    pinch = from
                    if overlapping, change.voice == nil {
                        change.bars = nearestLength(Int((Double(from) / value.magnification).rounded()))
                    }
                }
                .onEnded { _ in pinch = nil })
            .overlay(alignment: .topLeading) {
                playButton(plan).position(x: Self.leftInset + inner / 2, y: 150 * scale)
            }
            .overlay(alignment: .topLeading) {
                if overlapping, change.voice == nil {
                    barsChip.position(x: Self.leftInset + inner / 2, y: proxy.size.height + 1)
                }
            }
            .onChange(of: columnKey(plan, width: width), initial: true) { _, _ in layoutColumns(plan, width: width) }
        }
        .frame(minHeight: 230, maxHeight: Self.stageHeight)
        .layoutPriority(1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(T("Перехід"))
        .accessibilityIdentifier("mix.editor.stage")
    }

    /// Whose voice is heard: a line along the top of that song.
    private func voiceLine(view: Span, width: CGFloat, scale: CGFloat) -> some View {
        let top = (change.voice == .bOnA ? Self.laneTopB : Self.laneTopA) * scale + 5
        let right = change.voice == .bOnA ? width : width - Self.rightInset
        return Path { path in
            path.move(to: CGPoint(x: Self.leftInset, y: top))
            path.addLine(to: CGPoint(x: right, y: top))
        }
        .stroke(Look.voice, style: StrokeStyle(lineWidth: 2, lineCap: .round))
        .allowsHitTesting(false)
    }

    /// The leaving song's own beats and bars inside the frame. Without a sure beat: one line at every bar, counted
    /// back from the frame's end.
    private func grid(_ plan: MixPlan2, view: Span) -> some View {
        Canvas { context, size in
            if let marks = MixGrid.marks(summary.a) {
                for (times, strength) in [(marks.beats, 0.035), (marks.bars, 0.12)] {
                    for time in times {
                        let moment = MixGrid.clock(time, plan)
                        guard moment > plan.aStart + 0.05, moment < plan.aEnd - 0.05 else { continue }
                        let line = CGRect(x: x(moment, view, size.width), y: 0, width: 1, height: size.height)
                        context.fill(Path(line), with: .color(Look.hex(0xFFF0E1, strength)))
                    }
                }
                return
            }
            var time = plan.aEnd - bar
            while time > plan.aStart + bar / 2 {
                context.fill(Path(CGRect(x: x(time, view, size.width), y: 0, width: 1, height: size.height)),
                             with: .color(Look.hex(0xFFF0E1, 0.07)))
                time -= bar
            }
        }
        .accessibilityHidden(true)
    }

    private func playButton(_ plan: MixPlan2) -> some View {
        Button { preview(plan) } label: {
            Group {
                if preparing != nil && change.voice != nil {
                    ProgressView().controlSize(.small).tint(Look.text)
                } else {
                    Image(systemName: sound == nil && !posed ? "play.fill" : "stop.fill").font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Look.text).opacity(preparing == nil ? 1 : 0.4)
                }
            }
                .frame(width: 48, height: 30)
                .background(Look.hex(0x3A322C), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .frame(height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(preparing != nil)
        .accessibilityLabel(sound == nil ? T("Прослухати") : T("Стоп"))
        .accessibilityIdentifier("mix.editor.play")
    }

    private var barsChip: some View {
        Menu {
            ForEach([2, 4, 8, 16], id: \.self) { value in
                Button(barsTitle(value)) { change.bars = value }
            }
        } label: {
            HStack(spacing: 4) {
                Text(barsTitle(barCount))
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .font(.footnote.weight(.medium)).foregroundStyle(Look.text)
            .padding(.horizontal, 12).frame(height: 30)
            .background(Look.hex(0x342C26), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .fixedSize()
        .accessibilityIdentifier("mix.editor.bars")
    }

    private func barsTitle(_ count: Int) -> String {
        count < 5 ? T("{0} такти", count) : T("{0} тактів", count)
    }

    private func columnKey(_ plan: MixPlan2, width: CGFloat) -> String {
        "\(plan.aStart) \(plan.aEnd) \(plan.bStart) \(plan.bEntry) \(plan.aRate) \(plan.bRate) \(Int(width)) "
            + "\(frozen == nil) \(bandsA?.count ?? -1) \(bandsB?.count ?? -1) \(outlineA.count) \(outlineB.count)"
    }

    private func layoutColumns(_ plan: MixPlan2, width: CGFloat) {
        columnsA = columns(plan, .a, width: width)
        columnsB = columns(plan, .b, width: width)
    }

    /// 0…1 of one curve at a moment of the leaving song's clock, inside the transition or beside it.
    private func value(_ plan: MixPlan2, _ lane: MixOverride.Lane, _ kind: MixOverride.Kind, at time: Double) -> Float {
        let span = MixEdit.span(plan)
        var position = (time - plan.aStart) / span
        if kind == .volume {
            if position < 0 { return lane == .a ? 1 : 0 }
            if position > 1 { return lane == .a ? 0 : 1 }
        } else if kind == .bass || kind == .mid || kind == .high {
            // A keeps what it ends with and B waits with what it starts with: the swap reads as one step.
            if (lane == .a && position < 0) || (lane == .b && position > 1) { return 1 }
            position = min(1, max(0, position))
        } else if position < 0 || position > 1 {
            return 0
        }
        if let points = change.curves[MixOverride.key(lane, kind)] { return MixOverride.value(points, at: position) }
        let automation = lane == .a ? plan.a : plan.b
        let inside = min(max(position, 0.001), 0.999)
        return MixEdit.shown(kind, automation.params(at: MixEdit.itemTime(plan, lane, x: inside)),
                             level: lane == .a ? 1 : MixEdit.level(plan))
    }

    private func columns(_ plan: MixPlan2, _ lane: MixOverride.Lane, width: CGFloat) -> [MixWave.Column] {
        let bands = lane == .a ? bandsA : bandsB
        let outline = lane == .a ? outlineA : outlineB
        let total = bands?.count ?? outline.count
        // For the eye only: each song is drawn against its own loudest moment, so a quiet one is not a flat line.
        let loudest = bands.map { Float(max($0.low.max() ?? 0, $0.mid.max() ?? 0, $0.high.max() ?? 0)) / 255 }
            ?? outline.max() ?? 0
        let gain: Float = loudest > 0.02 ? min(12, 0.95 / loudest) : 1
        let view = shown(plan, width: width)
        let step = view.window * Double(MixWave.pitch / max(1, width))
        return (0..<MixWave.count(width: width)).map { column -> MixWave.Column in
            let time = clock(CGFloat(column) * MixWave.pitch, view, width)
            let item: Double
            if lane == .a {
                item = time < plan.aStart ? time : plan.aStart + (time - plan.aStart) * plan.aRate
            } else {
                if time < plan.bStart { return MixWave.Column() }
                item = plan.bEntry + (time - plan.bStart) * plan.bRate / plan.aRate
            }
            let from = Int((item * 100).rounded(.down)), to = Int(((item + step) * 100).rounded(.down))
            guard from >= 0, from < total else { return MixWave.Column() }
            let range = from...min(total - 1, max(from, to))
            guard let bands else { return MixWave.Column(core: (outline[range].max() ?? 0) * gain * 0.85) }
            let low = Float(bands.low[range].max() ?? 0) / 255 * gain
            let mid = Float(bands.mid[range].max() ?? 0) / 255 * gain
            let high = Float(bands.high[range].max() ?? 0) / 255 * gain
            return .layered(low: low, mid: mid, high: high)
        }
    }

    private func y(_ value: Float, _ height: CGFloat) -> CGFloat { 5 + CGFloat(1 - value) * (height - 10) }

    /// Where an untouched band lies in its lane, so that the three lines and the volume are all seen; cut is the
    /// bottom for each. The heights are the approved mockup's.
    private static func rest(_ kind: MixOverride.Kind) -> Float {
        switch kind {
        case .high: return 0.8
        case .bass: return 0.5
        case .mid: return 0.3
        case .volume, .effect: return 1
        }
    }

    private func y(_ kind: MixOverride.Kind, _ value: Float, _ height: CGFloat) -> CGFloat {
        y(value * Self.rest(kind), height)
    }

    private func path(_ plan: MixPlan2, _ lane: MixOverride.Lane, _ kind: MixOverride.Kind, view: Span,
                      size: CGSize) -> Path {
        var path = Path()
        // The leaving song's lines end with the frame, the coming one's go on to the edge of the screen.
        let from = Self.leftInset
        let to = lane == .a ? size.width - Self.rightInset : size.width
        var at = from
        while true {
            let point = CGPoint(x: at, y: y(kind, value(plan, lane, kind, at: clock(at, view, size.width)), size.height))
            if at == from { path.move(to: point) } else { path.addLine(to: point) }
            if at >= to { break }
            at = min(to, at + 2)
        }
        return path
    }

    /// No points on an effect that is not there: dragging them would move a line and change no sound.
    private var dotted: Bool {
        picked != nil && picked != .voice && change.voice == nil && !(picked == .effect && change.effect == .none)
    }

    /// Under a chosen voice only its own line is drawn.
    private func visible(_ plan: MixPlan2) -> [MixOverride.Kind] {
        if change.voice != nil { return [] }
        // From the bottom up: volume and bass stay on top of the two newer lines.
        let always: [MixOverride.Kind] = [.high, .mid, .bass, .volume]
        return change.effect != .none || picked == .effect ? always + [.effect] : always
    }

    private func curves(_ plan: MixPlan2, _ lane: MixOverride.Lane, view: Span, size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(visible(plan), id: \.self) { kind in
                path(plan, lane, kind, view: view, size: size)
                    .stroke(Look.curve(kind), style: StrokeStyle(lineWidth: Look.width(kind), lineCap: .round,
                                                                 lineJoin: .round))
            }
            if dotted {
                ForEach(Array(points(plan, lane).enumerated()), id: \.offset) { _, point in
                    Circle().fill(Look.back).overlay(Circle().strokeBorder(Look.curve(kind), lineWidth: 1.5))
                        .frame(width: 9, height: 9)
                        .accessibilityElement()
                        .accessibilityIdentifier("mix.editor.dot.\(lane.rawValue)")
                        .position(dot(plan, point, view: view, size: size))
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }

    private func points(_ plan: MixPlan2, _ lane: MixOverride.Lane) -> [MixOverride.Point] {
        change.curves[MixOverride.key(lane, kind)] ?? MixEdit.points(plan, lane, kind)
    }

    private func dot(_ plan: MixPlan2, _ point: MixOverride.Point, view: Span, size: CGSize) -> CGPoint {
        CGPoint(x: x(plan.aStart + point.x * MixEdit.span(plan), view, size.width), y: y(kind, point.y, size.height))
    }

    private func playhead(view: Span, size: CGSize) -> some View {
        TimelineView(.animation) { _ in
            let time = soundFrom + (sound?.currentTime ?? 0)
            Rectangle().fill(Look.playhead).frame(width: 2, height: size.height)
                .offset(x: x(time, view, size.width))
        }
        .allowsHitTesting(false)
    }

    private func target(_ plan: MixPlan2, at start: CGPoint, width: CGFloat, scale: CGFloat) -> Drag {
        let view = shown(plan, width: width)
        let side: MixOverride.Lane = start.y < 164 * scale ? .a : .b
        let top = (side == .a ? Self.laneTopA : Self.laneTopB) * scale
        let local = CGPoint(x: start.x, y: start.y - top)
        if dotted {
            let size = CGSize(width: width, height: Self.laneHeight * scale)
            let distances = points(plan, side).enumerated().map { index, point -> (Int, CGFloat) in
                let at = dot(plan, point, view: view, size: size)
                return (index, hypot(at.x - local.x, at.y - local.y))
            }
            if let nearest = distances.min(by: { $0.1 < $1.1 }), nearest.1 < 22 { return .point(side, nearest.0) }
        }
        guard overlapping, change.voice == nil else { return .nothing }
        let left = x(plan.aStart, view, width), right = x(plan.aEnd, view, width)
        if abs(start.x - left) < 22 { return .left(shift: change.shift, bars: barCount) }
        if abs(start.x - right) < 22 { return .right(shift: change.shift, bars: barCount) }
        return start.x > left && start.x < right ? .frame(shift: change.shift) : .nothing
    }

    private func dragGesture(width: CGFloat, scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                let plan = self.plan
                if drag == nil {
                    drag = target(plan, at: value.startLocation, width: width, scale: scale)
                    frozen = shown(plan, width: width)
                }
                let view = shown(plan, width: width)
                let lane = Self.laneHeight * scale
                let moved = Int((Double(value.translation.width / max(1, width)) * view.window / bar).rounded())
                switch drag ?? .nothing {
                case .point(let side, let index):
                    var all = points(plan, side)
                    guard index < all.count else { return }
                    let top = (side == .a ? Self.laneTopA : Self.laneTopB) * scale
                    let height = Float(1 - (value.location.y - top - 5) / max(1, lane - 10))
                    all[index].y = max(0, min(1, height / Self.rest(kind)))
                    if index > 0 && index < all.count - 1 {
                        let beat = MixGrid.snapped(clock(value.location.x, view, width), a: summary.a, plan: plan)
                        let x = (beat - plan.aStart) / MixEdit.span(plan)
                        all[index].x = max(all[index - 1].x + 0.01, min(all[index + 1].x - 0.01, x))
                    }
                    change.curves[MixOverride.key(side, kind)] = all
                    let moment = plan.aStart + all[index].x * MixEdit.span(plan)
                    let number = max(1, Int(((moment - plan.aStart) / bar).rounded(.down)) + 1)
                    let spot = dot(plan, all[index], view: view, size: CGSize(width: width, height: lane))
                    reading = (CGPoint(x: spot.x, y: spot.y + top), label(all[index].y, bar: number))
                case .frame(let shift):
                    // A frame already at the song's end stays: it must not count moves that change nothing.
                    var trial = change
                    trial.shift = shift + moved
                    let there = MixEdit.apply(trial, to: summary.automatic, a: summary.a, b: summary.b)
                    if abs(there.aEnd - plan.aEnd) > 0.01 { change.shift = trial.shift }
                case .right(let shift, let length):
                    let new = nearestLength(length + moved)
                    change.bars = new
                    change.shift = shift + new - length
                case .left(let shift, let length):
                    change.bars = nearestLength(length - moved)
                    change.shift = shift
                case .nothing:
                    break
                }
            }
            .onEnded { _ in
                drag = nil
                reading = nil
                frozen = nil
            }
    }

    private func label(_ value: Float, bar number: Int) -> String {
        switch kind {
        case .volume:
            let level = value < 0.01 ? "−∞" : "\(Int((20 * log10(value)).rounded()))".replacingOccurrences(of: "-", with: "−")
            return T("{0} дБ · такт {1}", level, number)
        case .bass, .mid, .high:
            return T("{0} дБ · такт {1}", "\(Int((-24 * (1 - value)).rounded()))".replacingOccurrences(of: "-", with: "−"), number)
        case .effect:
            return T("{0} % · такт {1}", Int((value * 100).rounded()), number)
        }
    }

    private func nearestLength(_ value: Int) -> Int {
        [2, 4, 8, 16].min { abs($0 - value) < abs($1 - value) } ?? 8
    }

    // MARK: - Presets

    private var divider: some View {
        HStack(spacing: 12) {
            Rectangle().fill(Look.text.opacity(0.18)).frame(height: 0.5)
            Text(T("Пресети")).font(.subheadline).foregroundStyle(Look.secondary).fixedSize()
            Rectangle().fill(Look.text.opacity(0.18)).frame(height: 0.5)
        }
        .padding(.horizontal, PD.margin)
    }

    private var edited: Bool {
        change.bars != nil || change.shift != 0 || !change.curves.isEmpty || change.effect != .none
    }

    private var presets: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if edited { preset(T("Свій"), id: "own", selected: true) {} }
                preset(T("Авто"), id: "auto", icon: "sparkles", selected: !edited && change.voice == nil
                       && (change.style == nil || change.style == MixOverride.auto)) {
                    note = nil
                    change = MixOverride(style: MixSettings.preferred.isEmpty ? nil : MixOverride.auto)
                }
                ForEach([MixStyle.soft, .rise], id: \.self) { style in stylePreset(style) }
                preset(T("Мешап"), id: "bOnA", selected: change.voice == .bOnA, dimmed: refused["bOnA"] != nil) { setVoice(.bOnA) }
                preset(T("Голос на біті"), id: "aOnB", selected: change.voice == .aOnB, dimmed: refused["aOnB"] != nil) {
                    setVoice(.aOnB)
                }
                ForEach([MixStyle.beatMix, .echo, .filterDown, .cut], id: \.self) { style in stylePreset(style) }
            }
        }
        .contentMargins(.horizontal, PD.margin, for: .scrollContent)
        .frame(height: 46)
        .accessibilityIdentifier("mix.editor.presets")
    }

    private func stylePreset(_ style: MixStyle) -> some View {
        let why = refused[style.rawValue]
        return preset(style.title, id: style.rawValue, selected: !edited && change.voice == nil && change.style == style.rawValue,
                      dimmed: why != nil) {
            if let why {
                note = words(why)
            } else {
                note = nil
                change = MixOverride(style: style.rawValue)
            }
        }
    }

    private func refusals() -> [String: MixEdit.Refusal] {
        var result: [String: MixEdit.Refusal] = [:]
        for style in [MixStyle.rise, .beatMix, .echo, .filterDown, .cut] {
            result[style.rawValue] = MixEdit.refusal(style, a: summary.a, b: summary.b)
        }
        for voice in MixOverride.Voice.allCases {
            result[voice.rawValue] = MixEdit.refusal(voice, a: summary.a, b: summary.b)
        }
        return result
    }

    private func words(_ refusal: MixEdit.Refusal) -> String {
        refusal == .tempo ? T("Надто різний темп") : T("Ці пісні не підходять для цього")
    }

    private func preset(_ label: String, id: String, icon: String? = nil, selected: Bool, dimmed: Bool = false,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.caption.weight(.semibold)) }
                Text(label).font(.subheadline.weight(.semibold)).lineLimit(1)
            }
            .foregroundStyle(selected ? Look.back : Look.text)
            // One type size for all: a long name makes its button wider, and the row scrolls.
            .padding(.horizontal, 14).fixedSize(horizontal: true, vertical: false).frame(minWidth: 91).frame(height: 46)
            .background(selected ? Look.light : Look.hex(0xFFF0E1, 0.09),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        // Still a button: a touch says why it cannot be had.
        .opacity(dimmed ? 0.4 : 1)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("mix.editor.preset." + id)
    }

    // MARK: - The rows

    /// The rows are folded away: a touch on the arrow opens all of them.
    private var folded: some View {
        Button {
            withAnimation(PM.standard) { expanded = true }
        } label: {
            Image(systemName: "chevron.up").font(.body.weight(.semibold)).foregroundStyle(Look.secondary)
                .frame(maxWidth: .infinity, minHeight: PD.hit)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, PD.tight)
        .simultaneousGesture(swipe(opens: true))
        .accessibilityLabel(T("Показати"))
        .accessibilityIdentifier("mix.editor.rows")
    }

    private func panel(_ plan: MixPlan2) -> some View {
        VStack(spacing: 0) {
            // The chosen row stays chosen: its points are dragged on both songs once the rows are out of the way.
            Button {
                withAnimation(PM.standard) { expanded = false }
            } label: {
                Image(systemName: "chevron.down").font(.body.weight(.semibold)).foregroundStyle(Look.secondary)
                    .frame(maxWidth: .infinity, minHeight: 40).contentShape(Rectangle())
            }
            .simultaneousGesture(swipe(opens: false))
            .accessibilityLabel(T("Закрити"))
            .accessibilityIdentifier("mix.editor.fold")
            // As tall as the rows; large text on a small screen scrolls them.
            ViewThatFits(in: .vertical) {
                rowList(plan)
                ScrollView(.vertical, showsIndicators: false) { rowList(plan) }
            }
        }
        .padding(.horizontal, 18).padding(.bottom, 10)
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .background(Color.clear.mixPanel().ignoresSafeArea(edges: .bottom))
        .transition(.move(edge: .bottom))
    }

    private func swipe(opens: Bool) -> some Gesture {
        DragGesture(minimumDistance: 12).onEnded { value in
            if opens ? value.translation.height < -12 : value.translation.height > 12 {
                withAnimation(PM.standard) { expanded = opens }
            }
        }
    }

    private func rowList(_ plan: MixPlan2) -> some View {
        VStack(spacing: 0) {
            ForEach(Row.allCases, id: \.self) { row in
                rowView(row, plan)
                if row != Row.allCases.last { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5) }
            }
            HStack(spacing: 8) {
                Image(systemName: "text.alignleft").foregroundStyle(Look.sand).accessibilityHidden(true)
                Text(summary.playlist == nil ? T("Зберігається для цієї пари пісень")
                    : T("Зберігається в цьому плейлисті"))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("mix.editor.saved")
            }
            .font(.footnote)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 14)
        }
    }

    private func rowView(_ row: Row, _ plan: MixPlan2) -> some View {
        HStack(spacing: 12) {
            tick(color(row))
            Button { select(row) } label: {
                Text(title(row)).font(.callout.weight(picked == row ? .semibold : .regular))
                    .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading).contentShape(Rectangle())
            }
            .accessibilityAddTraits(picked == row ? .isSelected : [])
            .accessibilityIdentifier("mix.editor.row." + row.rawValue)
            if row == .effect {
                Menu {
                    ForEach(MixOverride.Effect.allCases, id: \.self) { effect in
                        Button(name(effect)) {
                            select(.effect)
                            choose(effect)
                        }
                    }
                } label: { rowValue(value(row, plan)) }
                .accessibilityIdentifier("mix.editor.value.effect")
            } else if row == .voice {
                Menu {
                    Button(T("Як є")) {
                        select(.voice)
                        setVoice(nil)
                    }
                    ForEach(MixOverride.Voice.allCases, id: \.self) { voice in
                        Button(name(voice)) {
                            select(.voice)
                            setVoice(voice)
                        }
                    }
                } label: { rowValue(value(row, plan)) }
                .accessibilityIdentifier("mix.editor.value.voice")
            } else {
                Menu {
                    switch row {
                    case .volume:
                        option(T("Накладання"), .overlap, row, plan)
                        option(T("Різко"), .hardCut, row, plan)
                    case .bass:
                        option(T("Обмін басів"), .bassSwap, row, plan)
                        option(T("Без обміну"), .bassKept, row, plan)
                    default:
                        option(T("Як є"), .asIs, row, plan)
                        option(T("Спад"), .dip, row, plan)
                    }
                } label: { rowValue(value(row, plan)) }
                .accessibilityIdentifier("mix.editor.value." + row.rawValue)
            }
        }
        .lineLimit(1)
    }

    private func option(_ title: String, _ choice: MixEdit.Choice, _ row: Row, _ plan: MixPlan2) -> some View {
        Button(title) {
            note = nil
            select(row)
            change = MixEdit.choosing(choice, curveKind(of: row), in: change, style: plan.style)
        }
    }

    private func curveKind(of row: Row) -> MixOverride.Kind {
        switch row {
        case .volume, .voice: return .volume
        case .bass: return .bass
        case .mid: return .mid
        case .high: return .high
        case .effect: return .effect
        }
    }

    private func rowValue(_ text: String) -> some View {
        HStack(spacing: 6) {
            Text(text).font(.subheadline).minimumScaleFactor(0.8)
            Image(systemName: "chevron.down").font(.caption.weight(.semibold))
        }
        .foregroundStyle(Look.secondary)
        .frame(minHeight: 50).contentShape(Rectangle())
    }

    private func tick(_ color: Color) -> some View {
        RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 3, height: 16)
    }

    private func select(_ row: Row) {
        picked = row
        switch row {
        case .volume: kind = .volume
        case .bass: kind = .bass
        case .mid: kind = .mid
        case .high: kind = .high
        case .effect: kind = .effect
        case .voice: break
        }
    }

    private func color(_ row: Row) -> Color {
        switch row {
        case .volume: return Look.curve(.volume)
        case .bass: return Look.curve(.bass)
        case .mid: return Look.curve(.mid)
        case .high: return Look.curve(.high)
        case .effect: return Look.curve(.effect)
        case .voice: return Look.voice
        }
    }

    private func title(_ row: Row) -> String {
        switch row {
        case .volume: return T("Гучність")
        case .bass: return T("Баси")
        case .mid: return T("Середина")
        case .high: return T("Верхи")
        case .effect: return T("Ефект")
        case .voice: return T("Голос")
        }
    }

    private func value(_ row: Row, _ plan: MixPlan2) -> String {
        // Under a split voice the rows below it say nothing of their own.
        if change.voice != nil && row != .voice && row != .effect { return "—" }
        switch row {
        case .volume:
            switch MixEdit.volume(change, style: plan.style) {
            case .overlap: return T("Накладання")
            case .hardCut: return T("Різко")
            case .custom: return T("Своя крива")
            }
        case .bass:
            switch MixEdit.bass(plan, change) {
            case .swap: return T("Обмін басів")
            case .comingWaits: return T("Нова без басу спершу")
            case .leavingCut: return T("Стара без басу в кінці")
            case .kept: return T("Без обміну")
            }
        case .mid: return words(.mid, plan)
        case .high: return words(.high, plan)
        case .effect: return name(MixEdit.effect(plan, change))
        case .voice: return change.voice.map { name($0) } ?? T("Як є")
        }
    }

    private func words(_ kind: MixOverride.Kind, _ plan: MixPlan2) -> String {
        switch MixEdit.band(change, kind, span: MixEdit.span(plan), bar: bar) {
        case .asIs: return T("Як є")
        case .dip(let number): return T("Спад на такті {0}", number)
        case .custom: return T("Своя крива")
        }
    }

    private func name(_ voice: MixOverride.Voice) -> String {
        switch voice {
        case .bOnA: return T("Голос B на біті A")
        case .aOnB: return T("Голос A на біті B")
        }
    }

    /// A voice is a transition of its own: it takes the place of everything changed by hand.
    private func setVoice(_ voice: MixOverride.Voice?) {
        guard change.voice != voice else { return }
        if let voice, let why = refused[voice.rawValue] {
            note = words(why)
            return
        }
        note = nil
        change = MixOverride(voice: voice)
    }

    /// Whether this pair can carry the chosen voice now; if not, the choice goes back and says why.
    private func planVoice(_ voice: MixOverride.Voice?) {
        voicePlan = nil
        guard let voice else { return }
        let found = MixPlanner4.plan(a: summary.a, b: summary.b, voice: voice)
        if let found, BridgeRenderer.maySplit(found, .now) {
            voicePlan = found
            return
        }
        note = found == nil ? T("Ці пісні не підходять для цього") : T("Телефон гарячий — спробуйте пізніше")
        change.voice = nil
    }

    private func name(_ effect: MixOverride.Effect) -> String {
        switch effect {
        case .none: return T("Немає")
        case .rise: return T("Наростання")
        case .fall: return T("Спад")
        case .echo: return T("Луна")
        }
    }

    private func choose(_ effect: MixOverride.Effect) {
        let off: [MixOverride.Point] = [.init(x: 0, y: 0), .init(x: 1, y: 0)]
        let up: [MixOverride.Point] = [.init(x: 0, y: 0), .init(x: 0.5, y: 0.35), .init(x: 1, y: 1)]
        let down: [MixOverride.Point] = [.init(x: 0, y: 1), .init(x: 0.5, y: 0.35), .init(x: 1, y: 0)]
        change.voice = nil
        change.effect = effect
        change.curves["a.effect"] = effect == .none ? off : up
        change.curves["b.effect"] = effect == .none || effect == .echo ? off : down
    }

    // MARK: - Preview and saving

    private func preview(_ plan: MixPlan2) {
        if sound != nil {
            stop()
            return
        }
        preparing = Task {
            let failed = T("Не вдалося прослухати")
            guard let ready = await rendered(plan), !Task.isCancelled else {
                if !Task.isCancelled {
                    preparing = nil
                    if note == nil { note = failed }
                }
                return
            }
            preparing = nil
            guard let audio = try? AVAudioPlayer(contentsOf: ready.file) else {
                note = failed
                return
            }
            if note == failed { note = nil }
            if player.isPlaying {
                resumeAfter = true
                player.pause()
            }
            soundFrom = ready.from
            sound = audio
            audio.play()
            try? await Task.sleep(nanoseconds: UInt64((audio.duration + 0.1) * 1e9)) // length-ok: the preview file
            if sound === audio { stop() }
        }
    }

    /// The transition as a file, and the leaving song's time it starts from. A voice is split only by the
    /// player's own renderer, with its heat limits.
    private func rendered(_ plan: MixPlan2) async -> (file: URL, from: Double)? {
        guard change.voice != nil, let learned = voicePlan else {
            return await MixMemory.track(.editor) {
                await MixSound.preview(plan: plan, a: summary.aFile, b: summary.bFile)
            }
        }
        note = T("Готую голос…")
        var bridge: Bridge?
        let healthy = await PlayerController.modelsHealthy()
        if healthy {
            bridge = await BridgeRenderer.render(plan: learned, a: summary.a, b: summary.b, aFile: summary.aFile,
                                                 bFile: summary.bFile)
        }
        guard !Task.isCancelled else { return nil }
        guard let bridge else {
            if !healthy {
                note = MixHealth.refusal == .modelsWaiting
                    ? T("Мікс підготується на зарядці, коли музика не грає")
                    : T("Моделі міксу не працюють на цьому iPhone")
                return nil
            }
            note = BridgeRenderer.maySplit(learned, .now) ? T("Ці пісні не підходять для цього")
                : T("Телефон гарячий — спробуйте пізніше")
            return nil
        }
        note = nil
        return (bridge.file, bridge.aFrom)
    }

    private func stop() {
        preparing?.cancel()
        preparing = nil
        if note == T("Готую голос…") { note = nil }
        sound?.stop()
        sound = nil
        if resumeAfter {
            resumeAfter = false
            player.resume()
        }
    }

    private func save() {
        stop()
        if change != initial {
            MixOverrides.shared[summary.pair, in: summary.playlist] = change
            player.mixChanged()
        }
        dismiss()
    }
}
