import SwiftUI
import UIKit

/// A backdrop with its own accent (AP). Every pair of themes is visibly different, in both light and dark.
struct PhoneTheme: Identifiable {
    let id: String
    let dark: UInt32
    let light: UInt32
    let accent: String

    /// Names are Ukrainian source strings; "OLED" is the same everywhere.
    var name: String {
        switch id {
        case "graphite": return T("Графіт")
        case "midnight": return T("Північ")
        case "emerald": return T("Смарагд")
        case "wine": return T("Вино")
        case "plum": return T("Слива")
        case "cacao": return T("Какао")
        case "lagoon": return T("Лагуна")
        case "olive": return T("Олива")
        default: return "OLED"
        }
    }

    static let all: [PhoneTheme] = [
        PhoneTheme(id: "graphite", dark: 0x131316, light: 0xEBEBEF, accent: "silver"),
        PhoneTheme(id: "midnight", dark: 0x0A1630, light: 0xE6EDFB, accent: "sapphire"),
        PhoneTheme(id: "emerald", dark: 0x0A2219, light: 0xE3F3EA, accent: "emerald"),
        PhoneTheme(id: "wine", dark: 0x2A0F1C, light: 0xF9E6EE, accent: "wine"),
        PhoneTheme(id: "plum", dark: 0x1F1238, light: 0xEFE7FB, accent: "plum"),
        PhoneTheme(id: "cacao", dark: 0x26170E, light: 0xF6EADC, accent: "amber"),
        PhoneTheme(id: "lagoon", dark: 0x062430, light: 0xE2F3F6, accent: "lagoon"),
        PhoneTheme(id: "olive", dark: 0x1F1E0C, light: 0xEEF0D6, accent: "champagne"),
        PhoneTheme(id: "oled", dark: 0x000000, light: 0xFFFFFF, accent: "silver"),
    ]
    static func find(_ id: String) -> PhoneTheme? { all.first { $0.id == id } }
}

/// A deep accent: the dark value is for dark backdrops, the light one for light backdrops.
struct PhoneAccent: Identifiable {
    let id: String
    let dark: UInt32
    let light: UInt32

    var name: String {
        switch id {
        case "amber": return T("Бурштин")
        case "terracotta": return T("Теракота")
        case "ruby": return T("Рубін")
        case "wine": return T("Винний")
        case "plum": return T("Слива")
        case "indigo": return T("Індиго")
        case "sapphire": return T("Сапфір")
        case "lagoon": return T("Лагуна")
        case "emerald": return T("Смарагд")
        case "olive": return T("Олива")
        case "champagne": return T("Шампань")
        default: return T("Срібло")
        }
    }

    static let all: [PhoneAccent] = [
        PhoneAccent(id: "amber", dark: 0xF2B14C, light: 0x8F5300),
        PhoneAccent(id: "terracotta", dark: 0xE8825F, light: 0xA8432A),
        PhoneAccent(id: "ruby", dark: 0xF0626A, light: 0xB0232C),
        PhoneAccent(id: "wine", dark: 0xE06A8C, light: 0x9C2B4B),
        PhoneAccent(id: "plum", dark: 0xC08AE8, light: 0x7A3BA6),
        PhoneAccent(id: "indigo", dark: 0x9A8CF7, light: 0x4A3AC2),
        PhoneAccent(id: "sapphire", dark: 0x6E9CF5, light: 0x2456C0),
        PhoneAccent(id: "lagoon", dark: 0x4CC3CF, light: 0x0B6E78),
        PhoneAccent(id: "emerald", dark: 0x4CCB95, light: 0x0F7350),
        PhoneAccent(id: "olive", dark: 0xB9C46A, light: 0x56620E),
        PhoneAccent(id: "champagne", dark: 0xE9D3A6, light: 0x735520),
        PhoneAccent(id: "silver", dark: 0xCDD1D9, light: 0x4E5562),
    ]
    static func find(_ id: String) -> PhoneAccent? { all.first { $0.id == id } }
}

extension Color {
    init(rgb: UInt32) {
        self.init(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
                  blue: Double(rgb & 255) / 255)
    }

    /// The same colour with its hue turned by `degrees`.
    func turned(_ degrees: Double) -> Color {
        var (h, s, b, a) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
        guard UIColor(self).getHue(&h, saturation: &s, brightness: &b, alpha: &a) else { return self }
        let turned = (Double(h) + degrees / 360 + 1).truncatingRemainder(dividingBy: 1)
        return Color(hue: turned, saturation: Double(s), brightness: Double(b), opacity: Double(a))
    }
}

/// WCAG 2.x contrast.
enum PhoneContrast {
    static func luminance(_ color: Color) -> Double {
        var (r, g, b, a) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
        guard UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) else { return 0 }
        func linear(_ v: CGFloat) -> Double {
            let value = Double(v)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    static func ratio(_ a: Color, _ b: Color) -> Double {
        let x = luminance(a), y = luminance(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}
