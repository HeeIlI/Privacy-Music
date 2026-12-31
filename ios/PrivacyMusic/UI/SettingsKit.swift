import SwiftUI

/// The building blocks of the phone's Settings (F16, F16-V): one icon set, one row, one card, one choice menu.
/// Change a look here and every screen follows.

/// The icons of Settings, drawn on a 24-pt grid with a 1.75 line and round ends.
enum PhoneGlyph: String, CaseIterable {
    case sound, play, lyrics, palette, home, globe, offline, spark, devices, shield, about, person, mix

    /// SVG path data of the approved mock-up.
    var data: String {
        switch self {
        case .sound: return "M4 10v4M8 7v10M12 4v16M16 8v8M20 11v2"
        case .play: return "M3 12a9 9 0 1 0 18 0a9 9 0 1 0 -18 0z M10.2 8.9v6.2c0 .5.5.8.9.5l4.6-3.1c.4-.2.4-.8 0-1l-4.6-3.1c-.4-.3-.9 0-.9.5z"
        case .lyrics: return "M5 4.5h14A2 2 0 0 1 21 6.5v8a2 2 0 0 1-2 2h-6l-4.2 3.2V16.5H5a2 2 0 0 1-2-2v-8a2 2 0 0 1 2-2z M7.5 9h9M7.5 12h5.5"
        case .palette: return "M12 3a9 9 0 0 0 0 18c1 0 1.6-.7 1.6-1.5 0-.4-.2-.8-.5-1.1-.3-.3-.5-.7-.5-1.1 0-.9.7-1.6 1.6-1.6h1.9a4.9 4.9 0 0 0 4.9-4.9C21 6.5 17 3 12 3z M6.5 11a1.1 1.1 0 1 0 2.2 0a1.1 1.1 0 1 0 -2.2 0z M9.3 7.3a1.1 1.1 0 1 0 2.2 0a1.1 1.1 0 1 0 -2.2 0z M13.9 7.6a1.1 1.1 0 1 0 2.2 0a1.1 1.1 0 1 0 -2.2 0z"
        case .home: return "M5.5 3.5h3.5a2 2 0 0 1 2 2v3.5a2 2 0 0 1-2 2h-3.5a2 2 0 0 1-2-2v-3.5a2 2 0 0 1 2-2z M14.6 3.5h4.3a1.6 1.6 0 0 1 1.6 1.6v1.3a1.6 1.6 0 0 1-1.6 1.6h-4.3a1.6 1.6 0 0 1-1.6-1.6v-1.3a1.6 1.6 0 0 1 1.6-1.6z M15 10h3.5a2 2 0 0 1 2 2v6.5a2 2 0 0 1-2 2h-3.5a2 2 0 0 1-2-2v-6.5a2 2 0 0 1 2-2z M5.5 13h3.5a2 2 0 0 1 2 2v3.5a2 2 0 0 1-2 2h-3.5a2 2 0 0 1-2-2v-3.5a2 2 0 0 1 2-2z"
        case .globe: return "M3 12a9 9 0 1 0 18 0a9 9 0 1 0 -18 0z M3 12h18M12 3c2.4 2.5 3.6 5.5 3.6 9s-1.2 6.5-3.6 9c-2.4-2.5-3.6-5.5-3.6-9S9.6 5.5 12 3z"
        case .offline: return "M12 3.5v11.5M7.5 10.5 12 15l4.5-4.5 M4.5 15.5v2a2 2 0 0 0 2 2h11a2 2 0 0 0 2-2v-2"
        case .spark: return "M11 3.5l1.7 4.6 4.6 1.7-4.6 1.7L11 16.1l-1.7-4.6-4.6-1.7 4.6-1.7z M18 14.5l.8 2 2 .8-2 .8-.8 2-.8-2-2-.8 2-.8z"
        case .devices: return "M4.1 5h10.8a1.6 1.6 0 0 1 1.6 1.6v6.8a1.6 1.6 0 0 1-1.6 1.6h-10.8a1.6 1.6 0 0 1-1.6-1.6v-6.8a1.6 1.6 0 0 1 1.6-1.6z M1.5 18.5h12 M18.7 8.5h2.1a1.2 1.2 0 0 1 1.2 1.2v7.6a1.2 1.2 0 0 1-1.2 1.2h-2.1a1.2 1.2 0 0 1-1.2-1.2v-7.6a1.2 1.2 0 0 1 1.2-1.2z"
        case .shield: return "M12 3l7 2.8v5.6c0 4.3-2.9 8.1-7 9.6-4.1-1.5-7-5.3-7-9.6V5.8z M9 12.2l2.1 2.1 4-4"
        case .about: return "M3 12a9 9 0 1 0 18 0a9 9 0 1 0 -18 0z M12 11v5.2M12 7.7v.1"
        case .person: return "M8.2 8.5a3.8 3.8 0 1 0 7.6 0a3.8 3.8 0 1 0 -7.6 0z M4.8 20c.9-3.6 3.8-5.6 7.2-5.6s6.3 2 7.2 5.6"
        case .mix: return "M2.5 12h3l2.2-5.5 3.3 11 3.2-13 3 10 1.8-2.5h2.5"
        }
    }
}

/// The three icon sets of Settings (IC). Stored on this phone only.
enum SettingsIconStyle: String, CaseIterable {
    /// The theme's one colour (the default).
    case theme
    /// Solid tiles, a colour per section.
    case vivid
    /// Tinted glass, a colour per section.
    case glass

    static let key = "phone.settingsIcons"

    var title: String {
        switch self {
        case .theme: return T("Тон теми")
        case .vivid: return T("Яскраві")
        case .glass: return T("Кольорове скло")
        }
    }
}

extension PhoneGlyph {
    /// The section's colour, top and bottom: one lightness for all, so no tile shouts.
    var hueRGB: (top: UInt32, bottom: UInt32) {
        switch self {
        case .sound: return (0xFF6A63, 0xE2334A)
        case .play: return (0xFFA24A, 0xF06A1C)
        case .lyrics: return (0xF7BE3A, 0xD98E12)
        case .palette: return (0xB98AFF, 0x8248F0)
        case .home: return (0x7B95FF, 0x4A5BF0)
        case .globe: return (0x42D3CB, 0x129C9C)
        case .offline: return (0x4CD685, 0x1E9E57)
        case .spark: return (0xFF77AE, 0xE23C88)
        case .devices: return (0x5BB8FF, 0x1E7EF0)
        case .shield: return (0x8F9AAE, 0x5A667C)
        case .about: return (0xA5ACB9, 0x6E7686)
        case .person: return (0xFF8A70, 0xE0533A)
        case .mix: return (0xFFB27A, 0xE5793D)
        }
    }

    var hue: (top: Color, bottom: Color) { (Color(rgb: hueRGB.top), Color(rgb: hueRGB.bottom)) }

    /// The glyph on coloured glass: the top colour 15 % lighter on dark themes, the bottom one 12 % darker on light.
    func glassGlyph(dark: Bool) -> UInt32 {
        let source = dark ? hueRGB.top : hueRGB.bottom
        let target = dark ? 255.0 : 0.0, share = dark ? 0.15 : 0.12
        func mix(_ shift: UInt32) -> UInt32 {
            let value = Double((source >> shift) & 255)
            return UInt32((value + (target - value) * share).rounded()) << shift
        }
        return mix(16) | mix(8) | mix(0)
    }
}

/// The part of SVG path data the glyphs use: M L H V C S A Z, absolute and relative.
enum SVGPath {
    static func path(_ data: String) -> Path {
        var path = Path()
        var scanner = Tokens(data)
        var command: Character = "M"
        var point = CGPoint.zero
        var start = CGPoint.zero
        var lastControl: CGPoint?
        while !scanner.done {
            if let next = scanner.command() { command = next }
            let relative = command.isLowercase
            let base = relative ? point : .zero
            func read() -> CGPoint { CGPoint(x: base.x + scanner.number(), y: base.y + scanner.number()) }
            var control: CGPoint?
            switch Character(command.uppercased()) {
            case "M":
                point = read(); start = point; path.move(to: point)
                command = relative ? "l" : "L"
            case "L":
                point = read(); path.addLine(to: point)
            case "H":
                point.x = scanner.number() + (relative ? point.x : 0); path.addLine(to: point)
            case "V":
                point.y = scanner.number() + (relative ? point.y : 0); path.addLine(to: point)
            case "C":
                let first = read(), second = read(), end = read()
                path.addCurve(to: end, control1: first, control2: second)
                control = second; point = end
            case "S":
                let first = lastControl.map { CGPoint(x: 2 * point.x - $0.x, y: 2 * point.y - $0.y) } ?? point
                let second = read(), end = read()
                path.addCurve(to: end, control1: first, control2: second)
                control = second; point = end
            case "A":
                let radius = scanner.number()
                _ = scanner.number() // ry: every arc of the set is circular
                _ = scanner.number() // rotation
                let large = scanner.number() != 0
                let sweep = scanner.number() != 0
                let end = read()
                arc(&path, from: point, to: end, radius: radius, large: large, sweep: sweep)
                point = end
            default:
                path.closeSubpath(); point = start
            }
            lastControl = control
        }
        return path
    }

    /// A circular SVG arc as cubic curves (SVG 1.1, F.6).
    private static func arc(_ path: inout Path, from: CGPoint, to: CGPoint, radius: CGFloat, large: Bool, sweep: Bool) {
        let dx = (from.x - to.x) / 2, dy = (from.y - to.y) / 2
        let half = dx * dx + dy * dy
        guard half > 0, radius > 0 else { path.addLine(to: to); return }
        let r = max(radius, half.squareRoot())
        let factor = max(0, (r * r - half) / half).squareRoot() * (large == sweep ? -1 : 1)
        let center = CGPoint(x: factor * dy + (from.x + to.x) / 2, y: -factor * dx + (from.y + to.y) / 2)
        let begin = atan2(from.y - center.y, from.x - center.x)
        var delta = atan2(to.y - center.y, to.x - center.x) - begin
        if sweep, delta < 0 { delta += 2 * .pi }
        if !sweep, delta > 0 { delta -= 2 * .pi }
        let count = max(1, Int((abs(delta) / (.pi / 2)).rounded(.up)))
        let step = delta / CGFloat(count)
        let k = 4.0 / 3.0 * tan(step / 4)
        for i in 0..<count {
            let a = begin + step * CGFloat(i), b = a + step
            path.addCurve(to: CGPoint(x: center.x + r * cos(b), y: center.y + r * sin(b)),
                          control1: CGPoint(x: center.x + r * (cos(a) - k * sin(a)), y: center.y + r * (sin(a) + k * cos(a))),
                          control2: CGPoint(x: center.x + r * (cos(b) + k * sin(b)), y: center.y + r * (sin(b) - k * cos(b))))
        }
    }

    private struct Tokens {
        private let text: [Character]
        private var index = 0
        init(_ string: String) { text = Array(string) }

        private mutating func skip() {
            while index < text.count, text[index] == " " || text[index] == "," { index += 1 }
        }

        var done: Bool { text[index...].allSatisfy { $0 == " " || $0 == "," } }

        mutating func command() -> Character? {
            skip()
            guard index < text.count, text[index].isLetter else { return nil }
            defer { index += 1 }
            return text[index]
        }

        /// "-.5.8" is two numbers: a second point or a minus starts the next one.
        mutating func number() -> CGFloat {
            skip()
            var raw = ""
            var dot = false
            while index < text.count {
                let c = text[index]
                if c.isNumber { raw.append(c) }
                else if c == "." && !dot { dot = true; raw.append(c) }
                else if c == "-" && raw.isEmpty { raw.append(c) }
                else { break }
                index += 1
            }
            // A character that is no number must not stall the parser.
            if raw.isEmpty, index < text.count { index += 1 }
            return CGFloat(Double(raw) ?? 0)
        }
    }
}

struct PhoneGlyphShape: Shape {
    let glyph: PhoneGlyph
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let transform = CGAffineTransform(translationX: rect.midX - side / 2, y: rect.midY - side / 2)
            .scaledBy(x: side / 24, y: side / 24)
        return SVGPath.path(glyph.data).applying(transform)
    }
}

/// One tile for every icon, in the chosen set.
struct PhoneGlyphTile: View {
    var glyph: PhoneGlyph? = nil
    /// An SF Symbol, for the actions that have no glyph of their own.
    var symbol: String? = nil
    var palette = PhonePalette()
    /// A set other than the stored one, and a fixed size: the thumbnails of the choice.
    var shownAs: SettingsIconStyle? = nil
    var fixed: CGFloat? = nil
    @AppStorage(SettingsIconStyle.key) private var stored = SettingsIconStyle.theme.rawValue
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 32

    private var style: SettingsIconStyle { shownAs ?? SettingsIconStyle(rawValue: stored) ?? .theme }

    var body: some View {
        let size = fixed ?? min(side, 40)
        let shape = RoundedRectangle(cornerRadius: fixed.map { $0 * 9 / 32 } ?? 9, style: .continuous)
        Group {
            switch style {
            case .theme: themed(size, shape)
            case .vivid: vivid(size, shape)
            case .glass: glass(size, shape)
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private func drawing(_ size: CGFloat, colour: Color, line: CGFloat) -> some View {
        ZStack {
            if let glyph {
                PhoneGlyphShape(glyph: glyph)
                    .stroke(colour, style: StrokeStyle(lineWidth: size / 32 * 18 / 24 * line, lineCap: .round, lineJoin: .round))
                    .frame(width: size * 18 / 32, height: size * 18 / 32)
            } else if let symbol {
                Image(systemName: symbol).font(.system(size: size * 15 / 32, weight: .medium)).foregroundStyle(colour)
            }
        }
        .frame(width: size, height: size)
    }

    private func themed(_ size: CGFloat, _ shape: RoundedRectangle) -> some View {
        drawing(size, colour: palette.tint, line: 1.75)
            .background(LinearGradient(colors: [palette.tint.opacity(palette.dark ? 0.36 : 0.22),
                                                palette.tint.opacity(palette.dark ? 0.14 : 0.08)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing), in: shape)
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.26), .white.opacity(0.10)],
                                                       startPoint: .top, endPoint: .center), lineWidth: 0.5))
    }

    private func vivid(_ size: CGFloat, _ shape: RoundedRectangle) -> some View {
        let hue = (glyph ?? .about).hue
        return drawing(size, colour: .white, line: 2)
            .background(LinearGradient(colors: [hue.top, hue.bottom], startPoint: .top, endPoint: .bottom), in: shape)
            .overlay(shape.strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0)],
                                                       startPoint: .top, endPoint: .center), lineWidth: 1))
    }

    private func glass(_ size: CGFloat, _ shape: RoundedRectangle) -> some View {
        let section = glyph ?? .about
        let hue = section.hue
        let dark = palette.dark
        let fill = dark
            ? AnyShapeStyle(RadialGradient(colors: [hue.top.opacity(0.33), hue.bottom.opacity(0.13)],
                                           center: UnitPoint(x: 0.3, y: 0), startRadius: 0, endRadius: size * 0.8))
            : AnyShapeStyle(LinearGradient(colors: [hue.top.opacity(0.22), hue.bottom.opacity(0.14)],
                                           startPoint: .top, endPoint: .bottom))
        return drawing(size, colour: Color(rgb: section.glassGlyph(dark: dark)), line: 1.9)
            .background {
                // The glow is drawn under the fill, so it does not wash the glyph.
                shape.fill(fill).shadow(color: dark ? hue.bottom.opacity(0.25) : .clear, radius: 7)
            }
            .overlay(shape.strokeBorder(dark ? hue.top.opacity(0.6) : hue.bottom.opacity(0.44), lineWidth: 0.75))
    }
}

/// Settings → Appearance: the three sets side by side, each shown by four of its tiles.
struct SettingsIconPicker: View {
    var palette = PhonePalette()
    @AppStorage(SettingsIconStyle.key) private var stored = SettingsIconStyle.theme.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: PD.tight) {
            ForEach(SettingsIconStyle.allCases, id: \.self) { style in card(style) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func card(_ style: SettingsIconStyle) -> some View {
        // As the tiles read it: a value nobody knows is the theme's set.
        let selected = (SettingsIconStyle(rawValue: stored) ?? .theme) == style
        return Button {
            withAnimation(reduceMotion ? PM.reduced : PM.standard) { stored = style.rawValue }
        } label: {
            VStack(spacing: 10) {
                VStack(spacing: 6) { // optical: two by two
                    HStack(spacing: 6) { tile(.sound, style); tile(.palette, style) }
                    HStack(spacing: 6) { tile(.offline, style); tile(.shield, style) }
                }
                Text(style.title).font(.footnote.weight(.semibold)).multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 4).padding(.vertical, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // Under the glass modifier, as on the app icons: the page's cards share one glass container, which
            // draws its glass over anything laid on a card afterwards, and no card looked chosen (IMG_1038).
            .overlay {
                RoundedRectangle(cornerRadius: PD.panelRadius, style: .continuous)
                    .strokeBorder(palette.tint, lineWidth: 3)
                    .opacity(selected ? 1 : 0)
                    .animation(PM.standard, value: selected)
            }
            .phoneGlass(radius: PD.panelRadius, minTint: 0.4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(style.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("icons." + style.rawValue)
    }

    private func tile(_ glyph: PhoneGlyph, _ style: SettingsIconStyle) -> some View {
        PhoneGlyphTile(glyph: glyph, shownAs: style, fixed: 26)
    }
}

/// The one row of Settings: tile, title with an optional grey line, then a value, a control or a chevron.
struct PhoneRow<Trailing: View>: View {
    private let glyph: PhoneGlyph?
    private let symbol: String?
    private let title: String
    private let subtitle: String?
    private let value: String?
    private let chevron: Bool
    private let trailing: Trailing
    var palette = PhonePalette()

    init(_ title: String, glyph: PhoneGlyph? = nil, symbol: String? = nil, subtitle: String? = nil, value: String? = nil,
         chevron: Bool = false, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.glyph = glyph
        self.symbol = symbol
        self.subtitle = subtitle
        self.value = value
        self.chevron = chevron
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 14) { // optical: tile to text
            if glyph != nil || symbol != nil { PhoneGlyphTile(glyph: glyph, symbol: symbol) }
            VStack(alignment: .leading, spacing: 2) { // optical: title and its note
                Text(title).font(.body).foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle).font(.footnote).foregroundStyle(palette.secondaryText)
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
            if let value {
                Text(value).font(.body).foregroundStyle(palette.secondaryText).lineLimit(1)
            }
            if chevron {
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary).opacity(0.6).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8) // optical: text never touches the separator at large type
        .frame(minHeight: subtitle == nil ? 52 : 56)
        .contentShape(Rectangle())
    }
}

extension PhoneRow where Trailing == EmptyView {
    init(_ title: String, glyph: PhoneGlyph? = nil, symbol: String? = nil, subtitle: String? = nil, value: String? = nil,
         chevron: Bool = false) {
        self.init(title, glyph: glyph, symbol: symbol, subtitle: subtitle, value: value, chevron: chevron) { EmptyView() }
    }
}

/// A row with a system switch.
struct PhoneToggleRow: View {
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool
    /// An «і» before the switch, for what needs more than a line (C3).
    var tip: InfoTip? = nil
    var palette = PhonePalette()

    var body: some View {
        PhoneRow(title, subtitle: subtitle) {
            HStack(spacing: PD.tight) {
                if let tip { tip.inRow }
                Toggle(title, isOn: $isOn).labelsHidden().tint(palette.switchTint)
            }
        }
    }
}

/// A tappable row: it lights up while pressed, like a system list row.
struct PhoneRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(Color.primary.opacity(configuration.isPressed ? 0.08 : 0))
    }
}

/// A push to another screen, drawn as a row.
struct PhoneLinkRow<Destination: View>: View {
    let title: String
    var glyph: PhoneGlyph? = nil
    var subtitle: String? = nil
    var value: String? = nil
    @ViewBuilder let destination: () -> Destination

    var body: some View {
        NavigationLink { destination().phoneBack() } label: {
            PhoneRow(title, glyph: glyph, subtitle: subtitle, value: value, chevron: true)
        }
        .buttonStyle(PhoneRowStyle())
    }
}

struct PhoneDivider: View {
    /// Starts where the text of the row starts.
    var icon = false
    var palette = PhonePalette()
    var body: some View {
        palette.hairline.frame(height: 0.5).padding(.leading, icon ? 62 : 16)
    }
}

/// A group of rows on one sheet of glass. Rows have no glass of their own.
struct PhoneCard<Content: View>: View {
    var title: String? = nil
    @ViewBuilder let content: () -> Content
    var palette = PhonePalette()

    var body: some View {
        VStack(alignment: .leading, spacing: PD.tight) {
            if let title {
                Text(title).font(.footnote.weight(.semibold)).foregroundStyle(palette.secondaryText)
                    .padding(.horizontal, 16).accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) { content() }
                .clipShape(RoundedRectangle(cornerRadius: PD.panelRadius, style: .continuous))
                .phoneGlass(radius: PD.panelRadius, minTint: 0.4)
        }
    }
}

// MARK: - Choice

private let phoneChoiceSpace = "phone.choice"

struct PhoneOption<Value: Hashable> {
    let value: Value
    let title: String
    var hint: String? = nil
    init(_ value: Value, _ title: String, _ hint: String? = nil) {
        self.value = value
        self.title = title
        self.hint = hint
    }
}

/// The open choice menu of a Settings page.
@MainActor
final class PhoneChoiceState: ObservableObject {
    struct Item {
        let title: String
        let hint: String?
        let selected: Bool
        let pick: () -> Void
    }
    struct Open {
        let id: String
        let anchor: CGRect
        let items: [Item]
    }
    @Published var open: Open?
}

/// How a choice shows its value: a capsule (Home, storage) or plain grey text like iOS Settings (setting rows).
enum PhoneChoiceLook { case capsule, plain }

/// The one way to pick a value in Settings: the value opens a glass menu beside itself.
struct PhoneChoice<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [PhoneOption<Value>]
    /// Shown instead of the selected option's name (a running timer).
    var text: String? = nil
    var look: PhoneChoiceLook = .capsule
    var palette = PhonePalette()
    @EnvironmentObject private var state: PhoneChoiceState
    @State private var frame = CGRect.zero

    init(title: String, selection: Binding<Value>, options: [PhoneOption<Value>], text: String? = nil,
         look: PhoneChoiceLook = .capsule) {
        self.title = title
        self._selection = selection
        self.options = options
        self.text = text
        self.look = look
    }

    private var value: String { text ?? options.first { $0.value == selection }?.title ?? "" }
    /// A long playlist name must not squeeze the row's title away.
    private var short: String { value.count > 18 ? String(value.prefix(17)) + "…" : value }

    var body: some View {
        let isOpen = state.open?.id == title
        Button(action: show) {
            Group {
                if look == .plain {
                    HStack(spacing: 7) { // optical: value and its chevrons
                        Text(short).font(.body).lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold))
                    }
                    .foregroundStyle(isOpen ? palette.tint : palette.secondaryText)
                } else {
                    HStack(spacing: 6) { // optical: value and its chevrons
                        Text(short).font(.subheadline.weight(.medium)).lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(isOpen ? palette.onTint : Color.primary)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 30)
                    .background(isOpen ? palette.tint : Color.primary.opacity(0.10), in: Capsule())
                }
            }
            .frame(minHeight: PD.hit)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(phoneChoiceSpace)) } action: { frame = $0 }
        .accessibilityLabel(title + ", " + value)
        .accessibilityIdentifier("choice." + title)
    }

    private func show() {
        let binding = $selection
        let items = options.map { option in
            PhoneChoiceState.Item(title: option.title, hint: option.hint, selected: option.value == selection) {
                binding.wrappedValue = option.value
            }
        }
        withAnimation(PM.sheet) { state.open = .init(id: title, anchor: frame, items: items) }
    }
}

/// A row that ends in a choice.
struct PhoneChoiceLine<Value: Hashable>: View {
    let title: String
    var subtitle: String? = nil
    @Binding var selection: Value
    let options: [PhoneOption<Value>]
    var text: String? = nil
    var tip: InfoTip? = nil
    var look: PhoneChoiceLook = .plain

    var body: some View {
        PhoneRow(title, subtitle: subtitle) {
            HStack(spacing: PD.tight) {
                if let tip { tip.inRow }
                PhoneChoice(title: title, selection: $selection, options: options, text: text, look: look)
            }
        }
    }
}

private struct PhoneChoiceMenu: View {
    let open: PhoneChoiceState.Open
    let height: CGFloat
    let close: () -> Void
    var palette = PhonePalette()

    var body: some View {
        let needed = open.items.reduce(CGFloat(0)) { $0 + ($1.hint == nil ? 52 : 64) }
        Group {
            if needed > height {
                ScrollView { rows }.frame(height: height)
            } else { rows }
        }
        .frame(width: 268)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        // A tenth of the theme over the glass, on top of whatever the glass slider says: at full transparency
        // the rows and switches under the menu ran into its items (IMG_1040).
        .background(palette.base.opacity(0.1), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .phoneGlass(radius: 20, backing: true)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(open.items.indices, id: \.self) { index in
                let item = open.items[index]
                if index > 0 { PhoneDivider() }
                Button {
                    item.pick()
                    close()
                } label: {
                    HStack(spacing: PD.gap) {
                        VStack(alignment: .leading, spacing: 2) { // optical: name and its note
                            Text(item.title).font(.body)
                            if let hint = item.hint {
                                Text(hint).font(.caption).foregroundStyle(palette.secondaryText)
                            }
                        }
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(palette.tint)
                            .opacity(item.selected ? 1 : 0)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .frame(minHeight: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PhoneRowStyle())
                .accessibilityAddTraits(item.selected ? .isSelected : [])
            }
        }
    }
}

/// Gives the screen's `PhoneChoice` capsules their menu, drawn above everything on it.
private struct PhoneChoiceHost: ViewModifier {
    @StateObject private var choice = PhoneChoiceState()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .coordinateSpace(.named(phoneChoiceSpace))
            .overlay { menu }
            .environmentObject(choice)
            .onDisappear { choice.open = nil }
    }

    private var menu: some View {
        GeometryReader { geo in
            if let open = choice.open {
                let below = geo.size.height - open.anchor.maxY - 24
                let above = open.anchor.minY - 24
                let needed = open.items.reduce(CGFloat(0)) { $0 + ($1.hint == nil ? 52 : 64) }
                let down = below >= needed || below >= above
                ZStack(alignment: down ? .topLeading : .bottomLeading) {
                    Color.black.opacity(0.28).ignoresSafeArea()
                        .onTapGesture(perform: close)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                    PhoneChoiceMenu(open: open, height: max(156, down ? below : above), close: close)
                        .padding(.leading, max(12, min(open.anchor.maxX - 268, geo.size.width - 280)))
                        .padding(.top, down ? open.anchor.maxY + 4 : 0)
                        .padding(.bottom, down ? 0 : geo.size.height - open.anchor.minY + 4)
                        .transition(reduceMotion ? AnyTransition.opacity
                                    : AnyTransition.scale(scale: 0.92, anchor: down ? .topTrailing : .bottomTrailing)
                                        .combined(with: .opacity))
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: down ? .topLeading : .bottomLeading)
            }
        }
    }

    private func close() {
        withAnimation(PM.quick) { choice.open = nil }
    }
}

extension View {
    func phoneChoiceHost() -> some View { modifier(PhoneChoiceHost()) }
}

/// A Settings screen: cards in one scroll and one glass container.
struct PhonePage<Content: View>: View {
    private let title: String
    private let content: () -> Content
    /// Long pages lay out only the cards in sight (L3).
    private let lazy: Bool

    init(title: String, lazy: Bool = false, @ViewBuilder content: @escaping () -> Content) {
        self.lazy = lazy
        self.title = title
        self.content = content
    }

    var body: some View {
        ScrollView {
            stack.padding(.horizontal, PD.margin).padding(.vertical, PD.gap)
        }
        .scrollDismissesKeyboard(.immediately)
        .phoneSurface()
        .phoneChoiceHost()
        .navigationTitle(title).phonePageTitle()
    }

    @ViewBuilder private var stack: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 0) { cards }
        } else { cards }
    }

    @ViewBuilder private var cards: some View {
        if lazy {
            LazyVStack(alignment: .leading, spacing: 22) { content() }
        } else {
            VStack(alignment: .leading, spacing: 22) { content() }
        }
    }
}

/// A button drawn as a row.
struct PhoneButtonRow: View {
    let title: String
    let symbol: String
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            PhoneRow(title, symbol: symbol) { if busy { ProgressView() } }
        }
        .buttonStyle(PhoneRowStyle())
    }
}
