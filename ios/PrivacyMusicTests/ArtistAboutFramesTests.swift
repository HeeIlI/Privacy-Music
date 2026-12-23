import SwiftUI
import XCTest
@testable import PrivacyMusic

/// Frames of AB for comparing with the mock-up: the card on the page and the whole text, dark and light.
final class ArtistAboutFramesTests: XCTestCase {
    @MainActor
    func testArtistAboutFrames() async throws {
        let defaults = UserDefaults.standard
        let keys = ["phone.themeID", "phone.themeAuto"]
        let original = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, original) { defaults.set(value, forKey: key) } }
        defaults.set(false, forKey: "phone.themeAuto")

        let picture = "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg"
        let file = await ImageCache.shared.load(picture)
        let photo = await CoverMemory.picture(picture, local: try XCTUnwrap(file), side: nil)
        let text = "Олег Шкарпета, відомий під сценічним іменем Шугар, — це український співак, автор пісень та блогер. "
            + "Він став культовою фігурою на українській музичній сцені. Його стиль — це сатира, яка з’єднує гумор і "
            + "серйозність. Шугар не боїться торкатися болючих тем. Вони легко сприймаються, але несуть послання.\n"
            + "Концерти тут https://shugar-concert.mssg.me/"
        var header = PageHeader(title: "Шугар", thumbnail: picture, kind: .artist)
        header.subtitle = "215 тис. підписників"
        header.secondSubtitle = "4,2 млн слухачів на місяць"
        header.description = text
        var bare = header
        bare.thumbnail = nil
        var links = header
        links.description = "https://a.example/tour\nhttps://b.example\nhttps://c.example/shop"
        let about = ArtistAboutText.parse(text, language: "uk")
        let long = ArtistAboutText.parse(String(repeating: "Це довге речення про музику та її виконавця. ", count: 70),
                                         language: "uk")

        func section(_ header: PageHeader) -> AnyView {
            AnyView(ScrollView { ArtistAboutSection(header: header, localRank: 87) }.background { PhoneBackdrop() })
        }
        func sheet(_ about: ArtistAbout) -> AnyView {
            AnyView(ArtistAboutSheet(header: header, about: about, localRank: 87, photo: photo)
                .background { PhoneBackdrop() })
        }
        let both: [(String, AnyView, CGFloat)] = [("AB-card", section(header), 640), ("AB-window", sheet(about), 852),
                                                  ("AB-window-end", sheet(about), 1500)]
        let once: [(String, AnyView, CGFloat)] = [("AB-nophoto", section(bare), 400), ("AB-longtext", sheet(long), 1900),
                                                  ("AB-links", section(links), 400)]
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)

        func shoot(_ name: String, _ screen: AnyView, height: CGFloat, dark: Bool, size: DynamicTypeSize) async throws {
            defaults.set(dark ? "sapfir" : "perly", forKey: "phone.themeID")
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 393, height: height)
            let root = UIHostingController(rootView: screen.dynamicTypeSize(size))
            window.overrideUserInterfaceStyle = dark ? .dark : .light
            window.rootViewController = root
            window.isHidden = false
            defer { window.isHidden = true }
            try await Task.sleep(nanoseconds: 1_200_000_000)
            root.view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(bounds: root.view.bounds).image { _ in
                root.view.drawHierarchy(in: root.view.bounds, afterScreenUpdates: true)
            }
            XCTAssertGreaterThan(image.pngData()?.count ?? 0, 5000, name)
            let attachment = XCTAttachment(image: image)
            attachment.name = name + (dark ? "-dark" : "-light") + (size == .large ? "" : "-xl")
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        for (name, screen, height) in both {
            for dark in [true, false] {
                for size in [DynamicTypeSize.large, .xLarge] {
                    try await shoot(name, screen, height: height, dark: dark, size: size)
                }
            }
        }
        for (name, screen, height) in once {
            try await shoot(name, screen, height: height, dark: true, size: .large)
        }
    }
}
