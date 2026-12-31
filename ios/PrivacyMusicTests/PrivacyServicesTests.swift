import XCTest
@testable import PrivacyMusic

@MainActor
final class PrivacyServicesTests: XCTestCase {
    /// The simulator reads the checkout it was built from.
    private var repository: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func document() throws -> String {
        try String(contentsOf: repository.appendingPathComponent("docs/IOS_PRIVACY.md"), encoding: .utf8)
    }

    /// Every address written in the code is in the table (C2.3).
    func testEveryHostInTheCodeIsInTheDocument() throws {
        let text = try document()
        let pattern = try NSRegularExpression(pattern: #"https://([a-z0-9-]+(?:\.[a-z0-9-]+)+)"#)
        var hosts = Set<String>()
        for folder in ["ios/PrivacyMusic", "ios/PrivacyMusicWidgets", "ios/Shared"] {
            let root = repository.appendingPathComponent(folder)
            let files = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
            for case let file as URL in files where file.pathExtension == "swift" {
                let source = try String(contentsOf: file, encoding: .utf8)
                for match in pattern.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
                    if let range = Range(match.range(at: 1), in: source) { hosts.insert(String(source[range])) }
                }
            }
        }
        // Only a test of the redirect rules would write another host; the app's own code names these.
        XCTAssertTrue(hosts.contains("music.youtube.com"), "the sources were not read")
        for host in hosts { XCTAssertTrue(text.contains("`" + host + "`"), "not in docs/IOS_PRIVACY.md: " + host) }
    }

    /// The screen and the document name the same places, and Net lets nothing else through.
    func testScreenHostsAreInTheDocumentAndAllowed() throws {
        let text = try document()
        for service in PrivacyService.all {
            for host in service.hosts {
                XCTAssertTrue(text.contains("`" + host + "`"), host)
                let sample = host.replacingOccurrences(of: "*.googleusercontent", with: "lh3.googleusercontent")
                    .replacingOccurrences(of: "*.ggpht", with: "yt3.ggpht")
                    .replacingOccurrences(of: "*.", with: "r1.")
                let path = sample == "api.betterlyrics.org" ? "/getLyrics"
                    : sample == "music.163.com" ? "/api/song/lyric/v1" : "/"
                let url = try XCTUnwrap(URL(string: "https://" + sample + path))
                if sample == "www.youtube-nocookie.com" { continue } // only inside the web player
                XCTAssertTrue([Net.Purpose.catalogue, .player, .media, .artwork, .lyrics, .wordLyrics, .wordModel].contains { Net.allowed(url, for: $0) }, host)
            }
        }
    }

    /// Word-by-word sources: only the three addresses they need, over https, and only for their own purpose.
    func testWordLyricsAddresses() throws {
        func url(_ text: String) throws -> URL { try XCTUnwrap(URL(string: text)) }
        XCTAssertTrue(Net.allowed(try url("https://api.betterlyrics.org/getLyrics?s=a"), for: .wordLyrics))
        XCTAssertTrue(Net.allowed(try url("https://music.163.com/api/song/lyric/v1?id=1"), for: .wordLyrics))
        for no in ["http://api.betterlyrics.org/getLyrics", "https://music.163.com/weapi/x", "https://evil.com/getLyrics"] {
            XCTAssertFalse(Net.allowed(try url(no), for: .wordLyrics), no)
        }
        XCTAssertFalse(Net.allowed(try url("https://api.betterlyrics.org/getLyrics"), for: .lyrics))
    }

    /// No ids, addresses or IPs in a diagnostics report (C2.5).
    func testReportHasNothingThatPointsAtASongOrADevice() throws {
        let log = DiagLog(salt: "s", now: { 0 })
        log.add("error", ["a": "dQw4w9WgXcQ", "b": "UCuAXFkgsw1L7xaCfnd5JJOw", "c": "https://example.com/a",
                          "d": "10.0.0.7", "e": "fe80::1c2d:3e4f", "f": "visionos", "g": "crossfade"])
        let report = log.report(header: ["h"], titles: false)
        for pattern in [#"dQw4w9WgXcQ"#, #"UC[A-Za-z0-9_-]{22}"#, #"https?://"#, #"\b\d{1,3}(\.\d{1,3}){3}\b"#,
                        #"[0-9a-fA-F]{0,4}::[0-9a-fA-F]{1,4}"#] {
            XCTAssertNil(report.range(of: pattern, options: .regularExpression), pattern)
        }
        XCTAssertTrue(report.contains("f=visionos"))
        XCTAssertTrue(report.contains("g=crossfade"))
    }

    func testSharedCookieStoreTakesNothing() {
        let store = HTTPCookieStorage.sharedCookieStorage(forGroupContainerIdentifier: "privacy-test")
        PrivacyMusicApp.refuseSharedCookies(store)
        XCTAssertEqual(store.cookieAcceptPolicy, .never)
    }
}

/// Names that reach `T()` through a variable are in the tables too (I).
@MainActor
final class TranslatedNamesTests: XCTestCase {
    func testSortAndPresetNamesAreTranslated() {
        let english = I18n.table("en")
        let names = PlaylistOrder.allCases.map(\.rawValue) + PlaylistSongOrder.allCases.map(\.rawValue)
            + Equalizer.presets.map { $0.0 }
        for name in names { XCTAssertNotNil(english[name], name) }
    }
}
