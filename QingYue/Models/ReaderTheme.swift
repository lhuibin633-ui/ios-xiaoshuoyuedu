import SwiftUI
import UIKit

/// 6 套护眼主题标识（沿用原项目 styles.js）
public enum ReaderThemeID: String, Codable, CaseIterable, Identifiable, Sendable {
    case parchment
    case white
    case green
    case gray
    case dark
    case oled

    public var id: String { rawValue }
}

/// 完整主题配色表
public struct ReaderTheme: Equatable, Sendable {
    public let id: ReaderThemeID
    public let name: String
    public let isDark: Bool
    public let backgroundHex: UInt32
    public let textHex: UInt32
    public let titleHex: UInt32
    public let mutedHex: UInt32
    public let surfaceHex: UInt32
    public let accentHex: UInt32
    public let dotHex: UInt32

    public var backgroundColor: Color { Color(hex: backgroundHex) }
    public var textColor: Color { Color(hex: textHex) }
    public var titleColor: Color { Color(hex: titleHex) }
    public var mutedColor: Color { Color(hex: mutedHex) }
    public var surfaceColor: Color { Color(hex: surfaceHex) }
    public var accentColor: Color { Color(hex: accentHex) }
    public var accentSoftColor: Color { Color(hex: accentHex).opacity(isDark ? 0.20 : 0.14) }
    public var ttsHighlightColor: Color { Color(hex: accentHex).opacity(isDark ? 0.20 : 0.14) }
    public var cardColor: Color { isDark ? Color.white.opacity(0.07) : Color.black.opacity(0.048) }
    public var borderColor: Color { isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.09) }
    public var dividerColor: Color {
        if id == .parchment { return Color(hex: 0x8A7C6A).opacity(0.24) }
        if id == .green { return Color(hex: 0x1E3322).opacity(0.16) }
        return isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.10)
    }

    public var uiBackgroundColor: UIColor { UIColor(hex: backgroundHex) }
    public var uiTextColor: UIColor { UIColor(hex: textHex) }
    public var uiTitleColor: UIColor { UIColor(hex: titleHex) }
    public var uiMutedColor: UIColor { UIColor(hex: mutedHex) }
    public var uiAccentColor: UIColor { UIColor(hex: accentHex) }
    public var uiAccentSoftColor: UIColor { UIColor(hex: accentHex).withAlphaComponent(isDark ? 0.20 : 0.14) }
    public var uiTTSHighlightColor: UIColor { UIColor(hex: accentHex).withAlphaComponent(isDark ? 0.22 : 0.15) }
    public var uiDividerColor: UIColor {
        if id == .parchment { return UIColor(hex: 0x8A7C6A).withAlphaComponent(0.24) }
        if id == .green { return UIColor(hex: 0x1E3322).withAlphaComponent(0.16) }
        return isDark ? UIColor.white.withAlphaComponent(0.12) : UIColor.black.withAlphaComponent(0.10)
    }

    public var colorScheme: ColorScheme { isDark ? .dark : .light }

    public static let parchment = ReaderTheme(
        id: .parchment,
        name: "羊皮纸",
        isDark: false,
        backgroundHex: 0xF5EFE1,
        textHex: 0x2B251D,
        titleHex: 0x1A1510,
        mutedHex: 0x8A7C6A,
        surfaceHex: 0xFAF6EE,
        accentHex: 0xC06A22,
        dotHex: 0xF5EFE1
    )

    public static let white = ReaderTheme(
        id: .white,
        name: "象牙白",
        isDark: false,
        backgroundHex: 0xFAF9F7,
        textHex: 0x1F1F23,
        titleHex: 0x101014,
        mutedHex: 0x8E8E93,
        surfaceHex: 0xFFFFFF,
        accentHex: 0x007AFF,
        dotHex: 0xFAF9F7
    )

    public static let green = ReaderTheme(
        id: .green,
        name: "护眼绿",
        isDark: false,
        backgroundHex: 0xCCE4CE,
        textHex: 0x1E3322,
        titleHex: 0x112215,
        mutedHex: 0x58755E,
        surfaceHex: 0xD9EDDB,
        accentHex: 0x217346,
        dotHex: 0xCCE4CE
    )

    public static let gray = ReaderTheme(
        id: .gray,
        name: "柔灰",
        isDark: false,
        backgroundHex: 0xE5E6EB,
        textHex: 0x222328,
        titleHex: 0x121316,
        mutedHex: 0x6C6E76,
        surfaceHex: 0xF0F1F5,
        accentHex: 0x3B6EF5,
        dotHex: 0xE5E6EB
    )

    public static let dark = ReaderTheme(
        id: .dark,
        name: "暗夜",
        isDark: true,
        backgroundHex: 0x1C1C1E,
        textHex: 0xC8C8CE,
        titleHex: 0xEAEAEE,
        mutedHex: 0x7C7C84,
        surfaceHex: 0x242428,
        accentHex: 0x5E9BFF,
        dotHex: 0x232327
    )

    public static let oled = ReaderTheme(
        id: .oled,
        name: "纯黑",
        isDark: true,
        backgroundHex: 0x000000,
        textHex: 0xA4A4AC,
        titleHex: 0xD4D4DC,
        mutedHex: 0x63636A,
        surfaceHex: 0x141416,
        accentHex: 0x5E9BFF,
        dotHex: 0x000000
    )

    public static let all: [ReaderTheme] = [.parchment, .white, .green, .gray, .dark, .oled]

    public static func theme(for id: ReaderThemeID) -> ReaderTheme {
        switch id {
        case .parchment: return .parchment
        case .white: return .white
        case .green: return .green
        case .gray: return .gray
        case .dark: return .dark
        case .oled: return .oled
        }
    }
}

public extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

public extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1.0) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b, alpha: alpha)
    }
}
