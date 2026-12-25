import AVFoundation
import SwiftUI

private enum Look {
    static func hex(_ value: Int, _ opacity: Double = 1) -> Color {
        Color(.sRGB, red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255,
              blue: Double(value & 255) / 255, opacity: opacity)
    }
    static let back = hex(0x17130F)
    static let text = hex(0xF3EBE1)
    static let secondary = hex(0xF3EBE1, 0.55)
    static let accent = hex(0xEADBC6)
    static let onAccent = hex(0x22180F)
    static let waveA = hex(0xE9D7BC, 0.9)
    static let waveB = hex(0xD3D9E6, 0.9)
    static func curve(_ kind: MixOverride.Kind) -> Color {
        switch kind {
        case .volume: return hex(0xF3E9DC)
        case .bass: return hex(0xD8A85E)
        case .effect: return hex(0xC48BB0)
        }
    }
}

private extension View {
    @ViewBuilder func mixGlass(_ radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(LinearGradient(colors: [Look.hex(0xFFF4E6, 0.13), Look.hex(0xFFF4E6, 0.06)],
                                      startPoint: .top, endPoint: .bottom), in: shape)
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(Look.hex(0xFFF4E6, 0.2), lineWidth: 0.5))
        }
    }
}

/// «Перехід»: both songs on one time line, their curves to drag, the styles and a preview (PLAN-ios-mix2 E).
struct MixEditor: View {
    let summary: MixSummary
    let leaving: Track?
    @EnvironmentObject private var player: PlayerController
    @Environment(\.dismiss) private var dismiss
    @State private var change: MixOverride
    private let initial: MixOverride
    @State private var kind = MixOverride.Kind.volume
    @State private var outlineA: [Float] = []
    @State private var outlineB: [Float] = []
    @State private var bars = 16.0
    @State private var pinch: Double?
    @State private var drag: Drag?
    /// What is being dragged, for the small label beside the finger.
    @State private var reading: (at: CGPoint, text: String)?
    @State private var colorA = Look.waveA
    @State private var colorB = Look.waveB
    @State private var choosingEffect = false
    @State private var sound: AVAudioPlayer?
    @State private var soundFrom = 0.0
    @State private var preparing: Task<Void, Never>?
    @State private var resumeAfter = false

    /// The strip under the lanes where the frame's handles sit.
    private static let handles: CGFloat = 22

    private enum Drag {
        case point(MixOverride.Lane, Int)
        case frame(shift: Int)
        case left(shift: Int, bars: Int)
        case right(shift: Int, bars: Int)
        case nothing
    }

    init(summary: MixSummary, leaving: Track?) {
        self.summary = summary
        self.leaving = leaving
        let saved = MixOverrides.shared[summary.pair]
        initial = saved
        _change = State(initialValue: saved)
    }

    private var plan: MixPlan2 { MixEdit.apply(change, to: summary.automatic, a: summary.a, b: summary.b) }
    private var bar: Double { summary.a.bpm > 0 ? 240 / summary.a.bpm : MixEdit.span(summary.automatic) / 8 }
    private var window: Double { bars * bar }
    /// The view stays put while the frame is dragged: it is centred on the automatic transition.
    private var viewStart: Double { (summary.automatic.aStart + summary.automatic.aEnd) / 2 - window / 2 }
    private var overlapping: Bool { plan.style != .echo && plan.style != .cut }

    var body: some View {
        let plan = self.plan
        VStack(spacing: 10) {
            header
            title(leaving, T("стихає"))
            timeline(plan)
            title(summary.next, T("вступає"))
            panel(plan)
        }
        .padding(.horizontal, PD.margin).padding(.top, 6).padding(.bottom, 4)
        .foregroundStyle(Look.text)
        // The stack has to reach the safe edges, or the backdrop stops there and leaves black strips.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(backdrop.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .task {
            if let color = await MixColor.wave(leaving) { colorA = color }
            if let color = await MixColor.wave(summary.next) { colorB = color }
        }
        .task {
            outlineA = await MixSound.outline(summary.aFile)
            outlineB = await MixSound.outline(summary.bFile)
        }
        .onDisappear { stop() }
        .onChange(of: change) { _, _ in stop() }
        .sensoryFeedback(.selection, trigger: "\(change.shift) \(change.bars ?? 0)")
        .confirmationDialog(T("Ефект"), isPresented: $choosingEffect, titleVisibility: .visible) {
            ForEach(MixOverride.Effect.allCases, id: \.self) { effect in
                Button(name(effect)) { choose(effect) }
            }
        }
    }

    private var backdrop: some View {
        ZStack {
            Look.back
            CoverView(track: leaving, size: 160).scaleEffect(2.6).blur(radius: 90).opacity(0.38).offset(x: -120, y: -260)
            CoverView(track: summary.next, size: 160).scaleEffect(2.7).blur(radius: 90).opacity(0.3).offset(x: 130, y: 260)
            LinearGradient(colors: [Look.back.opacity(0.35), Look.back.opacity(0.55), Look.back.opacity(0.9)],
                           startPoint: .top, endPoint: .bottom)
        }
        .accessibilityHidden(true)
    }

    private var header: some View {
        ZStack {
            Text(T("Перехід")).font(.body.weight(.semibold)).accessibilityAddTraits(.isHeader)
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).frame(width: 40, height: 40).mixGlass(20)
                }
                .accessibilityLabel(T("Закрити"))
                Spacer()
                Button { save() } label: {
                    Text(T("Готово")).font(.body.weight(.semibold)).padding(.horizontal, 16).frame(height: 40).mixGlass(20)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func title(_ track: Track?, _ role: String) -> some View {
        HStack(spacing: 12) {
            CoverView(track: track, size: 36, corner: 8)
            VStack(alignment: .leading, spacing: 0) {
                Text(track?.title ?? "").font(.body.weight(.semibold)).lineLimit(1)
                Text(track?.displayArtist ?? "").font(.subheadline).foregroundStyle(Look.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(role).font(.subheadline).foregroundStyle(Look.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - The two lanes

    private func timeline(_ plan: MixPlan2) -> some View {
        VStack(spacing: 4) {
            ZStack {
                barNumbers(plan)
                Text(T("Грають разом · {0} с", Int(((overlapping ? MixEdit.span(plan) : 0) / plan.aRate).rounded())))
                    .font(.footnote.weight(.medium)).opacity(overlapping ? 0.85 : 0).lineLimit(1)
            }
            .frame(height: 20)
            GeometryReader { proxy in
                let size = proxy.size
                let lane = (size.height - 16 - Self.handles) / 2
                ZStack(alignment: .topLeading) {
                    grid(plan, size: size)
                    laneView(plan, .a, size: CGSize(width: size.width, height: lane))
                    laneView(plan, .b, size: CGSize(width: size.width, height: lane)).offset(y: lane + 16)
                    if sound != nil { playhead(size: size) }
                    if let reading {
                        Text(reading.text).font(.subheadline.weight(.medium)).monospacedDigit()
                            .padding(.horizontal, 12).frame(height: 34).mixGlass(17).fixedSize()
                            .position(x: min(max(reading.at.x + 80, 70), size.width - 70), y: max(17, reading.at.y))
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(Rectangle())
                .gesture(dragGesture(size: size, lane: lane))
                .simultaneousGesture(MagnifyGesture()
                    .onChanged { value in
                        let from = pinch ?? bars
                        pinch = from
                        bars = max(8, min(32, from / value.magnification))
                    }
                    .onEnded { _ in pinch = nil })
            }
            .frame(minHeight: 240, maxHeight: 338)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(T("Перехід"))
    }

    /// 1, 5, 9… above the lanes, left out where the transition and its caption are.
    private func barNumbers(_ plan: MixPlan2) -> some View {
        GeometryReader { proxy in
            ForEach(Array(stride(from: 0, to: Int(bars), by: 4)), id: \.self) { index in
                let time = viewStart + Double(index) * bar
                if time < plan.aStart - 2.5 * bar || time > plan.aEnd + bar {
                    Text("\(index + 1)").font(.caption2).monospacedDigit().foregroundStyle(Look.hex(0xF3EBE1, 0.38))
                        .position(x: x(time, proxy.size.width) + 8, y: 12)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func x(_ clock: Double, _ width: CGFloat) -> CGFloat { CGFloat((clock - viewStart) / window) * width }
    private func clock(_ x: CGFloat, _ width: CGFloat) -> Double { viewStart + Double(x / max(1, width)) * window }

    private func grid(_ plan: MixPlan2, size: CGSize) -> some View {
        Canvas { context, size in
            let beat = bar / 4
            var time = plan.aEnd - (((plan.aEnd - viewStart) / beat).rounded(.down)) * beat
            var index = Int(((time - plan.aEnd) / beat).rounded())
            while time <= viewStart + window {
                let strong = ((index % 4) + 4) % 4 == 0
                let line = CGRect(x: x(time, size.width), y: 0, width: strong ? 0.6 : 0.5,
                                  height: size.height - Self.handles)
                context.fill(Path(line), with: .color(Look.text.opacity(strong ? 0.1 : 0.035)))
                time += beat
                index += 1
            }
            let left = x(plan.aStart, size.width), right = x(plan.aEnd, size.width)
            context.fill(Path(CGRect(x: left, y: 0, width: right - left, height: size.height - Self.handles)),
                         with: .color(Look.text.opacity(0.045)))
            let bottom = size.height - Self.handles
            for edge in [left, right] {
                context.fill(Path(CGRect(x: edge - 0.5, y: 0, width: 1, height: bottom)),
                             with: .color(Look.text.opacity(0.55)))
                // An echo or a cut has no length to pull at.
                if plan.style != .echo && plan.style != .cut {
                    context.fill(Path(roundedRect: CGRect(x: edge - 2, y: bottom + 4, width: 4, height: 18), cornerRadius: 2),
                                 with: .color(Look.text.opacity(0.75)))
                }
            }
        }
    }

    /// 0…1 of one curve at a moment of the leaving song's clock, inside the transition or beside it.
    private func value(_ plan: MixPlan2, _ lane: MixOverride.Lane, _ kind: MixOverride.Kind, at time: Double) -> Float {
        let span = MixEdit.span(plan)
        var position = (time - plan.aStart) / span
        if kind == .volume {
            if position < 0 { return lane == .a ? 1 : 0 }
            if position > 1 { return lane == .a ? 0 : 1 }
        } else if kind == .bass {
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

    private func heights(_ plan: MixPlan2, _ lane: MixOverride.Lane, width: CGFloat) -> [Float] {
        let outline = lane == .a ? outlineA : outlineB
        let count = MixWave.count(width: width)
        let step = window * Double(MixWave.pitch / max(1, width))
        return (0..<count).map { column -> Float in
            let time = clock(CGFloat(column) * MixWave.pitch, width)
            let item: Double
            if lane == .a {
                item = time < plan.aStart ? time : plan.aStart + (time - plan.aStart) * plan.aRate
            } else {
                if time < plan.bStart { return 0 }
                item = plan.bEntry + (time - plan.bStart) * plan.bRate / plan.aRate
            }
            let from = Int(item * 100), to = Int((item + step) * 100)
            guard from >= 0, from < outline.count else { return 0 }
            let loudest = outline[from...min(outline.count - 1, max(from, to))].max() ?? 0
            return loudest * value(plan, lane, .volume, at: time) * 0.85
        }
    }

    private func y(_ value: Float, _ height: CGFloat) -> CGFloat { 5 + CGFloat(1 - value) * (height - 10) }

    private func path(_ plan: MixPlan2, _ lane: MixOverride.Lane, _ kind: MixOverride.Kind, size: CGSize) -> Path {
        var path = Path()
        var at: CGFloat = 0
        while at <= size.width {
            let point = CGPoint(x: at, y: y(value(plan, lane, kind, at: clock(at, size.width)), size.height))
            if at == 0 { path.move(to: point) } else { path.addLine(to: point) }
            at += 2
        }
        return path
    }

    private func points(_ plan: MixPlan2, _ lane: MixOverride.Lane) -> [MixOverride.Point] {
        change.curves[MixOverride.key(lane, kind)] ?? MixEdit.points(plan, lane, kind)
    }

    private func dot(_ plan: MixPlan2, _ point: MixOverride.Point, size: CGSize) -> CGPoint {
        CGPoint(x: x(plan.aStart + point.x * MixEdit.span(plan), size.width), y: y(point.y, size.height))
    }

    private func laneView(_ plan: MixPlan2, _ lane: MixOverride.Lane, size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            MixWave(heights: heights(plan, lane, width: size.width), color: lane == .a ? colorA : colorB)
            ForEach(MixOverride.Kind.allCases.filter { $0 != kind }, id: \.self) { other in
                path(plan, lane, other, size: size).stroke(Look.curve(other).opacity(0.3), lineWidth: 1.1)
            }
            path(plan, lane, kind, size: size).stroke(Look.curve(kind).opacity(0.35), lineWidth: 5).blur(radius: 3.2)
            path(plan, lane, kind, size: size).stroke(Look.curve(kind), lineWidth: 1.75)
            ForEach(Array(points(plan, lane).enumerated()), id: \.offset) { _, point in
                Circle().fill(Look.back).overlay(Circle().strokeBorder(Look.curve(kind), lineWidth: 1.5))
                    .frame(width: 9, height: 9)
                    .position(dot(plan, point, size: size))
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private func playhead(size: CGSize) -> some View {
        TimelineView(.animation) { _ in
            let time = soundFrom + (sound?.currentTime ?? 0)
            Rectangle().fill(.white).frame(width: 1.5, height: size.height).offset(x: x(time, size.width))
        }
        .allowsHitTesting(false)
    }

    private func target(_ plan: MixPlan2, at start: CGPoint, size: CGSize, lane: CGFloat) -> Drag {
        let side: MixOverride.Lane = start.y < lane + 8 ? .a : .b
        let local = CGPoint(x: start.x, y: side == .a ? start.y : start.y - lane - 16)
        let distances = points(plan, side).enumerated().map { index, point -> (Int, CGFloat) in
            let at = dot(plan, point, size: CGSize(width: size.width, height: lane))
            return (index, hypot(at.x - local.x, at.y - local.y))
        }
        if let nearest = distances.min(by: { $0.1 < $1.1 }), nearest.1 < 22 { return .point(side, nearest.0) }
        guard overlapping else { return .nothing }
        let left = x(plan.aStart, size.width), right = x(plan.aEnd, size.width)
        let length = max(2, Int((MixEdit.span(plan) / bar).rounded()))
        if abs(start.x - left) < 22 { return .left(shift: change.shift, bars: length) }
        if abs(start.x - right) < 22 { return .right(shift: change.shift, bars: length) }
        return start.x > left && start.x < right ? .frame(shift: change.shift) : .nothing
    }

    private func dragGesture(size: CGSize, lane: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                let plan = self.plan
                if drag == nil { drag = target(plan, at: value.startLocation, size: size, lane: lane) }
                let moved = Int((Double(value.translation.width / max(1, size.width)) * window / bar).rounded())
                switch drag ?? .nothing {
                case .point(let side, let index):
                    var all = points(plan, side)
                    guard index < all.count else { return }
                    let local = side == .a ? value.location.y : value.location.y - lane - 16
                    all[index].y = Float(max(0, min(1, 1 - (local - 5) / max(1, lane - 10))))
                    if index > 0 && index < all.count - 1 {
                        let x = (clock(value.location.x, size.width) - plan.aStart) / MixEdit.span(plan)
                        all[index].x = max(all[index - 1].x + 0.01, min(all[index + 1].x - 0.01, x))
                    }
                    change.curves[MixOverride.key(side, kind)] = all
                    let moment = plan.aStart + all[index].x * MixEdit.span(plan)
                    let number = max(1, Int(((moment - viewStart) / bar).rounded(.down)) + 1)
                    let top = side == .a ? 0 : lane + 16
                    let spot = dot(plan, all[index], size: CGSize(width: size.width, height: lane))
                    reading = (CGPoint(x: spot.x, y: spot.y + top), label(all[index].y, bar: number))
                case .frame(let shift):
                    change.shift = shift + moved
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
            }
    }

    private func label(_ value: Float, bar number: Int) -> String {
        switch kind {
        case .volume:
            let level = value < 0.01 ? "−∞" : "\(Int((20 * log10(value)).rounded()))".replacingOccurrences(of: "-", with: "−")
            return T("{0} дБ · такт {1}", level, number)
        case .bass:
            return T("{0} дБ · такт {1}", "\(Int((-24 * (1 - value)).rounded()))".replacingOccurrences(of: "-", with: "−"), number)
        case .effect:
            return T("{0} % · такт {1}", Int((value * 100).rounded()), number)
        }
    }

    private func nearestLength(_ value: Int) -> Int {
        [2, 4, 8, 16].min { abs($0 - value) < abs($1 - value) } ?? 8
    }

    // MARK: - The panel

    private func panel(_ plan: MixPlan2) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 4) {
                segment(.volume, T("Гучність"))
                segment(.bass, T("Баси"))
                segment(.effect, T("Ефект"))
            }
            .padding(4).background(.black.opacity(0.18), in: Capsule())
            Text(hint).font(.subheadline).foregroundStyle(Look.secondary)
                .lineLimit(2).multilineTextAlignment(.center)
            ZStack {
                HStack {
                    Menu {
                        ForEach([2, 4, 8, 16], id: \.self) { value in
                            Button(T("Тактів: {0}", value)) { change.bars = value }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(T("Тактів: {0}", max(1, Int((MixEdit.span(plan) / bar).rounded()))))
                            Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                        }
                        .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                    }
                    .opacity(overlapping ? 1 : 0).disabled(!overlapping)
                    Spacer()
                    if !change.isEmpty {
                        Button(T("Скинути")) { change = MixOverride(style: change.style) }
                            .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                    }
                }
                Button { preview(plan) } label: {
                    Image(systemName: sound == nil ? "play.fill" : "stop.fill").font(.title3)
                        .foregroundStyle(Look.onAccent).frame(width: 56, height: 56).background(Look.accent, in: Circle())
                        .opacity(preparing == nil ? 1 : 0.5)
                }
                .disabled(preparing != nil)
                .accessibilityLabel(T("Прослухати"))
            }
            .padding(.horizontal, 8)
            styles
        }
        .padding(12)
        .mixGlass(32)
        .buttonStyle(.plain)
    }

    private var hint: String {
        if sound != nil { return T("Зараз звучать обидві") }
        switch kind {
        case .volume: return T("Тягніть точки або край рамки")
        case .bass: return T("Баси міняються на сильну долю")
        case .effect: return T("Торкніться ще раз, щоб вибрати ефект")
        }
    }

    private func segment(_ value: MixOverride.Kind, _ label: String) -> some View {
        Button {
            if kind == value && value == .effect { choosingEffect = true }
            kind = value
        } label: {
            HStack(spacing: 6) {
                Circle().fill(Look.curve(value)).frame(width: 6, height: 6)
                Text(label).font(.subheadline.weight(kind == value ? .semibold : .medium))
                    .foregroundStyle(kind == value ? Look.text : Look.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(Look.hex(0xFFF4E6, kind == value ? 0.16 : 0), in: Capsule())
        }
        .accessibilityAddTraits(kind == value ? .isSelected : [])
    }

    private var edited: Bool { change.bars != nil || change.shift != 0 || !change.curves.isEmpty }

    private var styles: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                if edited { chip(T("Свій"), selected: true) {} }
                chip(T("Авто"), selected: !edited && change.style == nil) { change = MixOverride() }
                ForEach([MixStyle.beatMix, .soft, .rise, .echo, .filterDown, .cut], id: \.self) { style in
                    chip(style.title, selected: !edited && change.style == style.rawValue) {
                        change = MixOverride(style: style.rawValue)
                    }
                }
            }
        }
        .mask(LinearGradient(stops: [.init(color: .black, location: 0.85), .init(color: .clear, location: 1)],
                             startPoint: .leading, endPoint: .trailing))
    }

    private func chip(_ label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.subheadline.weight(selected ? .semibold : .medium))
                .foregroundStyle(selected ? Look.text : Look.hex(0xF3EBE1, 0.6))
                .padding(.horizontal, 14).frame(minHeight: 40)
                .background(Look.hex(0xFFF4E6, selected ? 0.16 : 0), in: Capsule())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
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
            let ready = await MixSound.preview(plan: plan, a: summary.aFile, b: summary.bFile)
            guard !Task.isCancelled else { return }
            preparing = nil
            guard let ready, let audio = try? AVAudioPlayer(contentsOf: ready.file) else { return }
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

    private func stop() {
        preparing?.cancel()
        preparing = nil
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
            MixOverrides.shared[summary.pair] = change
            player.mixChanged()
        }
        dismiss()
    }
}
