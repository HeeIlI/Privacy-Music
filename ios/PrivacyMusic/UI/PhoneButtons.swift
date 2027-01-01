import SwiftUI

/// The one set of buttons (F6): filled for the screen's main action, glass for the second, a round glass icon
/// and a bare tinted word. Pressed and disabled look the same everywhere.
struct PMCapsule: ButtonStyle {
    let prominent: Bool
    var small = false

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, prominent: prominent, small: small)
    }

    private struct Face: View {
        let configuration: Configuration
        let prominent: Bool
        let small: Bool
        @Environment(\.isEnabled) var enabled
        var palette = PhonePalette()

        var body: some View {
            let height = small ? PD.chipHeight : PD.action
            let label = configuration.label
                .fontWeight(.semibold)
                .multilineTextAlignment(.center)
                .padding(.horizontal, small ? PD.gap : 16)
                .padding(.vertical, 6)
                .frame(minHeight: height)
            Group {
                if prominent {
                    label.foregroundStyle(palette.onTint).background(palette.tint, in: Capsule())
                } else {
                    label.foregroundStyle(configuration.role == .destructive ? Color.red : Color.primary)
                        .phoneGlass(radius: height / 2, interactive: true, backing: true)
                }
            }
            .frame(minHeight: small ? PD.hit : nil)
            .contentShape(Rectangle())
            .pmPressed(configuration.isPressed, enabled: enabled)
        }
    }
}

struct PMIcon: ButtonStyle {
    var active = false

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, active: active)
    }

    private struct Face: View {
        let configuration: Configuration
        let active: Bool
        @Environment(\.isEnabled) var enabled
        var palette = PhonePalette()

        var body: some View {
            let label = configuration.label.font(.system(size: 17, weight: .semibold))
                .frame(width: PD.action, height: PD.action)
            Group {
                if active {
                    label.foregroundStyle(palette.base).background(Color.primary, in: Circle())
                } else {
                    label.foregroundStyle(Color.primary)
                        .phoneGlass(radius: PD.action / 2, interactive: true, backing: true)
                }
            }
            .contentShape(Circle())
            .pmPressed(configuration.isPressed, enabled: enabled)
        }
    }
}

struct PMText: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration)
    }

    private struct Face: View {
        let configuration: Configuration
        @Environment(\.isEnabled) var enabled
        var palette = PhonePalette()

        var body: some View {
            configuration.label
                .foregroundStyle(configuration.role == .destructive ? Color.red : palette.tint)
                .frame(minHeight: PD.hit)
                .contentShape(Rectangle())
                .pmPressed(configuration.isPressed, enabled: enabled)
        }
    }
}

private extension View {
    func pmPressed(_ pressed: Bool, enabled: Bool) -> some View {
        scaleEffect(pressed ? 0.96 : 1)
            .opacity(!enabled ? 0.4 : pressed ? 0.85 : 1)
            .animation(PM.quick, value: pressed)
    }
}

extension ButtonStyle where Self == PMCapsule {
    static var pmPrimary: PMCapsule { PMCapsule(prominent: true) }
    static var pmSecondary: PMCapsule { PMCapsule(prominent: false) }
}

extension ButtonStyle where Self == PMIcon {
    static var pmIcon: PMIcon { PMIcon() }
}

extension ButtonStyle where Self == PMText {
    static var pmText: PMText { PMText() }
}

extension View {
    func phoneAction(prominent: Bool = false) -> some View {
        buttonStyle(PMCapsule(prominent: prominent))
    }
}

private struct SectionEditEntryKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }

extension EnvironmentValues {
    /// Set on Home's first titled section only: its header then carries the way into Home's edit mode.
    var sectionEditEntry: (() -> Void)? {
        get { self[SectionEditEntryKey.self] }
        set { self[SectionEditEntryKey.self] = newValue }
    }
}

/// One title style, one left edge for every section of a tab (F20).
struct PhoneSectionHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: () -> Trailing
    @Environment(\.sectionEditEntry) private var editEntry

    var body: some View {
        HStack(spacing: PD.tight) {
            Text(title).font(PT.section).lineLimit(2).minimumScaleFactor(0.85).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            trailing()
            if let editEntry {
                Button(action: editEntry) {
                    Image(systemName: "square.grid.2x2").font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: PD.hit, height: PD.hit).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // The glyph, not the touch area, stands on the page's margin.
                .padding(.trailing, -12)
                .accessibilityLabel(T("Змінити Головну"))
                // The margins' audit reads frames: this one's touch area passes the margin on purpose.
                .accessibilityIdentifier("fullbleed.homeEdit")
            }
        }
        .padding(.horizontal, PD.margin)
    }
}

extension PhoneSectionHeader where Trailing == EmptyView {
    init(_ title: String) {
        self.init(title: title) { EmptyView() }
    }
}
