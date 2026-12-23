import CryptoKit
import XCTest
@testable import PrivacyMusic

final class LinkQRTests: XCTestCase {
    private let spk = Data(repeating: 4, count: 65)
    private var k: String { url(Data(SHA256.hash(data: spk))) }
    private let t = "-_v7-_v7-_v7-_v7-_v7-w" // 16 × 0xfb, as the computer writes it

    private func url(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private func code(h: String = "192.168.1.5", p: String = "47719", k: String? = nil, t: String? = nil) -> LinkQR? {
        LinkQR("pm1://pair?h=\(h)&p=\(p)&k=\(k ?? self.k)&t=\(t ?? self.t)")
    }

    func testReadsTheComputersCode() throws {
        let qr = try XCTUnwrap(code())
        XCTAssertEqual(qr.host, "192.168.1.5")
        XCTAssertEqual(qr.token, t)
        XCTAssertEqual(LinkQR.decode(qr.token), Data(repeating: 0xfb, count: 16))
    }

    func testFingerprintMustMatchTheKey() throws {
        let qr = try XCTUnwrap(code())
        XCTAssertTrue(qr.matches(spk: spk))
        XCTAssertFalse(qr.matches(spk: Data(repeating: 5, count: 65)))
    }

    func testRejectsForeignAndBrokenCodes() {
        XCTAssertNil(LinkQR("https://example.com"))
        XCTAssertNil(LinkQR("pm1://other?h=192.168.1.5&p=47719&k=\(k)&t=\(t)"))
        XCTAssertNil(code(p: "80"))
        XCTAssertNil(code(k: "abc"))
        XCTAssertNil(code(t: "abc"))
        // Nothing outside the home network, and no names that could resolve anywhere.
        for host in ["8.8.8.8", "172.32.0.1", "example.com", "192.168.1", "192.168.1.5.1", "192.168..5"] {
            XCTAssertNil(code(h: host), host)
        }
        for host in ["10.0.0.2", "172.16.4.4", "169.254.1.1"] { XCTAssertNotNil(code(h: host), host) }
    }
}
