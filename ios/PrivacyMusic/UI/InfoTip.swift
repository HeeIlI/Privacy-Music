import SwiftUI

/// A round «і» that explains a setting in a small popover, instead of a grey footnote (J9).
/// Warnings about deleted data or data leaving the phone stay visible and do not use it.
struct InfoTip: View {
    let title: String
    let text: String
    var privacy: String? = nil
    var palette = PhonePalette()
    @State private var shown = false
    @State private var height: CGFloat = 240
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        Button { shown = true } label: {
            Image(systemName: "info.circle").font(.body).foregroundStyle(palette.tint)
                .frame(width: PD.hit, height: PD.hit).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The sheet's height is known before it opens, so it does not jump once shown (F33, A9).
        .background {
            if type > .large {
                message.frame(width: UIScreen.main.bounds.width).fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                    .hidden().allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .accessibilityLabel(T("Детальніше") + ", " + title)
        .sensoryFeedback(.selection, trigger: shown)
        // With larger text a popover cuts the words off: a sheet as tall as they are.
        .popover(isPresented: presented(large: false), arrowEdge: .top) {
            ViewThatFits(in: .vertical) {
                message
                ScrollView { message }
            }
            .frame(idealWidth: 320, maxWidth: 320, maxHeight: UIScreen.main.bounds.height * 0.6)
            .presentationCompactAdaptation(.popover)
            .presentationBackground { PhoneBacking() }
        }
        .sheet(isPresented: presented(large: true)) {
            ScrollView { message }
            .scrollBounceBehavior(.basedOnSize)
            .presentationDetents([.height(height + 24)])
            .presentationDragIndicator(.visible)
            .phoneSheet()
        }
    }

    private func presented(large: Bool) -> Binding<Bool> {
        Binding(get: { shown && (type > .large) == large }, set: { if !$0 { shown = false } })
    }

    private var message: some View {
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
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
