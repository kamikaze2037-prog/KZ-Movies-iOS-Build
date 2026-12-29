import SwiftUI
import UIKit

/// Obsidian Cinema core surfaces & dynamic accent palette matching Android's `Color.kt`.
enum CinemaPalette {
    static let black = Color(hex: 0x07080C)
    static let surface = Color(hex: 0x10131B)
    static let elevated = Color(hex: 0x171B26)
    static let cardHigh = Color(hex: 0x212636)
    static let outline = Color(hex: 0x2C3347)

    static let velvetCrimson = Color(hex: 0xFF2342)
    static let deepCrimson = Color(hex: 0xC80E2B)
    static let champagneGold = Color(hex: 0xF5C451)
    static let warmAmber = Color(hex: 0xE09F3E)

    static let pureFrost = Color(hex: 0xF7F8FC)
    static let softSilver = Color(hex: 0xB4BCD0)
    static let mutedSlate = Color(hex: 0x7B849C)
    static let emeraldLive = Color(hex: 0x2ED573)
    static let cyanAccent = Color(hex: 0x38BDF8)
    static let errorRed = Color(hex: 0xFF5A6A)
    static let glassStroke = Color.white.opacity(0.09)
    static let cardBorder = Color.white.opacity(0.08)
    static let darkOverlay = Color(hex: 0x0A0C12).opacity(0.86)
}

struct AccentPalettePreset: Identifiable, Equatable {
    let id: String
    let label: String
    let subtitle: String
    let primaryHex: UInt32
    let secondaryHex: UInt32

    var primary: Color { Color(hex: primaryHex) }
    var secondary: Color { Color(hex: secondaryHex) }
}

struct ResolvedAccentPalette: Equatable {
    let primary: Color
    let onPrimary: Color
    let primaryContainer: Color
    let deepPrimary: Color
    let secondary: Color
    let onSecondary: Color
    let secondaryContainer: Color
}

enum KzAccentCatalog {
    static let customPresetId = "custom"
    static let defaultPresetId = "crimson"
    static let defaultCustomHex: UInt32 = 0xFF2342

    static let presets: [AccentPalettePreset] = [
        AccentPalettePreset(
            id: "crimson",
            label: "Đỏ Nhung",
            subtitle: "Điện ảnh cổ điển",
            primaryHex: 0xFF2342,
            secondaryHex: 0xF5C451
        ),
        AccentPalettePreset(
            id: "champagne",
            label: "Vàng Sâm Panh",
            subtitle: "Sang trọng tối giản",
            primaryHex: 0xE5B84B,
            secondaryHex: 0xFDE68A
        ),
        AccentPalettePreset(
            id: "sapphire",
            label: "Ngọc Lam",
            subtitle: "Hiện đại tinh khiết",
            primaryHex: 0x38BDF8,
            secondaryHex: 0x93C5FD
        ),
        AccentPalettePreset(
            id: "amethyst",
            label: "Tím Thạch Anh",
            subtitle: "Thanh lịch huyền bí",
            primaryHex: 0xA78BFA,
            secondaryHex: 0xF0ABFC
        ),
        AccentPalettePreset(
            id: "emerald",
            label: "Lục Bảo",
            subtitle: "Tươi mới thanh nhã",
            primaryHex: 0x10B981,
            secondaryHex: 0x6EE7B7
        ),
        AccentPalettePreset(
            id: "rose",
            label: "Hồng San Hô",
            subtitle: "Ấm áp thời thượng",
            primaryHex: 0xFB7185,
            secondaryHex: 0xFDBA74
        )
    ]

    static func resolve(presetId: String, customHex: UInt32) -> ResolvedAccentPalette {
        let preset = presets.first { $0.id == presetId }
        let primaryHex = (presetId == customPresetId || preset == nil) ? customHex : preset!.primaryHex
        let primaryUI = UIColor(hex: primaryHex)
        let secondaryUI: UIColor
        if presetId == customPresetId || preset == nil {
            secondaryUI = deriveSecondary(from: primaryUI)
        } else {
            secondaryUI = UIColor(hex: preset!.secondaryHex)
        }

        let primary = Color(uiColor: primaryUI)
        let secondary = Color(uiColor: secondaryUI)
        let onPrimary = primaryUI.perceivedLuminance > 0.52 ? CinemaPalette.black : CinemaPalette.pureFrost
        let onSecondary = secondaryUI.perceivedLuminance > 0.50 ? CinemaPalette.black : CinemaPalette.pureFrost

        let surfaceUI = UIColor(hex: 0x10131B)
        let blackUI = UIColor(hex: 0x07080C)

        return ResolvedAccentPalette(
            primary: primary,
            onPrimary: onPrimary,
            primaryContainer: Color(uiColor: UIColor.blend(surfaceUI, with: primaryUI, amount: 0.24)),
            deepPrimary: Color(uiColor: UIColor.blend(blackUI, with: primaryUI, amount: 0.72)),
            secondary: secondary,
            onSecondary: onSecondary,
            secondaryContainer: Color(uiColor: UIColor.blend(surfaceUI, with: secondaryUI, amount: 0.22))
        )
    }

    private static func deriveSecondary(from primary: UIColor) -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        primary.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        let shiftedHue = (h + (34.0 / 360.0)).truncatingRemainder(dividingBy: 1.0)
        let sat = min(max(s * 0.75, 0.32), 0.85)
        let bri = min(max(b + 0.14, 0.78), 0.98)
        return UIColor(hue: shiftedHue, saturation: sat, brightness: bri, alpha: 1.0)
    }

    static func toHexString(_ rgb: UInt32) -> String {
        String(format: "#%06X", rgb & 0x00FFFFFF)
    }

    static func parseHex(_ raw: String) -> UInt32? {
        var clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("#") {
            clean.removeFirst()
        }
        guard clean.count == 6, let value = UInt32(clean, radix: 16) else {
            return nil
        }
        return value & 0x00FFFFFF
    }
}

private struct CinemaAccentKey: EnvironmentKey {
    static let defaultValue: ResolvedAccentPalette = KzAccentCatalog.resolve(
        presetId: KzAccentCatalog.defaultPresetId,
        customHex: KzAccentCatalog.defaultCustomHex
    )
}

extension EnvironmentValues {
    var cinemaAccent: ResolvedAccentPalette {
        get { self[CinemaAccentKey.self] }
        set { self[CinemaAccentKey.self] = newValue }
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1.0) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b, alpha: alpha)
    }

    var hexRGB: UInt32 {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        let ri = UInt32(max(0, min(255, (r * 255).rounded())))
        let gi = UInt32(max(0, min(255, (g * 255).rounded())))
        let bi = UInt32(max(0, min(255, (b * 255).rounded())))
        return (ri << 16) | (gi << 8) | bi
    }

    var perceivedLuminance: CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    static func blend(_ base: UIColor, with overlay: UIColor, amount: CGFloat) -> UIColor {
        let t = max(0, min(1, amount))
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 1
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 1
        base.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        overlay.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(
            red: r1 + (r2 - r1) * t,
            green: g1 + (g2 - g1) * t,
            blue: b1 + (b2 - b1) * t,
            alpha: 1.0
        )
    }
}

/// Shared layout constants tuned for iPhone 7 (375x667 pt, 16:9, no notch).
enum LayoutMetrics {
    static let edgePadding: CGFloat = 12
    static let gridSpacing: CGFloat = 8
    static let posterAspect: CGFloat = 2.0 / 3.0

    static var threeColumnPosterWidth: CGFloat {
        let screenW = min(UIScreen.main.bounds.width, UIScreen.main.bounds.height)
        return max(92, floor((screenW - (edgePadding * 2) - (gridSpacing * 2)) / 3.0))
    }
}

enum Formatters {
    static func durationCompact(ms: Int64) -> String {
        let totalSec = max(0, Int(ms / 1000))
        let h = totalSec / 3600
        let m = (totalSec % 3600) / 60
        let s = totalSec % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    static func durationCompact(seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "00:00" }
        return durationCompact(ms: Int64(seconds * 1000.0))
    }

    static func lastSyncRelative(timestampMs: Int64) -> String {
        guard timestampMs > 0 else { return "Chưa đồng bộ" }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let diffSec = max(0, (nowMs - timestampMs) / 1000)
        if diffSec < 10 { return "Vừa xong" }
        if diffSec < 60 { return "\(diffSec) giây trước" }
        let diffMin = diffSec / 60
        if diffMin < 60 { return "\(diffMin) phút trước" }
        let diffHour = diffMin / 60
        if diffHour < 24 { return "\(diffHour) giờ trước" }
        let df = DateFormatter()
        df.locale = Locale(identifier: "vi_VN")
        df.dateFormat = "dd/MM HH:mm"
        return df.string(from: Date(timeIntervalSince1970: Double(timestampMs) / 1000.0))
    }

    static func slugifyVietnamese(_ raw: String) -> String {
        let folded = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "đ", with: "d")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "vi_VN"))
        let replaced = folded.replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
        return replaced.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    static func normalizeTitleKey(_ raw: String) -> String {
        let folded = raw
            .lowercased()
            .replacingOccurrences(of: "đ", with: "d")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "vi_VN"))
        return folded.replacingOccurrences(of: "[^a-z0-9]", with: "", options: .regularExpression)
    }

    static func normalizeMatchWords(_ raw: String) -> String {
        let folded = raw
            .lowercased()
            .replacingOccurrences(of: "đ", with: "d")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "vi_VN"))
        let spaced = folded.replacingOccurrences(of: "[^a-z0-9]+", with: " ", options: .regularExpression)
        return spaced.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func cleanHtmlText(_ raw: String) -> String {
        var result = raw.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
        let entities: [(String, String)] = [
            ("&quot;", "\""),
            ("&#039;", "'"),
            ("&#39;", "'"),
            ("&apos;", "'"),
            ("&amp;", "&"),
            ("&nbsp;", " "),
            ("&lt;", "<"),
            ("&gt;", ">")
        ]
        for (entity, replacement) in entities {
            result = result.replacingOccurrences(of: entity, with: replacement)
        }
        return result
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
