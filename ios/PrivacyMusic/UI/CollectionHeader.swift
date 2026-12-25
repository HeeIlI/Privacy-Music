import SwiftUI

/// The head of an album, playlist or downloads page on the phone (J7): cover, one name, one line of facts,
/// a short description, two equal buttons and, for a playlist, its sort and search row (F26).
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
    /// Sort, offline filter and search, under the buttons.
    var controls: AnyView? = nil
    /// Side margin of the buttons and the controls: none inside a grouped list, which has its own, so they end
    /// where the rows' card ends.
    var side: CGFloat = PD.margin
    /// Tells the page whether the big title has left the screen, so the bar can show it: never both at once.
    var titleHidden: (Bool) -> Void = { _ in }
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
                // Clear of the buttons in the bar (F39).
                .padding(.top, 16)
            Text(title)
                .font(.title2.bold()).lineLimit(2).minimumScaleFactor(0.85)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 16)
                .padding(.horizontal, PD.margin)
                .onGeometryChange(for: Bool.self) { $0.frame(in: .global).maxY < collectionBarBottom } action: { titleHidden($0) }
            if let primary, !primary.isEmpty {
                Text(primary).font(.subheadline.weight(.semibold)).foregroundStyle(palette.tint).lineLimit(1)
                    .padding(.top, PD.tight / 2)
            }
            if let meta, !meta.isEmpty {
                Text(meta).font(.subheadline).foregroundStyle(.secondary)
                    .lineLimit(type.isAccessibilitySize ? nil : metaLines).minimumScaleFactor(0.85)
                    .padding(.top, PD.tight / 4)
                    .padding(.horizontal, PD.margin)
            }
            if let note, !note.isEmpty {
                Text(note).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { reading = true }
                    .accessibilityAddTraits(.isButton)
                    .padding(.top, 6).padding(.horizontal, PD.margin)
            }
            buttons.padding(.top, 16).padding(.horizontal, side)
            if let controls { controls.padding(.top, 16).padding(.horizontal, side) }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.bottom, PD.gap)
        .sheet(isPresented: $reading) { DescriptionSheet(text: note ?? "") }
    }

    private var buttons: some View {
        // One under the other only at accessibility sizes.
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: PD.gap)) : AnyLayout(HStackLayout(spacing: PD.gap))
        return layout {
            Button(action: play) { label(T("Відтворити"), "play.fill", busy: starting) }
                .buttonStyle(.pmPrimary)
            Button(action: shuffle) { label(T("Перемішати"), "shuffle") }
                .buttonStyle(.pmSecondary)
        }
        .disabled(!canPlay || starting)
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
        .frame(maxWidth: .infinity)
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

/// Lowest point of the status bar plus navigation bar, in screen coordinates.
let collectionBarBottom: CGFloat = 110

/// The CLDR form for `n`: Ukrainian and Polish have a third one, the rest two. Every form is a literal T()
/// at the call site, which is what the i18n script reads.
func plural(_ n: Int, one: String, few: String, many: String) -> String {
    let language = I18n.current
    guard language == "uk" || language == "pl" else { return n == 1 ? one : many }
    let isOne = language == "uk" ? n % 10 == 1 && n % 100 != 11 : n == 1
    if isOne { return one }
    return (2...4).contains(n % 10) && !(12...14).contains(n % 100) ? few : many
}

/// "1155 songs".
func songCount(_ n: Int) -> String {
    plural(n, one: T("{0} пісня", n), few: T("{0} пісні", n), many: T("{0} пісень", n))
}

/// The label under a streak's number: "days in a row".
func streakLabel(_ n: Int) -> String {
    plural(n, one: T("День поспіль"), few: T("Дні поспіль"), many: T("Днів поспіль"))
}

/// The labels under the profile's numbers.
func minutesLabel(_ n: Int) -> String {
    plural(n, one: T("хвилина"), few: T("хвилини"), many: T("хвилин"))
}

func artistsLabel(_ n: Int) -> String {
    plural(n, one: T("виконавець"), few: T("виконавці"), many: T("виконавців"))
}

/// "2 days in a row with music".
func streakSentence(_ n: Int) -> String {
    plural(n, one: T("{0} день поспіль з музикою", n), few: T("{0} дні поспіль з музикою", n),
           many: T("{0} днів поспіль з музикою", n))
}

/// "47 min" under an hour, "68 h" from there on.
func collectionLength(_ seconds: Double) -> String {
    seconds < 3600 ? T("{0} хв", max(1, Int((seconds / 60).rounded()))) : T("{0} год", Int((seconds / 3600).rounded()))
}

/// The search field of a collection page: in the flow under the header.
struct CollectionSearchField: View {
    @Binding var text: String
    /// Under the navigation bar it lies on the bar's own material and has no glass of its own.
    var pinned = false

    var body: some View {
        if pinned {
            field.background(Color.primary.opacity(0.10), in: Capsule())
        } else {
            field.phoneGlass(radius: PD.action / 2, backing: true)
        }
    }

    private var field: some View {
        HStack(spacing: PD.tight) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(T("Пісня, виконавець або альбом"), text: $text)
                .submitLabel(.search)
                .autocorrectionDisabled()
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: PD.hit, height: PD.hit)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(T("Очистити"))
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.leading, PD.gap)
        .frame(minHeight: PD.action)
    }
}

extension View {
    /// Once the field in the header has scrolled away, the same one stays under the navigation bar (F18.2).
    func pinnedSearch(_ text: Binding<String>, shown: Bool) -> some View {
        overlay(alignment: .top) {
            if shown {
                CollectionSearchField(text: text, pinned: true)
                    .padding(.horizontal, PD.margin).padding(.vertical, PD.tight / 2)
                    // Rows pass under the field (F21). The same blur as the bar above: clear glass here, with
                    // the field's glass on top, let the rows be read and bent them (IMG_1042).
                    .background(.regularMaterial)
                    .transition(.phoneFade)
            }
        }
        .animation(PM.quick, value: shown)
    }

    /// The iPad keeps the system search field.
    @ViewBuilder func padSearch(_ text: Binding<String>) -> some View {
        if UIDevice.current.userInterfaceIdiom == .phone { self }
        else {
            searchable(text: text, placement: .navigationBarDrawer(displayMode: .always),
                       prompt: T("Пісня, виконавець або альбом"))
        }
    }
}
