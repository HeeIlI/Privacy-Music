import SwiftUI

/// A round «і» that explains a setting in a small popover, instead of a grey footnote (J9).
/// Warnings about deleted data or data leaving the phone stay visible and do not use it.
struct InfoTip: View {
    let title: String
    let text: String
    var privacy: String? = nil
    var palette = PhonePalette()
    @State private var shown = false

    var body: some View {
        Button { shown = true } label: {
            Image(systemName: "info.circle").font(.body).foregroundStyle(palette.tint)
                .frame(width: PD.hit, height: PD.hit).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(T("Детальніше") + ", " + title)
        .sensoryFeedback(.selection, trigger: shown)
        .popover(isPresented: $shown, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: PD.tight) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                if let privacy {
                    Label { Text(privacy) } icon: { Image(systemName: "lock.shield.fill").foregroundStyle(palette.tint) }
                        .font(.footnote).padding(.top, 4)
                        .accessibilityLabel(T("Приватність") + ": " + privacy)
                }
            }
            .padding(PD.margin - 4)
            .frame(maxWidth: 320, alignment: .leading)
            .presentationCompactAdaptation(.popover)
            .modifier(InfoTipBackground())
        }
    }
}

/// iOS 26 draws the popover as glass by itself.
private struct InfoTipBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) { content } else { content.presentationBackground(.regularMaterial) }
    }
}
