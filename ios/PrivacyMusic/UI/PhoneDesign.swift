import SwiftUI
import UIKit

/// One grid for every phone screen: 4-pt steps, 20-pt side margins, concentric corners.
enum PD {
    static let margin: CGFloat = 20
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
    static let playerMargin: CGFloat = margin + 4
    /// Cover on an album or playlist page, and its two equal buttons (J7).
    static let coverHero: CGFloat = 248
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

extension PhonePalette {
    /// Cards sit on the app's own backdrop instead of the system grey.
    var card: Color { dark ? Color.white.opacity(0.075) : Color.white.opacity(0.82) }
    var cardStroke: Color { dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06) }
    var hairline: Color { dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08) }
}

/// Motion: the only curves and durations of the phone UI (J6). Appearing and disappearing is opacity only.
enum PM {
    /// UI tests slow the motion down to photograph it half-way (`-PMSlowAnimations 0.05`, debug builds only).
    static let rate: Double = {
        #if DEBUG
        if let value = UserDefaults.standard.string(forKey: "PMSlowAnimations").flatMap(Double.init), value > 0 { return value }
        #endif
        return 1
    }()
    static let quick = Animation.easeOut(duration: 0.18).speed(rate)
    static let standard = Animation.smooth(duration: 0.3).speed(rate)
    static let sheet = Animation.spring(response: 0.42, dampingFraction: 0.86).speed(rate)
    /// The player's two headings are never on screen together: one leaves before the other arrives (F5+).
    static let headingOut = Animation.easeOut(duration: 0.12).speed(rate)
    static let headingIn = Animation.easeOut(duration: 0.18).delay(0.15).speed(rate)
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

/// Loading / error / empty / content in one box that cross-fades when `key` changes.
/// Not for long lazy lists: the content is laid out as one block.
struct PhonePhase<Key: Hashable, Content: View>: View {
    let key: Key
    var spacing: CGFloat = PD.tight
    var minHeight: CGFloat = 0
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: spacing) { content() }
                .frame(maxWidth: .infinity)
                .id(key).transition(.phoneFade)
        }
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .top)
        .animation(PM.standard, value: key)
    }
}

extension PhonePalette {
    /// Theme colour under glass: it stays glass (blur and edge), and text reads over anything behind it.
    static let backingOpacity = 0.80
    var backing: Color { base.opacity(Self.backingOpacity) }
    /// Secondary text on translucent surfaces: the system `.secondary` is too faint there.
    var secondaryText: Color { Color.primary.opacity(0.72) }
    /// Text on a tint fill: black or white, whichever contrasts more with this accent.
    var onTint: Color {
        var (r, g, b, a) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
        guard UIColor(tint).getRed(&r, green: &g, blue: &b, alpha: &a) else { return .white }
        func linear(_ v: CGFloat) -> CGFloat { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let luminance = 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        return luminance > 0.18 ? .black : .white
    }
}

extension View {
    /// Pushed pages keep a small title on the phone; only the tab roots have a large one (DA12).
    @ViewBuilder func phonePageTitle() -> some View {
        if UIDevice.current.userInterfaceIdiom == .phone { navigationBarTitleDisplayMode(.inline) } else { self }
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

struct PhoneBacking: View {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    var palette = PhonePalette()
    var body: some View {
        if solid || contrast == .increased {
            palette.base
        } else {
            ZStack { Rectangle().fill(.ultraThinMaterial); palette.backing }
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

/// Primary/secondary actions: Liquid Glass on iOS 26, bordered capsules before.
struct PhoneActionStyle: ViewModifier {
    let prominent: Bool
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if prominent { content.buttonStyle(.glassProminent) } else { content.buttonStyle(.glass) }
        } else {
            if prominent { content.buttonStyle(.borderedProminent) } else { content.buttonStyle(.bordered) }
        }
    }
}

extension View {
    func phoneAction(prominent: Bool = false) -> some View {
        modifier(PhoneActionStyle(prominent: prominent)).controlSize(.large).buttonBorderShape(.capsule)
    }
}

extension View {
    @ViewBuilder func phoneSoftEdges() -> some View {
        if #available(iOS 26.0, *) { scrollEdgeEffectStyle(.soft, for: .all) } else { self }
    }
}

struct ZoomSource: ViewModifier {
    let id: String
    let namespace: Namespace.ID
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) { content.matchedTransitionSource(id: id, in: namespace) } else { content }
    }
}

struct ZoomDestination: ViewModifier {
    let id: String
    let namespace: Namespace.ID
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), !reduceMotion { content.navigationTransition(.zoom(sourceID: id, in: namespace)) } else { content }
    }
}

/// Sheets close with a round ✕ in the corner (iOS 26 glass), not with a word in a capsule.
struct SheetCloseButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: "xmark").font(.body.weight(.semibold)) }
            .accessibilityLabel(T("Закрити"))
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
