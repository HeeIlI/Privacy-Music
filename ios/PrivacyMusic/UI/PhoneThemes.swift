import SwiftUI

/// One soft light on the backdrop: an ellipse around a point, both in shares of the screen.
struct PhoneGlow: Equatable {
    var color: UInt32
    var alpha: Double
    let x: Double
    let y: Double
    let rx: Double
    let ry: Double

    init(_ color: UInt32, _ alpha: Double, x: Double, y: Double, rx: Double, ry: Double) {
        self.color = color
        self.alpha = alpha
        self.x = x
        self.y = y
        self.rx = rx
        self.ry = ry
    }
}

/// The themes of F12 (v3): ten dark and ten light. To drop one, delete its entry: nothing else names it.
struct PhoneTheme: Identifiable, Equatable {
    let id: String
    let dark: Bool
    var bg: UInt32
    var glows: [PhoneGlow]
    var glass: UInt32
    var glassAlpha: Double
    var text: UInt32
    var sub: UInt32
    var accent: UInt32
    var onAccent: UInt32

    var name: String {
        switch id {
        case "shovk": return T("Графітовий шовк")
        case "sapfir": return T("Сапфір")
        case "smarahd": return T("Смарагд")
        case "bordo": return T("Бордо")
        case "burshtyn": return T("Бурштин")
        case "ametyst": return T("Аметист")
        case "okean": return T("Океан")
        case "mokko": return T("Мокко")
        case "moh": return T("Мох")
        case "orkhideia": return T("Орхідея")
        case "perly": return T("Перли")
        case "lon": return T("Льон")
        case "lavanda": return T("Лаванда")
        case "miata": return T("М'ята")
        case "pudra": return T("Пудра")
        case "nebo": return T("Небо")
        case "persyk": return T("Персик")
        case "vanil": return T("Ваніль")
        case "khmara": return T("Хмара")
        case "khvylia": return T("Хвиля")
        default: return id
        }
    }

    static let all: [PhoneTheme] = [
        PhoneTheme(id: "shovk", dark: true, bg: 0x1A1B1F,
                   glows: [PhoneGlow(0xFFFFFF, 0.08, x: 0.5, y: -0.08, rx: 1.2, ry: 0.4),
                           PhoneGlow(0x9AA3B5, 0.08, x: 1, y: 1, rx: 0.9, ry: 0.4)],
                   glass: 0xFFFFFF, glassAlpha: 0.08, text: 0xF5F4F1, sub: 0xADABA6, accent: 0xE6E3DC, onAccent: 0x1C1B18),
        PhoneTheme(id: "sapfir", dark: true, bg: 0x131A28,
                   glows: [PhoneGlow(0x3E64B0, 0.34, x: 0.2, y: -0.08, rx: 1.1, ry: 0.45),
                           PhoneGlow(0x6D7FC9, 0.14, x: 1, y: 1, rx: 0.9, ry: 0.4)],
                   glass: 0xAAC3FF, glassAlpha: 0.09, text: 0xF1F5FF, sub: 0xA9B6CE, accent: 0x9DB8FF, onAccent: 0x0C1530),
        PhoneTheme(id: "smarahd", dark: true, bg: 0x0F1C17,
                   glows: [PhoneGlow(0x2E8A68, 0.32, x: 0.5, y: -0.1, rx: 1.2, ry: 0.45),
                           PhoneGlow(0xC9A24A, 0.12, x: 1, y: 1, rx: 0.8, ry: 0.4)],
                   glass: 0xBEFFDC, glassAlpha: 0.08, text: 0xF1F8F4, sub: 0xA3BCB0, accent: 0xE3C27A, onAccent: 0x1E1604),
        PhoneTheme(id: "bordo", dark: true, bg: 0x1E1115,
                   glows: [PhoneGlow(0x9A2C42, 0.4, x: 0.5, y: -0.1, rx: 1.2, ry: 0.48),
                           PhoneGlow(0xE27D8E, 0.1, x: 0, y: 1, rx: 0.9, ry: 0.4)],
                   glass: 0xFFC8CD, glassAlpha: 0.08, text: 0xFFF3F4, sub: 0xC4A3A8, accent: 0xF0BFB4, onAccent: 0x2A0D12),
        PhoneTheme(id: "burshtyn", dark: true, bg: 0x1E150E,
                   glows: [PhoneGlow(0xC96A28, 0.34, x: 0.3, y: -0.08, rx: 1.1, ry: 0.45),
                           PhoneGlow(0x8E3A52, 0.14, x: 1, y: 0.95, rx: 0.9, ry: 0.4)],
                   glass: 0xFFD7B4, glassAlpha: 0.08, text: 0xFFF7EF, sub: 0xC8B4A3, accent: 0xF4AE7C, onAccent: 0x2A1305),
        PhoneTheme(id: "ametyst", dark: true, bg: 0x191325,
                   glows: [PhoneGlow(0x6E52B0, 0.34, x: 0.5, y: -0.1, rx: 1.2, ry: 0.45),
                           PhoneGlow(0xB07FD0, 0.1, x: 1, y: 1, rx: 0.9, ry: 0.4)],
                   glass: 0xD2BEFF, glassAlpha: 0.09, text: 0xF6F2FF, sub: 0xB3A9C9, accent: 0xCBB8FF, onAccent: 0x1A0F36),
        PhoneTheme(id: "okean", dark: true, bg: 0x0E1C1F,
                   glows: [PhoneGlow(0x2B8A8F, 0.32, x: 0.2, y: -0.08, rx: 1.1, ry: 0.45),
                           PhoneGlow(0x3C6E9E, 0.14, x: 1, y: 1, rx: 0.9, ry: 0.4)],
                   glass: 0xAAF0EB, glassAlpha: 0.08, text: 0xEFFBFA, sub: 0x9FBDBB, accent: 0x8EDCD2, onAccent: 0x052421),
        PhoneTheme(id: "mokko", dark: true, bg: 0x1E1915,
                   glows: [PhoneGlow(0x8F6646, 0.36, x: 0.5, y: -0.1, rx: 1.2, ry: 0.45),
                           PhoneGlow(0xC29A72, 0.12, x: 1, y: 1, rx: 0.9, ry: 0.4)],
                   glass: 0xFFEBD2, glassAlpha: 0.08, text: 0xFAF6F1, sub: 0xC6B9AC, accent: 0xE9D6BF, onAccent: 0x24190F),
        PhoneTheme(id: "moh", dark: true, bg: 0x161B13,
                   glows: [PhoneGlow(0x62803C, 0.28, x: 0.3, y: -0.08, rx: 1.1, ry: 0.45),
                           PhoneGlow(0xA4B07A, 0.1, x: 1, y: 1, rx: 0.9, ry: 0.4)],
                   glass: 0xDCF0C8, glassAlpha: 0.08, text: 0xF4F7EE, sub: 0xADB8A2, accent: 0xC8D79A, onAccent: 0x161E06),
        PhoneTheme(id: "orkhideia", dark: true, bg: 0x1D1220,
                   glows: [PhoneGlow(0xA3417F, 0.32, x: 0.4, y: -0.1, rx: 1.1, ry: 0.45),
                           PhoneGlow(0x6C3F8E, 0.14, x: 1, y: 1, rx: 0.9, ry: 0.4)],
                   glass: 0xFFC8E6, glassAlpha: 0.08, text: 0xFFF2F8, sub: 0xC3A6BB, accent: 0xF2A7CF, onAccent: 0x2E0A1F),
        PhoneTheme(id: "perly", dark: false, bg: 0xF3EFE7,
                   glows: [PhoneGlow(0xE8D3A6, 0.55, x: 0.2, y: -0.08, rx: 1.1, ry: 0.45),
                           PhoneGlow(0xEADCC8, 0.35, x: 1, y: 1, rx: 0.9, ry: 0.4)],
                   glass: 0xFFFFFF, glassAlpha: 0.60, text: 0x17181C, sub: 0x5A5A60, accent: 0x3A3024, onAccent: 0xFFFFFF),
        PhoneTheme(id: "lon", dark: false, bg: 0xEEECE3,
                   glows: [PhoneGlow(0xC2D0B0, 0.55, x: 0.2, y: -0.08, rx: 1.1, ry: 0.45),
                           PhoneGlow(0xE2D2B8, 0.35, x: 1, y: 1, rx: 0.9, ry: 0.4)],
                   glass: 0xFFFFFF, glassAlpha: 0.60, text: 0x1A1C14, sub: 0x585C4E, accent: 0x56632F, onAccent: 0xFFFFFF),
        PhoneTheme(id: "lavanda", dark: false, bg: 0xEEEAF6,
                   glows: [PhoneGlow(0xBBA8F0, 0.5, x: 0.15, y: -0.08, rx: 1.1, ry: 0.45),
                           PhoneGlow(0xE7C8EE, 0.35, x: 1, y: 1, rx: 0.9, ry: 0.4)],
                   glass: 0xFFFFFF, glassAlpha: 0.60, text: 0x16132A, sub: 0x56516C, accent: 0x5843AE, onAccent: 0xFFFFFF),
        PhoneTheme(id: "miata", dark: false, bg: 0xE7F2EC,
                   glows: [PhoneGlow(0xA3DAC2, 0.5, x: 0.2, y: -0.08, rx: 1.1, ry: 0.45),
                           PhoneGlow(0xCDE8D8, 0.35, x: 1, y: 1, rx: 0.9, ry: 0.4)],
                   glass: 0xFFFFFF, glassAlpha: 0.60, text: 0x0F1F18, sub: 0x4C5F55, accent: 0x1D7356, onAccent: 0xFFFFFF),
        PhoneTheme(id: "pudra", dark: false, bg: 0xF6EBED,
                   glows: [PhoneGlow(0xF2B9C7, 0.5, x: 0.2, y: -0.08, rx: 1.1, ry: 0.45),
                           PhoneGlow(0xF2D6C9, 0.35, x: 1, y: 1, rx: 0.9, ry: 0.4)],
                   glass: 0xFFFFFF, glassAlpha: 0.60, text: 0x24131A, sub: 0x69565C, accent: 0xA73D61, onAccent: 0xFFFFFF),
        PhoneTheme(id: "nebo", dark: false, bg: 0xE9EFF8,
                   glows: [PhoneGlow(0xA9C7F2, 0.55, x: 0.2, y: -0.08, rx: 1.1, ry: 0.45),
                           PhoneGlow(0xD2E0F5, 0.35, x: 1, y: 1, rx: 0.9, ry: 0.4)],
                   glass: 0xFFFFFF, glassAlpha: 0.60, text: 0x0F1726, sub: 0x4E5A6E, accent: 0x2C59B0, onAccent: 0xFFFFFF),
        PhoneTheme(id: "persyk", dark: false, bg: 0xF8EDE3,
                   glows: [PhoneGlow(0xF6C29C, 0.55, x: 0.2, y: -0.08, rx: 1.1, ry: 0.45),
                           PhoneGlow(0xF3DDBF, 0.35, x: 1, y: 1, rx: 0.9, ry: 0.4)],
                   glass: 0xFFFFFF, glassAlpha: 0.60, text: 0x24160E, sub: 0x6A5A4F, accent: 0xA9502A, onAccent: 0xFFFFFF),
        PhoneTheme(id: "vanil", dark: false, bg: 0xF6F1E1,
                   glows: [PhoneGlow(0xF0DB93, 0.5, x: 0.2, y: -0.08, rx: 1.1, ry: 0.45),
                           PhoneGlow(0xEDE3C4, 0.35, x: 1, y: 1, rx: 0.9, ry: 0.4)],
                   glass: 0xFFFFFF, glassAlpha: 0.60, text: 0x201B0C, sub: 0x625B45, accent: 0x7E5F0F, onAccent: 0xFFFFFF),
        PhoneTheme(id: "khmara", dark: false, bg: 0xE8ECF2,
                   glows: [PhoneGlow(0xB4C2D8, 0.6, x: 0.2, y: -0.08, rx: 1.1, ry: 0.45),
                           PhoneGlow(0xC9C3E2, 0.35, x: 1, y: 1, rx: 0.9, ry: 0.4)],
                   glass: 0xFFFFFF, glassAlpha: 0.60, text: 0x14171C, sub: 0x555B66, accent: 0x34466A, onAccent: 0xFFFFFF),
        PhoneTheme(id: "khvylia", dark: false, bg: 0xE5F1F3,
                   glows: [PhoneGlow(0x9BD2D8, 0.5, x: 0.2, y: -0.08, rx: 1.1, ry: 0.45),
                           PhoneGlow(0xC7E2EE, 0.35, x: 1, y: 1, rx: 0.9, ry: 0.4)],
                   glass: 0xFFFFFF, glassAlpha: 0.60, text: 0x0D1E21, sub: 0x4A5E62, accent: 0x16707A, onAccent: 0xFFFFFF),
    ]

    static func find(_ id: String) -> PhoneTheme? { all.first { $0.id == id } }
    static var night: PhoneTheme { all.first { $0.dark } ?? all[0] }
    static var day: PhoneTheme { all.first { !$0.dark } ?? all[0] }
}

/// «Насиченість» and «Контраст» (−1…1), the same arithmetic as the approved script, with the readability fix-up.
extension PhoneTheme {
    private static var cache: [String: PhoneTheme] = [:]

    func tuned(saturation s: Double, contrast c: Double) -> PhoneTheme {
        let key = "\(id)|\(Int((s * 10).rounded()))|\(Int((c * 10).rounded()))"
        if let ready = Self.cache[key] { return ready }
        var t = self
        let chroma = max(0.25, 1 + 0.75 * s)
        t.bg = Lab(bg).adjusted(dL: dark ? (c > 0 ? -3 * c : -5 * c) : (c > 0 ? 2 * c : 4 * c), chroma: chroma).rgb
        t.glows = glows.map { glow in
            guard glow.alpha > 0 else { return glow }
            var g = glow
            g.color = Lab(glow.color).adjusted(chroma: chroma).rgb
            g.alpha = ((min(0.7, glow.alpha * (1 + 0.6 * s)) * 1000).rounded()) / 1000
            return g
        }
        let alpha = dark ? glassAlpha + 0.03 * c : min(0.8, glassAlpha + 0.08 * c)
        t.glassAlpha = (alpha * 1000).rounded() / 1000
        if dark {
            t.text = Lab(text).adjusted(dL: c > 0 ? 2 * c : 6 * c).rgb
            t.sub = Lab(sub).adjusted(dL: c > 0 ? 8 * c : 4 * c).rgb
        } else {
            t.text = Lab(text).adjusted(dL: c > 0 ? -4 * c : -10 * c).rgb
            t.sub = Lab(sub).adjusted(dL: c > 0 ? -8 * c : -6 * c).rgb
        }
        t.accent = Lab(accent).adjusted(chroma: 1 + 0.25 * s, maxChroma: 62).rgb
        let step = dark ? 1.5 : -1.5
        // Bounded: black or white is reached long before.
        for _ in 0..<80 where t.worstContrast(t.text) < 4.6 { t.text = Lab(t.text).adjusted(dL: step).rgb }
        for _ in 0..<80 where t.worstContrast(t.sub) < 4.6 { t.sub = Lab(t.sub).adjusted(dL: step).rgb }
        for _ in 0..<80 where Self.ratio(Self.channels(t.accent), Self.channels(t.onAccent)) < 4.6 {
            t.accent = Lab(t.accent).adjusted(dL: step).rgb
        }
        Self.cache[key] = t
        return t
    }

    /// The least contrast of a text colour over the backdrop, each light, and the glass on either.
    func worstContrast(_ color: UInt32) -> Double {
        let back = Self.channels(bg)
        var points = [back]
        for glow in glows where glow.alpha > 0 { points.append(Self.over(Self.channels(glow.color), glow.alpha, back)) }
        let ink = Self.channels(color), tint = Self.channels(glass)
        return points.map { min(Self.ratio(ink, $0), Self.ratio(ink, Self.over(tint, glassAlpha, $0))) }.min() ?? 0
    }

    private static func channels(_ rgb: UInt32) -> [Double] {
        [Double((rgb >> 16) & 255) / 255, Double((rgb >> 8) & 255) / 255, Double(rgb & 255) / 255]
    }

    private static func over(_ top: [Double], _ alpha: Double, _ bottom: [Double]) -> [Double] {
        zip(top, bottom).map { $0 * alpha + $1 * (1 - alpha) }
    }

    private static func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }

    private static func ratio(_ a: [Double], _ b: [Double]) -> Double {
        func light(_ c: [Double]) -> Double { 0.2126 * linear(c[0]) + 0.7152 * linear(c[1]) + 0.0722 * linear(c[2]) }
        let x = light(a), y = light(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    /// CIE Lab (D65).
    private struct Lab {
        var l: Double
        var a: Double
        var b: Double

        init(_ rgb: UInt32) {
            let c = PhoneTheme.channels(rgb).map(PhoneTheme.linear)
            let x = (0.4124 * c[0] + 0.3576 * c[1] + 0.1805 * c[2]) / 0.95047
            let y = 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
            let z = (0.0193 * c[0] + 0.1192 * c[1] + 0.9505 * c[2]) / 1.08883
            func f(_ v: Double) -> Double { v > 0.008856 ? pow(v, 1.0 / 3) : 7.787 * v + 16.0 / 116 }
            l = 116 * f(y) - 16
            a = 500 * (f(x) - f(y))
            b = 200 * (f(y) - f(z))
        }

        func adjusted(dL: Double = 0, chroma: Double = 1, maxChroma: Double? = nil) -> Lab {
            var result = self
            result.a *= chroma
            result.b *= chroma
            if let maxChroma {
                let size = (result.a * result.a + result.b * result.b).squareRoot()
                if size > maxChroma {
                    result.a *= maxChroma / size
                    result.b *= maxChroma / size
                }
            }
            result.l = max(0, min(100, result.l + dL))
            return result
        }

        var rgb: UInt32 {
            let fy = (l + 16) / 116, fx = fy + a / 500, fz = fy - b / 200
            func inverse(_ t: Double) -> Double { t * t * t > 0.008856 ? t * t * t : (t - 16.0 / 116) / 7.787 }
            let x = inverse(fx) * 0.95047, y = inverse(fy), z = inverse(fz) * 1.08883
            let linear = [3.2406 * x - 1.5372 * y - 0.4986 * z, -0.9689 * x + 1.8758 * y + 0.0415 * z,
                          0.0557 * x - 0.2040 * y + 1.0570 * z]
            return linear.reduce(UInt32(0)) { sum, value in
                let v = max(0, min(1, value))
                let gamma = v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
                return sum << 8 | UInt32((gamma * 255).rounded())
            }
        }
    }
}

/// The old theme and accent choices become the nearest new theme of the same scheme, once.
enum PhoneThemeMigration {
    static let key = "migration.themes.v3"
    private static let old: [String: (dark: UInt32, light: UInt32)] = [
        "graphite": (0x131316, 0xEBEBEF), "midnight": (0x0A1630, 0xE6EDFB), "emerald": (0x0A2219, 0xE3F3EA),
        "wine": (0x2A0F1C, 0xF9E6EE), "plum": (0x1F1238, 0xEFE7FB), "cacao": (0x26170E, 0xF6EADC),
        "lagoon": (0x062430, 0xE2F3F6), "olive": (0x1F1E0C, 0xEEF0D6), "oled": (0x000000, 0xFFFFFF)]

    private static func nearest(_ rgb: UInt32, dark: Bool) -> String {
        func distance(_ other: UInt32) -> Int {
            [16, 8, 0].reduce(0) { sum, shift in
                let d = Int((rgb >> shift) & 255) - Int((other >> shift) & 255)
                return sum + d * d
            }
        }
        return PhoneTheme.all.filter { $0.dark == dark }.min { distance($0.bg) < distance($1.bg) }?.id ?? ""
    }

    static func run(_ defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: key) else { return }
        defaults.set(true, forKey: key)
        let scheme = defaults.object(forKey: "phone.theme") as? Int ?? 2
        defaults.set(scheme == 0, forKey: "phone.themeAuto")
        guard let chosen = old[defaults.string(forKey: "phone.themeID") ?? ""] else {
            // Nothing was picked: the default theme of the scheme that was on.
            defaults.set(scheme == 1 ? PhoneTheme.day.id : PhoneTheme.night.id, forKey: "phone.themeID")
            return
        }
        defaults.set(nearest(scheme == 1 ? chosen.light : chosen.dark, dark: scheme != 1), forKey: "phone.themeID")
        defaults.set(nearest(chosen.light, dark: false), forKey: "phone.themeDayID")
    }
}
