import SwiftUI

/// A round «і» that explains a setting in a small popover, instead of a grey footnote (J9).
/// Warnings about deleted data or data leaving the phone stay visible and do not use it.
struct InfoTip: View {
    let title: String
    let text: String
    var privacy: String? = nil
    var palette = PhonePalette()
    @State private var shown = false
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        Button { shown = true } label: {
            Image(systemName: "info.circle").font(.body).foregroundStyle(palette.tint)
                .frame(width: PD.hit, height: PD.hit).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(T("Детальніше") + ", " + title)
        .sensoryFeedback(.selection, trigger: shown) { _, _ in Haptics.on }
        // With larger text a popover cuts the words off: a sheet as tall as they are.
        .popover(isPresented: presented(large: false), arrowEdge: .top) {
            ViewThatFits(in: .vertical) {
                message(titled: true)
                ScrollView { message(titled: true) }
            }
            .frame(idealWidth: 320, maxWidth: 320, maxHeight: UIScreen.main.bounds.height * 0.6)
            .presentationCompactAdaptation(.popover)
            .presentationBackground { PhoneBacking() }
        }
        .sheet(isPresented: presented(large: true)) {
            PhoneCompactSheet(title: title) { message(titled: false) }
        }
    }

    /// Inside a settings row: the same touch area, without making the row taller or taking the title's room.
    var inRow: some View { padding(.vertical, -6).padding(.horizontal, -6) }

    private func presented(large: Bool) -> Binding<Bool> {
        Binding(get: { shown && (type > .large) == large }, set: { if !$0 { shown = false } })
    }

    private func message(titled: Bool) -> some View {
        VStack(alignment: .leading, spacing: PD.tight) {
            if titled { Text(title).font(.headline) }
            Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            if let privacy {
                Label { Text(privacy) } icon: { Image(systemName: "lock.shield.fill").foregroundStyle(palette.tint) }
                    .font(.footnote).padding(.top, 4)
                    .accessibilityLabel(T("Приватність") + ": " + privacy)
            }
        }
        .padding(titled ? PD.margin - 4 : 0) // in the sheet PhoneCompactSheet already pads: one left edge with the title
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
