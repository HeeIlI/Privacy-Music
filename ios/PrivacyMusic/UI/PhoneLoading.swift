import SwiftUI

/// Waiting without a spinner: nothing for the first two seconds, then still shapes of the rows to come (DA3).
struct PhoneLoading: View {
    var rows = 4
    /// Seconds before the rows show: a quick answer then draws no flash. A page sliding up passes 0.
    var delay = 2.0
    /// How visible the shapes are; over a cover's colours they need more.
    var ink = 0.06
    @State private var late = false

    var body: some View {
        VStack(spacing: PD.gap) {
            ForEach(0..<rows, id: \.self) { _ in
                HStack(spacing: PD.gap) {
                    RoundedRectangle(cornerRadius: PD.rowArtRadius, style: .continuous)
                        .frame(width: PD.rowArt, height: PD.rowArt)
                    VStack(alignment: .leading, spacing: PD.tight) {
                        Capsule().frame(maxWidth: PD.coverHero).frame(height: PD.gap)
                        Capsule().frame(width: PD.actionMax * 0.7, height: PD.tight)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .foregroundStyle(Color.primary.opacity(ink))
        .padding(.horizontal, PD.margin).padding(.vertical, PD.tight)
        .frame(maxWidth: .infinity)
        .opacity(late ? 1 : 0)
        .animation(PM.standard, value: late)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(T("Завантаження"))
        .task {
            try? await Task.sleep(for: .seconds(delay))
            late = true
        }
    }
}
