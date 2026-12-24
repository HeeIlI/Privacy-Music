import SwiftUI
import UIKit

/// «Про виконавця» at the end of an artist's page: one large photo card that opens the whole text (AB).
struct ArtistAboutSection: View {
    let header: PageHeader
    let localRank: Int?
    /// A picture that is already in hand (tests); otherwise the header's own is loaded.
    var ready: UIImage? = nil
    var palette = PhonePalette()
    @Environment(\.dynamicTypeSize) private var type
    @State private var photo: UIImage?
    @State private var missing = false
    @State private var open = false

    /// The page's body runs on every scroll step; the text is taken apart once.
    @MainActor private static var memo: (key: String, about: ArtistAbout)?

    @MainActor private var about: ArtistAbout {
        let text = header.description ?? "", key = I18n.current + "\n" + text
        if let memo = Self.memo, memo.key == key { return memo.about }
        let about = ArtistAboutText.parse(text, language: I18n.current)
        Self.memo = (key, about)
        return about
    }

    /// A picture already decoded is there in the first frame, without a dark card before it.
    private var shown: UIImage? { ready ?? photo ?? url.flatMap { CoverMemory.hit($0) } }

    private var url: String? { YTParser.resize(header.thumbnail, 1000) }

    var body: some View {
        let about = self.about
        if !about.isEmpty || !about.links.isEmpty || !header.subtitle.isEmpty || localRank != nil {
            VStack(alignment: .leading, spacing: 14) {
                Text(T("Про виконавця")).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                if about.isEmpty {
                    VStack(alignment: .leading, spacing: PD.tight) {
                        ArtistAboutFacts(header: header, localRank: localRank)
                        ArtistAboutLinks(links: about.links)
                    }
                } else {
                    Button { open = true } label: {
                        if missing && shown == nil { plain(about) } else { card(about) }
                    }
                    .buttonStyle(ArtistAboutPress())
                    .accessibilityLabel(T("Про виконавця"))
                    .accessibilityHint(T("Відкрити повний текст"))
                    .accessibilityIdentifier("artist.about")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, PD.margin)
            .task(id: url) { await load() }
            .sheet(isPresented: $open) {
                ArtistAboutSheet(header: header, about: about, localRank: localRank, photo: shown)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                    .phoneSheet()
            }
        }
    }

    private func preview(_ about: ArtistAbout) -> String { ([about.lead] + about.paragraphs).joined(separator: " ") }

    private func card(_ about: ArtistAbout) -> some View {
        let ink = Color(red: 8 / 255, green: 10 / 255, blue: 16 / 255)
        return VStack(alignment: .leading, spacing: 6) {
            if !header.secondSubtitle.isEmpty {
                Text(verbatim: header.secondSubtitle).font(.subheadline.weight(.bold))
            }
            Text(verbatim: preview(about)).font(.subheadline).opacity(0.82).lineLimit(3)
        }
        .multilineTextAlignment(.leading)
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.bottom, 16)
        // With large text the card grows, so the words stay below the face.
        .padding(.top, type >= .xLarge ? 200 : 0)
        .frame(maxWidth: .infinity, minHeight: 360, alignment: .bottomLeading)
        .background {
            ZStack {
                ink
                if let photo = shown {
                    Color.clear.overlay(alignment: .top) { Image(uiImage: photo).resizable().scaledToFill() }.clipped()
                }
                LinearGradient(stops: [.init(color: ink.opacity(0), location: 0.3),
                                       .init(color: ink.opacity(0.55), location: 0.55),
                                       .init(color: ink.opacity(0.94), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    /// No photo: the same words straight on the page, without an empty frame.
    private func plain(_ about: ArtistAbout) -> some View {
        VStack(alignment: .leading, spacing: PD.tight) {
            if !header.secondSubtitle.isEmpty {
                Text(verbatim: header.secondSubtitle).font(.subheadline.weight(.bold))
            }
            Text(verbatim: preview(about)).font(.body).opacity(0.82).lineLimit(3)
            Text(T("Далі")).font(.subheadline.weight(.semibold))
        }
        .multilineTextAlignment(.leading)
        .foregroundStyle(Color.primary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    @MainActor private func load() async {
        guard ready == nil else { return }
        guard let url else { missing = true; return }
        let late = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !Task.isCancelled { missing = true }
        }
        defer { late.cancel() }
        if let file = await ImageCache.shared.load(url),
           let image = await CoverMemory.picture(url, local: file, side: nil) {
            photo = image
            missing = false
        } else if !Task.isCancelled {
            missing = true
        }
    }
}

private struct ArtistAboutPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(PM.quick, value: configuration.isPressed)
    }
}

/// Listeners, subscribers and the person's own rank, in one quiet line.
private struct ArtistAboutFacts: View {
    let header: PageHeader
    let localRank: Int?
    var palette = PhonePalette()

    var body: some View {
        let facts = [header.secondSubtitle, header.subtitle,
                     localRank.map { T("№{0} у вашому топі за 4 тижні", $0) } ?? ""].filter { !$0.isEmpty }
        if !facts.isEmpty {
            Text(verbatim: facts.joined(separator: " · ")).font(.footnote).foregroundStyle(palette.secondaryText)
        }
    }
}

private struct ArtistAboutLinks: View {
    let links: [ArtistAbout.Link]
    var palette = PhonePalette()
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(links, id: \.url) { link in
                Button { openURL(link.url) } label: {
                    row(link)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: PD.hit, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button { UIPasteboard.general.url = link.url } label: {
                        Label(T("Скопіювати адресу"), systemImage: "doc.on.doc")
                    }
                }
            }
        }
    }

    /// The address's host is on the row, so it is seen before the tap.
    private func row(_ link: ArtistAbout.Link) -> Text {
        let host = link.host.hasPrefix("www.") ? String(link.host.dropFirst(4)) : link.host
        let name = Text(verbatim: link.label).underline().foregroundColor(.primary)
        let address = Text(verbatim: link.label == host ? "" : " · " + host).foregroundColor(palette.secondaryText)
        let arrow = Text(Image(systemName: "arrow.up.right")).font(.system(size: 11))
            .foregroundColor(palette.secondaryText)
        return name + address + Text(verbatim: " ") + arrow
    }
}

/// The whole text, set like an article under the artist's photo.
struct ArtistAboutSheet: View {
    let header: PageHeader
    let about: ArtistAbout
    let localRank: Int?
    let photo: UIImage?
    var palette = PhonePalette()
    @Environment(\.dismiss) private var dismiss
    @State private var width: CGFloat = 393

    /// White on the photo reads only in a dark theme; a light one puts the name under it.
    private var nameOnPhoto: Bool { photo != nil && palette.dark }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let photo { picture(photo) }
                if !nameOnPhoto {
                    name.foregroundStyle(Color.primary).padding(.horizontal, 24)
                        .padding(.top, photo == nil ? 64 : PD.tight)
                }
                ArtistAboutFacts(header: header, localRank: localRank).padding(.horizontal, 24).padding(.top, 10)
                VStack(alignment: .leading, spacing: 18) {
                    Text(verbatim: about.lead).font(.title3).lineSpacing(6).textSelection(.enabled)
                    ForEach(Array(about.paragraphs.enumerated()), id: \.offset) { _, text in
                        Text(verbatim: text).font(.body).opacity(0.78).lineSpacing(8).textSelection(.enabled)
                    }
                }
                .foregroundStyle(Color.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.top, 22)
                if !about.links.isEmpty {
                    Rectangle().fill(palette.hairline).frame(height: 0.5)
                        .padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 6)
                    ArtistAboutLinks(links: about.links).padding(.horizontal, 24)
                }
            }
            .padding(.bottom, PD.section)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .overlay(alignment: .topTrailing) {
            // The whole 34-pt circle is the button, not only the cross.
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.body.weight(.semibold)).foregroundStyle(Color.primary)
                    .frame(width: 34, height: 34).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(T("Закрити"))
            .phoneGlass(radius: 17)
            .padding(14)
        }
    }

    private var name: some View {
        Text(verbatim: header.title).font(.largeTitle.weight(.heavy))
            .lineLimit(2).minimumScaleFactor(0.75)
            .accessibilityAddTraits(.isHeader)
    }

    private func picture(_ photo: UIImage) -> some View {
        Color.clear
            .frame(height: min(width, 400))
            .overlay(alignment: .top) { Image(uiImage: photo).resizable().scaledToFill() }
            .clipped()
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.3), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay(alignment: .top) {
                LinearGradient(colors: [.black.opacity(0.15), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 80)
            }
            .accessibilityHidden(true)
            .overlay(alignment: .bottomLeading) {
                if nameOnPhoto { name.foregroundStyle(.white).padding(.horizontal, 24) }
            }
    }
}
