import SwiftUI
import XCTest
@testable import PrivacyMusic

/// Frames of the «Share» picture itself: long names, no banner, dark and light.
final class ShareCardFramesTests: XCTestCase {
    @MainActor
    func testShareCardFrames() throws {
        var month = StatsView.Calc()
        month.minutes = 868
        month.streams = 275
        month.streak = 3
        month.artists = [("The Weeknd", 1)]
        month.songs = [(Song(id: "share-0", title: "Am I Wrong", artists: [], duration: 210, thumbnail: nil), 9)]
        var long = month
        long.minutes = 128_540
        long.artists = [("Florence and the Machine with the London Symphony Orchestra", 1)]
        long.songs = [(Song(id: "share-1", title: "The Night We Met (Original Motion Picture Soundtrack Version)",
                            artists: [], duration: 210, thumbnail: nil), 9)]
        let banner = UIGraphicsImageRenderer(size: CGSize(width: 360, height: 120)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 360, height: 120))
        }

        for dark in [true, false] {
            let base = dark ? Color(white: 0.09) : Color(white: 0.96)
            let cards: [(String, ProfileShareCard)] = [
                ("SC-full", card("Heelll-l_", "Developer", base: base, dark: dark, banner: banner, month: month)),
                ("SC-long", card("A very long profile nickname that does not fit", "A long line about the person that goes on and on",
                                 base: base, dark: dark, banner: banner, month: long)),
                ("SC-nobanner", card("Heelll-l_", nil, base: base, dark: dark, banner: nil, month: month)),
            ]
            for (name, view) in cards {
                let renderer = ImageRenderer(content: view)
                renderer.scale = 3
                let image = try XCTUnwrap(renderer.uiImage, name)
                XCTAssertEqual(image.size, CGSize(width: 360, height: 450), name)
                let attachment = XCTAttachment(image: image)
                attachment.name = name + (dark ? "-dark" : "-light")
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }

    private func card(_ name: String, _ bio: String?, base: Color, dark: Bool, banner: UIImage?,
                      month: StatsView.Calc) -> ProfileShareCard {
        ProfileShareCard(name: name, bio: bio, nickColor: .mint, tint: .green, base: base,
                         card: (dark ? Color.white : Color.black).opacity(0.07), dark: dark, banner: banner,
                         avatar: nil, month: month, artistPicture: nil, songPicture: nil)
    }
}
