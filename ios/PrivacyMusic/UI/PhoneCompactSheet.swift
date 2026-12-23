import SwiftUI

/// F40: a small sheet as tall as what is in it: a title on the left, a round close button, the content.
/// No navigation bar and no List, whose insets left a gap above and ran into the bottom below.
struct PhoneCompactSheet<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    /// A small picture before the title.
    var icon: AnyView? = nil
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss
    @State private var height: CGFloat = 220

    var body: some View {
        ScrollView {
            VStack(spacing: PD.gap) {
                HStack(spacing: PD.gap) {
                    if let icon { icon.accessibilityHidden(true) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.title3.weight(.semibold)).lineLimit(2)
                            .accessibilityAddTraits(.isHeader)
                        if let subtitle { Text(subtitle).font(.footnote).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 0)
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.footnote.bold())
                            .frame(width: 32, height: 32)
                            .background(Color.primary.opacity(0.10), in: Circle())
                            .frame(width: PD.hit, height: PD.hit).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(T("Закрити"))
                }
                content()
            }
            .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 16)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        // Never more than most of the screen: past that the content scrolls.
        .presentationDetents([.height(min(height, UIScreen.main.bounds.height * 0.6))])
        .presentationDragIndicator(.visible)
        .modifier(CompactSheetBacking())
    }
}

/// On iOS 26 a small sheet keeps the system's own glass (F40); older systems get the app's backing.
private struct CompactSheetBacking: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollIndicators(.hidden, axes: .vertical)
        } else {
            content.phoneSheet()
        }
    }
}
