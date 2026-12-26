import SwiftUI

/// Right edges of the duration column, read by TrackRowTests.
struct DurationEdgeKey: PreferenceKey {
    static let defaultValue: [CGFloat] = []
    static func reduce(value: inout [CGFloat], nextValue: () -> [CGFloat]) { value += nextValue() }
}

/// The one song line of every list: cover, title over artist, marks, and the length in a column of its own.
/// Only the names are ever cut short, so lengths line up on one edge.
struct TrackColumns<Cover: View, Marks: View>: View {
    let title: String
    let subtitle: String
    let duration: Double?
    var isCurrent = false
    var emphasized = false
    /// Tempo and key, where a list shows them: a block at the right, or with large text a line of its own.
    var facts: MixFacts.Facts? = nil
    @ViewBuilder var cover: () -> Cover
    @ViewBuilder var marks: () -> Marks
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        HStack(spacing: 12) {
            cover()
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(emphasized ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? Color.accentColor : Color.primary)
                    .lineLimit(type.isAccessibilitySize ? nil : 2)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(type.isAccessibilitySize ? nil : 1)
                }
                if let facts, large { MixFactsLine(facts: facts, duration: duration) }
            }
            // The text takes everything up to the marks: a spacer between cost 20 points of every title (IMG_0983).
            .frame(maxWidth: .infinity, alignment: .leading)
            // A slot that is there with a mark or without, so that lengths stand in one column (F39).
            HStack(spacing: 4) { marks() }.frame(minWidth: 20, alignment: .trailing)
            if let facts {
                if !large {
                    MixFactsBlock(facts: facts, duration: duration)
                        .fixedSize()
                        .layoutPriority(1)
                        .background(GeometryReader { proxy in
                            Color.clear.preference(key: DurationEdgeKey.self, value: [proxy.frame(in: .global).maxX])
                        })
                }
            } else if let duration {
                Text(formatTime(duration))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .layoutPriority(1)
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: DurationEdgeKey.self, value: [proxy.frame(in: .global).maxX])
                    })
            }
        }
        .frame(minHeight: facts != nil && large ? 72 : nil)
    }

    private var large: Bool { type >= .xLarge }
}
