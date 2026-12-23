import SwiftUI

/// Which stream quality to ask for: its own choice for Wi‑Fi, for mobile data and for downloads. All three start
/// from the single choice of earlier versions.
enum StreamQuality {
    static let wifiKey = "phone.quality.wifi"
    static let cellKey = "phone.quality.cell"
    static let downloadKey = "phone.quality.download"
    static let saverKey = "phone.dataSaver"

    static func value(_ key: String, defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: key) ?? defaults.string(forKey: "phone.quality") ?? "auto"
    }

    /// «Економити мобільні дані» acts only while the network costs money (mobile or a hotspot).
    static func saving(expensive: Bool, defaults: UserDefaults = .standard) -> Bool {
        expensive && defaults.bool(forKey: saverKey)
    }

    static var saving: Bool { saving(expensive: PhoneResources.shared.expensiveNetwork) }

    static func playback(expensive: Bool, defaults: UserDefaults = .standard) -> String {
        if saving(expensive: expensive, defaults: defaults) { return "low" }
        return value(expensive ? cellKey : wifiKey, defaults: defaults)
    }

    static func download(expensive: Bool, defaults: UserDefaults = .standard) -> String {
        saving(expensive: expensive, defaults: defaults) ? "low" : value(downloadKey, defaults: defaults)
    }

    /// Covers are asked for at this width at most while saving.
    static func coverSide(_ size: Int, saving: Bool) -> Int { saving ? min(size, 300) : size }
}

/// «Приватний сеанс»: nothing listened to is written to history, statistics or taste until it ends.
/// The stored number is 0 (off), −1 (until switched off) or the moment it ends.
enum PrivateSession {
    static let key = "phone.privateUntil"

    static func active(_ until: Double, now: Date = Date()) -> Bool { until < 0 || until > now.timeIntervalSince1970 }

    static func isOn(_ defaults: UserDefaults = .standard, now: Date = Date()) -> Bool {
        active(defaults.double(forKey: key), now: now)
    }

    /// Seconds until a timed session ends; nil when it is off or lasts until switched off.
    static func remaining(_ until: Double, now: Date = Date()) -> TimeInterval? {
        until > 0 ? max(0, until - now.timeIntervalSince1970) : nil
    }

    /// The stored number for a choice: 0 off, −1 until switched off, otherwise a length in seconds.
    static func until(choice: Int, now: Date = Date()) -> Double {
        choice > 0 ? now.timeIntervalSince1970 + Double(choice) : Double(min(choice, 0))
    }
}

/// Switches a timed private session off when its time comes, so the eye and the choice never outlive it.
private struct PrivateSessionExpiry: ViewModifier {
    @AppStorage(PrivateSession.key) private var until = 0.0
    func body(content: Content) -> some View {
        content.task(id: until) {
            guard let wait = PrivateSession.remaining(until) else { return }
            try? await Task.sleep(nanoseconds: UInt64(wait * 1e9))
            if !Task.isCancelled, !PrivateSession.active(until) { until = 0 }
        }
    }
}

extension View {
    func expiresPrivateSession() -> some View { modifier(PrivateSessionExpiry()) }
}

/// «Тактильний відгук»: the app's own taps. The system's switches keep theirs.
enum Haptics {
    static let key = "phone.haptics"
    static func on(_ defaults: UserDefaults = .standard) -> Bool { defaults.object(forKey: key) as? Bool ?? true }
    static var on: Bool { on() }

    @MainActor static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        if on { UIImpactFeedbackGenerator(style: style).impactOccurred() }
    }
}

/// The open-source code inside the app, with the notices its licences ask to keep.
struct OpenSourceLicense: Identifiable {
    let id: String
    let license: String
    let notice: String

    private static let mit = """
        Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated \
        documentation files (the "Software"), to deal in the Software without restriction, including without \
        limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the \
        Software, and to permit persons to whom the Software is furnished to do so, subject to the following \
        conditions: The above copyright notice and this permission notice shall be included in all copies or \
        substantial portions of the Software. THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, \
        EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A \
        PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR \
        ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, \
        OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
        """

    static let all = [
        OpenSourceLicense(id: "yt-dlp/ejs", license: "Unlicense",
                          notice: "This is free and unencumbered software released into the public domain."),
        OpenSourceLicense(id: "astring 1.9.0", license: "MIT",
                          notice: "Copyright (c) 2015, David Bonnet <david@bonnet.cc>\n\n" + mit),
        OpenSourceLicense(id: "meriyah 7.4.2", license: "ISC", notice: """
            Copyright (c) 2019 and later, KFlash and others.

            Permission to use, copy, modify, and/or distribute this software for any purpose with or without fee is \
            hereby granted, provided that the above copyright notice and this permission notice appear in all copies. \
            THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES WITH REGARD TO THIS SOFTWARE \
            INCLUDING ALL IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE \
            FOR ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES WHATSOEVER RESULTING FROM \
            LOSS OF USE, DATA OR PROFITS, WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, \
            ARISING OUT OF OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
            """),
    ]
}
