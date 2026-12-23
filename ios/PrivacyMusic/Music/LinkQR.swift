import CryptoKit
import Foundation

/// What the computer's pairing screen shows: `pm1://pair?h=<address>&p=47719&k=<SHA-256 of its key>&t=<token>`.
/// The token works once and for five minutes; the fingerprint is how the iPhone knows it reached that computer.
struct LinkQR: Equatable, Sendable {
    let host: String
    let fingerprint: Data
    /// base64url, proven to the computer inside the encrypted channel.
    let token: String

    init?(_ text: String) {
        guard let url = URLComponents(string: text), url.scheme == "pm1", url.host == "pair" else { return nil }
        var values: [String: String] = [:]
        for item in url.queryItems ?? [] { values[item.name] = item.value }
        guard let host = values["h"], Self.isLocal(host), values["p"] == String(LinkScan.port),
              let fingerprint = values["k"].flatMap(Self.decode), fingerprint.count == 32,
              let token = values["t"], Self.decode(token)?.count == 16 else { return nil }
        self.host = host
        self.fingerprint = fingerprint
        self.token = token
    }

    /// Is this static public key (SEC1) the one on the screen?
    func matches(spk: Data) -> Bool { Data(SHA256.hash(data: spk)) == fingerprint }

    /// Only an address of a home network: a code must never send the iPhone out to the internet.
    static func isLocal(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).compactMap { UInt8($0) }
        guard parts.count == 4, host.split(separator: ".", omittingEmptySubsequences: false).count == 4 else { return false }
        switch (parts[0], parts[1]) {
        case (10, _), (192, 168), (169, 254), (172, 16...31): return true
        default: return false
        }
    }

    static func decode(_ base64url: String) -> Data? {
        var text = base64url.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while text.count % 4 != 0 { text += "=" }
        return Data(base64Encoded: text)
    }
}
