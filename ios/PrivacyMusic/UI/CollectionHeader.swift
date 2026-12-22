import SwiftUI

/// The head of an album, playlist or downloads page on the phone (J7): cover, one name, one line of facts,
/// two equal buttons that do not grow with large text. Nothing else stands between them and the songs.
struct CollectionHeader<Cover: View>: View {
    var palette = PhonePalette()
    @Environment(\.dynamicTypeSize) private var type
    let title: String
    /// Artist or author, when the data gives one on its own.
    var primary: String? = nil
    /// «Album · 2025 · 22 songs · 1 h 25 min», as it came.
    var meta: String? = nil
    var metaLines = 1
    /// A short playlist description; a tap shows all of it.
    var note: String? = nil
    let canPlay: Bool
    var starting = false
    let play: () -> Void
    let shuffle: () -> Void
    @ViewBuilder let cover: () -> Cover
    @State private var reading = false

    var body: some View {
        VStack(spacing: 0) {
            cover()
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: PD.coverHero)
                .clipShape(RoundedRectangle(cornerRadius: PD.heroRadius, style: .continuous))
                .shadow(color: .black.opacity(0.35), radius: 16, y: 8)
                .padding(.horizontal, PD.margin + PD.hit)
            Text(title)
                .font(.title2.bold()).lineLimit(2).minimumScaleFactor(0.85)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, PD.tight * 2)
            if let primary, !primary.isEmpty {
                Text(primary).font(.subheadline.weight(.semibold)).foregroundStyle(palette.tint).lineLimit(1)
                    .padding(.top, PD.tight / 2)
            }
            if let meta, !meta.isEmpty {
                Text(meta).font(.footnote).foregroundStyle(.secondary)
                    .lineLimit(type.isAccessibilitySize ? nil : metaLines).minimumScaleFactor(0.85)
                    .padding(.top, PD.tight / 4)
            }
            buttons.padding(.top, PD.margin).padding(.horizontal, PD.margin)
            if let note, !note.isEmpty {
                Button { reading = true } label: {
                    Text(note).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                        .frame(maxWidth: .infinity, minHeight: PD.hit).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, PD.gap).padding(.horizontal, PD.margin)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.bottom, PD.margin + PD.tight / 2)
        .sheet(isPresented: $reading) { DescriptionSheet(text: note ?? "") }
    }

    private var buttons: some View {
        // One under the other only at accessibility sizes.
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: PD.gap)) : AnyLayout(HStackLayout(spacing: PD.gap))
        let width: CGFloat? = type.isAccessibilitySize ? .infinity : PD.actionMax
        return layout {
            Button(action: play) {
                label(T("Відтворити"), "play.fill", busy: starting)
                    .foregroundStyle(palette.onTint)
                    .frame(maxWidth: width, minHeight: PD.action)
                    .background(palette.tint, in: Capsule())
            }
            Button(action: shuffle) {
                label(T("Перемішати"), "shuffle")
                    .foregroundStyle(palette.tint)
                    .frame(maxWidth: width, minHeight: PD.action)
                    .phoneGlass(radius: PD.cardRadius, interactive: true)
            }
        }
        .buttonStyle(.plain)
        .disabled(!canPlay || starting)
        .opacity(canPlay ? 1 : 0.5)
    }

    private func label(_ title: String, _ symbol: String, busy: Bool = false) -> some View {
        HStack(spacing: PD.tight) {
            // No spinner: the button shows "pause" at once, as the player does (BR1).
            Image(systemName: busy ? "pause.fill" : symbol).font(.footnote.bold())
                .contentTransition(.symbolEffect(.replace))
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .animation(PM.quick, value: busy)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .contentShape(Capsule())
    }
}

/// The description of an album or playlist, at the bottom of the page.
struct DescriptionCard: View {
    var palette = PhonePalette()
    let text: String
    @State private var reading = false

    var body: some View {
        Button { reading = true } label: {
            VStack(alignment: .leading, spacing: PD.tight - 2) {
                Text(T("Опис")).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary).lineLimit(4)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(PD.gap + PD.tight / 2)
            .phoneGlass(radius: PD.cardRadius)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, PD.margin)
        .sheet(isPresented: $reading) { DescriptionSheet(text: text) }
    }
}

struct DescriptionSheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(text).font(.body).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(PD.margin)
            }
            .background { PhoneBackdrop() }
            .navigationTitle(T("Опис")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { SheetCloseButton { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .phoneSheet()
    }
}
