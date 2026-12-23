import SwiftUI
import XCTest
@testable import PrivacyMusic

/// Frames of IC and PF for comparing with the mock-up (PF-full, TL-*, IC-*): dark «Сапфір» and light «Перли».
final class BondFramesTests: XCTestCase {
    @MainActor
    func testProfileRingAndIconFrames() async throws {
        let defaults = UserDefaults.standard
        let seenKey = "phone.bonds.seen." + ProfileStore.shared.active
        let keys = ["phone.themeID", "phone.themeAuto", SettingsIconStyle.key, seenKey]
        let original = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, original) { defaults.set(value, forKey: key) } }
        defaults.set(false, forKey: "phone.themeAuto")

        let picture = "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg"
        _ = await ImageCache.shared.load(picture)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let music = MusicLibrary(directory: directory)
        // 64, 52, 12 and 4 hours: two rings, two rings, one ring, none.
        for (index, artist) in [("Mira Vale", 64), ("Northbound", 52), ("Ada Rose", 12), ("Hollow Pines", 4)].enumerated() {
            let song = Song(id: "bond-\(index)", title: "Low Tide", artists: [NameRef(name: artist.0, id: nil)],
                            duration: 210, thumbnail: picture)
            let token = try XCTUnwrap(music.startPlay(song))
            music.updatePlay(token, ms: Int64(artist.1) * 3_600_000, final: false)
        }
        // Every ring seen already: no moment may cover the profile in its own frame.
        defaults.set(["mira vale": 3, "northbound": 3, "ada rose": 3], forKey: seenKey)
        await ArtistBondStore.shared.refresh(music)
        let bond = try XCTUnwrap(ArtistBondStore.shared.bond("Mira Vale"))
        XCTAssertEqual(bond.ring, .devoted)
        let artist = TasteArtist(name: "Mira Vale", thumbnail: picture)
        let player = try XCTUnwrap(PlayerController.shared)
        let library = LibraryStore()

        let frames: [(String, AnyView, CGFloat)] = [
            ("PF-full", AnyView(NavigationStack { AccountView() }), 2240),
            ("PF-months", AnyView(NavigationStack { MonthlyTopView() }), 852),
            ("TL-capsule", AnyView(ArtistBondLine(artist: artist, subtitle: "4,2 млн слухачів на місяць")
                .padding().frame(maxWidth: .infinity, maxHeight: .infinity).background { PhoneBackdrop() }), 300),
            ("TL-sheet", AnyView(BondSheet(artist: artist, bond: bond).background { PhoneBackdrop() }), 600),
            ("TL-card", AnyView(BondShareSheet(artist: artist, bond: bond)), 852),
            ("TL-moment", AnyView(BondMomentView(artist: artist, bond: bond)), 852),
            ("IC-switch", AnyView(NavigationStack { CustomizeView() }), 852),
        ]
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)

        func shoot(_ name: String, _ screen: AnyView, height: CGFloat, dark: Bool, size: DynamicTypeSize) async throws {
            defaults.set(dark ? "sapfir" : "perly", forKey: "phone.themeID")
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 393, height: height)
            let root = UIHostingController(rootView: screen.dynamicTypeSize(size).environmentObject(player)
                .environmentObject(library).environmentObject(music).environmentObject(Downloads.shared)
                .environmentObject(Link.shared))
            window.overrideUserInterfaceStyle = dark ? .dark : .light
            window.rootViewController = root
            window.isHidden = false
            defer { window.isHidden = true }
            try await Task.sleep(nanoseconds: 1_800_000_000)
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

        for (name, screen, height) in frames {
            for dark in [true, false] {
                // The simulator is slow and the CI job has a time limit: xLarge once per screen, in the light theme.
                for size in dark ? [DynamicTypeSize.large] : [.large, .xLarge] {
                    try await shoot(name, screen, height: height, dark: dark, size: size)
                }
            }
        }
        for set in ["vivid", "glass"] {
            defaults.set(set, forKey: SettingsIconStyle.key)
            for dark in [true, false] {
                try await shoot("IC-" + set, AnyView(NavigationStack { SettingsView() }), height: 1060, dark: dark,
                                size: .large)
            }
        }
    }
}
