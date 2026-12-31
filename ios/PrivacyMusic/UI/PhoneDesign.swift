import SwiftUI
import UIKit

/// One grid for every phone screen: 4-pt steps, the system's side margin, concentric corners.
enum PD {
    /// What iOS itself gives titles, search fields, bar buttons and grouped lists: 16 pt, or 20 pt on the wide
    /// phones. Anything else stands 4 pt off them.
    static let margin: CGFloat = UIScreen.main.bounds.width >= 414 ? 20 : 16
    /// A panel of rows or facts: one corner on Settings, Account, Statistics, Offline and the equalizer.
    static let panelRadius: CGFloat = 18
    static let gap: CGFloat = 12
    static let tight: CGFloat = 8
    static let section: CGFloat = 28
    static let hit: CGFloat = 44
    static let cardRadius: CGFloat = 22
    static let chipHeight: CGFloat = 36
    static let rowArt: CGFloat = 48
    static let rowArtRadius: CGFloat = 8
    static let heroRadius: CGFloat = 14
    /// The full-screen player's side margin (J11): covers, title, controls and lists share it.
    static let playerMargin: CGFloat = 24
    /// Cover on an album or playlist page, and its two equal buttons (J7).
    static let coverHero: CGFloat = 200
    static let action: CGFloat = 44
    static let actionMax: CGFloat = 168
    static let trackRow: CGFloat = 56
    /// Cards and notes sit this far above the bottom: over the tab bar and the mini player.
    static let overlayBottom: CGFloat = 84
    /// Rows you pick from in a sheet.
    static let sheetRow: CGFloat = 64
    /// Inner corner = outer corner − inset (Apple's concentric rule).
    static func inner(_ outer: CGFloat, inset: CGFloat) -> CGFloat { max(4, outer - inset) }
}

/// One type scale for every phone screen: the system font, Dynamic Type styles only.
/// Bold for titles, semibold for card and tile names, regular for rows. No expanded, rounded or heavy faces.
enum PT {
    static let hero = Font.largeTitle.weight(.bold)
    static let page = Font.title2.weight(.bold)
    static let section = Font.title3.weight(.bold)
    static let card = Font.headline
    static let cardSub = Font.footnote
    static let tile = Font.subheadline.weight(.semibold)
    static let tileLarge = Font.headline
}

/// A tile or chip name: a single word shrinks on one line instead of breaking mid-word
/// («Завантажен/о», IMG_1099); several words may take two lines.
struct TileTitle: View {
    let text: String
    var font: Font = PT.tile

    var body: some View {
        Text(text).font(font)
            .lineLimit(text.contains(" ") ? 2 : 1)
            .minimumScaleFactor(0.7)
            .allowsTightening(true)
            .multilineTextAlignment(.leading)
    }
}

extension PhonePalette {
    /// Cards sit on the app's own backdrop instead of the system grey.
    var card: Color { Color(rgb: current.glass).opacity(current.glassAlpha * (0.5 + 0.5 * frost)) }
    var cardStroke: Color { dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06) }
    var hairline: Color { dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08) }
}

/// Motion: the only curves and durations of the phone UI (J6). Appearing and disappearing is opacity only.
enum PM {
    /// UI tests slow the motion down to photograph it half-way (`-PMSlowAnimations 0.05`, debug builds only).
    private static let slowed: Double? = {
        #if DEBUG
        if let value = UserDefaults.standard.string(forKey: "PMSlowAnimations").flatMap(Double.init), value > 0 { return value }
        #endif
        return nil
    }()
    /// The speed of the interface's motion: every duration and spring response below is divided by it.
    static let rate: Double = slowed ?? 1.2
    /// Effects that repeat on their own keep their cadence: only the tests slow them.
    private static let cadence: Double = slowed ?? 1
    static let reduced = Animation.easeOut(duration: 0.2)
    static let quick = Animation.easeOut(duration: 0.18).speed(rate)
    static let standard = Animation.smooth(duration: 0.3).speed(rate)
    /// A sign of waiting comes and goes without drawing the eye.
    static let soft = Animation.easeInOut(duration: 0.45).speed(rate)
    static let playerTime = 0.42
    static let sheet = Animation.spring(response: playerTime, dampingFraction: 0.86).speed(rate)
    /// Cubic Hermite. A clamped tangent prevents overshooting either end of the capsule.
    static func flight(_ time: CGFloat, tangent: CGFloat) -> CGFloat {
        let t = min(1, max(0, time))
        return t * t * (3 - 2 * t) + min(3, max(0, tangent)) * t * (1 - t) * (1 - t)
    }

    // The cover clears the title before the title moves left. The buttons then
    // fan out underneath it. These are functions of position, also on reversal.
    static func titleTravel(_ t: CGFloat) -> CGFloat {
        flight((t - 0.14) / 0.36, tangent: 0)
    }

    static func controlTravel(_ t: CGFloat) -> CGFloat {
        let eased = flight(t, tangent: 0)
        return eased * eased
    }

    static func artTravel(_ t: CGFloat) -> CGFloat { t * t }

    /// The player's two headings are never on screen together: one leaves before the other arrives (F5+).
    static let headingOut = Animation.easeOut(duration: 0.15).speed(rate)
    static let headingIn = Animation.easeOut(duration: 0.18).delay(0.15).speed(rate)

    static let ring = Animation.easeInOut(duration: 0.9).speed(rate)

    // Continuous effects keep their cadence. They are not navigation transitions.
    static let edgeScroll = Animation.linear(duration: 0.16).speed(cadence)
    static let wobble = Animation.easeInOut(duration: 0.13).speed(cadence)
    static let pulse = Animation.easeInOut(duration: 0.8).speed(cadence)
    static let spin = Animation.linear(duration: 1.6).speed(cadence).repeatForever(autoreverses: false)
    static let wind = CAMediaTimingFunction(name: .easeInEaseOut)
    /// An indicator shows only when its state outlasts this, so short waits do not blink.
    static let settle: Duration = .milliseconds(250)
}

extension AnyTransition {
    /// For `if`/`else` branches inside a ZStack or a fixed frame.
    static var phoneFade: AnyTransition { .opacity }
}

extension View {
    /// The place stays reserved: the element only fades out and stops taking touches, so neighbours never jump.
    func phoneReveal(_ shown: Bool) -> some View {
        opacity(shown ? 1 : 0).allowsHitTesting(shown).accessibilityHidden(!shown).animation(PM.quick, value: shown)
    }
}

extension PhonePalette {
    /// Theme colour under glass: it stays glass (blur and edge), and text reads over anything behind it.
    static let backingOpacity = 0.80
    var backing: Color { base.opacity(Self.backingOpacity) }
    /// Secondary text on translucent surfaces: the system `.secondary` is too faint there.
    var secondaryText: Color { Color(rgb: current.sub) }
    /// Text on a tint fill.
    var onTint: Color { Color(rgb: current.onAccent) }
}

extension View {
    /// Pushed pages keep a small title on the phone; only the tab roots have a large one (DA12).
    @ViewBuilder func phonePageTitle() -> some View {
        if UIDevice.current.userInterfaceIdiom == .phone { navigationBarTitleDisplayMode(.inline) } else { self }
    }
}

extension View {
    /// A tab's large title on the same line as the bar's buttons, not on a line of its own (IMG_0981).
    @ViewBuilder func phoneRootTitle() -> some View {
        if UIDevice.current.userInterfaceIdiom == .phone { toolbarTitleDisplayMode(.inlineLarge) } else { self }
    }
}

extension View {
    /// The touch area stays 44 pt, but layout sees only the glyph, so the glyph's edge sits on the grid (J11.2).
    func opticalWidth(_ glyph: CGFloat, hit: CGFloat = PD.hit) -> some View {
        frame(width: hit, height: hit).contentShape(Rectangle()).padding(.horizontal, -(hit - glyph) / 2)
    }
}

/// Measured widths of SF Symbols, so nothing is nudged by eye.
enum PlayerGlyphs {
    static func width(_ symbol: String, style: UIFont.TextStyle) -> CGFloat {
        measure(symbol, UIImage.SymbolConfiguration(textStyle: style))
    }

    static func width(_ symbol: String, size: CGFloat, weight: UIImage.SymbolWeight) -> CGFloat {
        measure(symbol, UIImage.SymbolConfiguration(pointSize: size, weight: weight))
    }

    private static func measure(_ symbol: String, _ configuration: UIImage.SymbolConfiguration) -> CGFloat {
        min(PD.hit, UIImage(systemName: symbol, withConfiguration: configuration)?.size.width ?? PD.hit)
    }
}

/// Glass shapes standing side by side, drawn in one pass instead of one each. Spacing 0: they never melt
/// into each other, so the look is the same.
struct PhoneGlassRow<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 0) { content }
        } else {
            content
        }
    }
}

struct PhoneBacking: View {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    var palette = PhonePalette()
    var body: some View {
        if solid || contrast == .increased {
            palette.base
        } else if #available(iOS 26.0, *), palette.glass {
            Color.clear.glassEffect(palette.liquid(), in: Rectangle())
        } else {
            ZStack { Rectangle().fill(.ultraThinMaterial); palette.backing.opacity(palette.frost) }
        }
    }
}

private struct PhoneSheetBacking: ViewModifier {
    func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .phone {
            content.presentationBackground { PhoneBacking() }.scrollIndicators(.hidden, axes: .vertical)
        } else { content }
    }
}

extension View {
    /// On the root of every sheet, instead of the see-through system background.
    func phoneSheet() -> some View { modifier(PhoneSheetBacking()) }
}

struct PhoneCardFill: View {
    var palette = PhonePalette()
    var radius: CGFloat = PD.cardRadius
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape.fill(palette.card).overlay(shape.strokeBorder(palette.cardStroke, lineWidth: 0.5))
    }
}

private struct PhoneRows: ViewModifier {
    var palette = PhonePalette()
    func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .phone {
            content.listRowBackground(palette.card).listRowSeparatorTint(palette.hairline)
        } else { content }
    }
}

extension View {
    /// Apply to every Section (or row group) of a List/Form on the phone.
    func phoneRows() -> some View { modifier(PhoneRows()) }
}

extension View {
    /// A page whose photo or banner runs under the bar keeps the soft top edge.
    @ViewBuilder func phoneHeroEdges() -> some View {
        if #available(iOS 26.0, *) { scrollEdgeEffectStyle(.soft, for: .top) } else { self }
    }

    @ViewBuilder func phoneSoftEdges() -> some View {
        // The top edge is hard: rows must not show through under the title and the bar's buttons (F21).
        if #available(iOS 26.0, *) { scrollEdgeEffectStyle(.hard, for: .top).scrollEdgeEffectStyle(.soft, for: .bottom) }
        else { self }
    }
}

/// Sheets close with a round ✕ in the corner (iOS 26 glass), not with a word in a capsule.
struct SheetCloseButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: "xmark").font(.body.weight(.semibold)) }
            .accessibilityLabel(T("Закрити"))
            .tint(.primary)
    }
}

/// iOS Settings look: a white symbol on a small coloured tile, one fixed colour per row.
struct SettingsLabel: View {
    let title: String
    let symbol: String
    let color: Color
    var palette = PhonePalette()
    init(_ title: String, _ symbol: String, _ color: Color) { self.title = title; self.symbol = symbol; self.color = color }

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background((palette.mono ? Color.gray : color).gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
        }
    }
}

/// A settings row with a menu: the value is at the right of the title, or right under it, never in between.
struct PhoneChoiceRow<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(Value, String)]
    var palette = PhonePalette()

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                Text(title).fixedSize()
                Spacer(minLength: PD.gap)
                menu
            }
            VStack(alignment: .leading, spacing: 4) { // optical: value sits under its title
                Text(title)
                menu
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: PD.hit)
    }

    private var menu: some View {
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options.indices, id: \.self) { Text(options[$0].1).tag(options[$0].0) }
            }
        } label: {
            HStack(spacing: 4) { // optical: value and its chevrons
                Text(options.first { $0.0 == selection }?.1 ?? "").lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.footnote)
            }
            .foregroundStyle(palette.tint)
        }
    }
}
