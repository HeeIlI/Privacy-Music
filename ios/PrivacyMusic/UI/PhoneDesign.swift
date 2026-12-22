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
    /// Inner corner = outer corner − inset (Apple's concentric rule).
    static func inner(_ outer: CGFloat, inset: CGFloat) -> CGFloat { max(4, outer - inset) }
}

extension PhonePalette {
    /// Cards sit on the app's own backdrop instead of the system grey.
    var card: Color { dark ? Color.white.opacity(0.075) : Color.white.opacity(0.82) }
    var cardStroke: Color { dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06) }
    var hairline: Color { dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08) }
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
