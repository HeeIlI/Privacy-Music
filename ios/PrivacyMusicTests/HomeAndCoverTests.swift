import XCTest
import UIKit
@testable import PrivacyMusic

final class HomeAndCoverTests: XCTestCase {
    func testThumbnailPrefersStillPictureAndAddsScheme() {
        let picture: [String: Any] = ["thumbnails": [["url": "//lh3.googleusercontent.com/a=w60-h60", "width": 60]]]
        let moving: [String: Any] = ["thumbnails": [["url": "https://example.com/moving.webp", "width": 900]]]
        let found = YTParser.thumbnail(["musicAnimatedThumbnailRenderer": moving, "musicThumbnailRenderer": picture])
        XCTAssertEqual(found, "https://lh3.googleusercontent.com/a=w60-h60")
        XCTAssertEqual(YTParser.thumbnail(["musicAnimatedThumbnailRenderer": moving]), "https://example.com/moving.webp")
    }

    func testVideoPreviewTriesWidescreenFirst() {
        let url = "https://i.ytimg.com/vi/abc123/hqdefault.jpg"
        let list = YTParser.videoThumbnails(url)
        XCTAssertEqual(list.first, "https://i.ytimg.com/vi/abc123/hq720.jpg")
        XCTAssertEqual(list.last, url)
        XCTAssertEqual(YTParser.videoThumbnails("https://lh3.googleusercontent.com/a"), ["https://lh3.googleusercontent.com/a"])
    }

    private func picture(_ size: CGSize, background: UIColor, content: CGRect) throws -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            background.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            // Stripes: content that is not flat.
            for x in stride(from: content.minX, to: content.maxX, by: 40) {
                (Int((x - content.minX) / 40) % 2 == 0 ? UIColor.red : UIColor.blue).setFill()
                context.fill(CGRect(x: x, y: content.minY, width: min(40, content.maxX - x), height: content.height))
            }
        }
        return try XCTUnwrap(image.cgImage)
    }

    func testWhiteSidesAreCutAndFramesAreNot() throws {
        let size = CGSize(width: 640, height: 640)
        let sides = try picture(size, background: .white, content: CGRect(x: 80, y: 0, width: 480, height: 640))
        let cut = try XCTUnwrap(EdgeTrim.trimmed(sides))
        XCTAssertEqual(Double(cut.width), 480, accuracy: 24)
        XCTAssertEqual(cut.height, 640)
        let framed = try picture(size, background: .white, content: CGRect(x: 80, y: 80, width: 480, height: 480))
        XCTAssertNil(EdgeTrim.trimmed(framed))
        let oneSide = try picture(size, background: .black, content: CGRect(x: 160, y: 0, width: 480, height: 640))
        XCTAssertNil(EdgeTrim.trimmed(oneSide))
    }

    func testAClipFrameLosesTheStripOnOneSide() throws {
        let frame = try picture(CGSize(width: 640, height: 360), background: .black,
                                content: CGRect(x: 0, y: 0, width: 640, height: 300))
        XCTAssertEqual(Double(EdgeTrim.withoutBlackStrips(frame).height), 300, accuracy: 12)
        let whole = try picture(CGSize(width: 640, height: 360), background: .black,
                                content: CGRect(x: 0, y: 0, width: 640, height: 360))
        XCTAssertEqual(EdgeTrim.withoutBlackStrips(whole).height, 360)
    }

    @MainActor
    func testHiddenCardsSurviveReloadAndOldChoicesDecode() throws {
        let suite = "cards-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Data(#"{"artists":[],"pins":[],"hidden":[]}"#.utf8), forKey: "phone.taste.test")
        let taste = PhoneTaste(defaults: defaults, currentProfile: { "test" })
        XCTAssertTrue(taste.hiddenCards.isEmpty)
        taste.hideItem("a:one", title: "One")
        taste.reload()
        XCTAssertEqual(taste.hiddenCards.map(\.id), ["a:one"])
        taste.restoreItem("a:one")
        XCTAssertTrue(taste.hiddenCards.isEmpty)
    }

    func testWarmupHonoursWindowAndSkipsDuplicates() {
        XCTAssertEqual(CoverWarmup.unique(["a", nil, "a", "b", "c"], limit: 3), ["a", "b"])
        XCTAssertTrue(CoverWarmup.unique(["a"], limit: 0).isEmpty)
    }

    func testSuggestionIdentityAcrossSections() {
        func section(_ q: String) -> JSONObj {
            let endpoint: JSONObj = ["searchEndpoint": ["query": q]]
            let item: JSONObj = ["searchSuggestionRenderer": ["navigationEndpoint": endpoint]]
            return ["searchSuggestionsSectionRenderer": ["contents": [item]]]
        }
        let data: JSONObj = ["contents": [section("a"), section("b"), section("a")]]
        XCTAssertEqual(YTParser.suggestions(data), ["a", "b"])
    }
}
