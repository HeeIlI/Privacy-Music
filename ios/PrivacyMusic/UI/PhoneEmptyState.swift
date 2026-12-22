import SwiftUI

/// Every empty, missing or failed screen looks the same, in the theme (DA1).
struct PhoneEmptyState<Actions: View>: View {
    var palette = PhonePalette()
    let title: String
    let symbol: String
    var message: String? = nil
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(spacing: PD.gap) {
            Image(systemName: symbol).font(.largeTitle).foregroundStyle(palette.tint)
                .frame(width: PD.sheetRow, height: PD.sheetRow)
                .background(palette.tint.opacity(0.14), in: Circle())
                .accessibilityHidden(true)
            Text(title).font(.headline)
            if let message, !message.isEmpty {
                Text(message).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
            }
            actions()
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, PD.section).padding(.vertical, PD.margin)
        .frame(maxWidth: .infinity)
        // Inside a List: on the screen's own background, not on a grey system row.
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }
}

extension PhoneEmptyState where Actions == EmptyView {
    init(_ title: String, symbol: String, message: String? = nil) {
        self.init(title: title, symbol: symbol, message: message) { EmptyView() }
    }
}
