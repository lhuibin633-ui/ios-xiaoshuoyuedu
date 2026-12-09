import Foundation
import UIKit

/// 翻页模式（夸克双模式）
public enum PageMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case scroll
    case paged

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .scroll: return "上下无缝滚屏"
        case .paged: return "左右点击/滑动"
        }
    }
}

/// iPhone 原生中文字体族
public enum ReaderFontFamily: String, Codable, CaseIterable, Identifiable, Sendable {
    case pingfang
    case songti
    case kaiti
    case yuanti

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .pingfang: return "苹方"
        case .songti: return "宋体"
        case .kaiti: return "楷体"
        case .yuanti: return "圆体"
        }
    }

    public func uiFont(size: CGFloat, bold: Bool = false) -> UIFont {
        let candidates: [String]
        switch self {
        case .pingfang:
            candidates = bold
                ? ["PingFangSC-Semibold", "PingFangSC-Medium", "HiraginoSans-W6"]
                : ["PingFangSC-Regular", "HiraginoSans-W3"]
        case .songti:
            candidates = bold
                ? ["STSongti-SC-Bold", "SongtiSC-Bold", "STSongti-TC-Bold"]
                : ["STSongti-SC-Regular", "SongtiSC-Regular", "STSong"]
        case .kaiti:
            candidates = bold
                ? ["STKaitiSC-Bold", "KaitiSC-Bold", "STKaiti"]
                : ["STKaitiSC-Regular", "KaitiSC-Regular", "STKaiti"]
        case .yuanti:
            candidates = bold
                ? ["STYuanti-SC-Bold", "YuantiSC-Bold"]
                : ["STYuanti-SC-Regular", "YuantiSC-Regular"]
        }

        for name in candidates {
            if let font = UIFont(name: name, size: size) {
                return font
            }
        }

        switch self {
        case .songti, .kaiti:
            if let desc = UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
                .fontDescriptor.withDesign(.serif) {
                return UIFont(descriptor: desc, size: size)
            }
        case .yuanti:
            if let desc = UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
                .fontDescriptor.withDesign(.rounded) {
                return UIFont(descriptor: desc, size: size)
            }
        case .pingfang:
            break
        }
        return UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
    }
}

/// 浏览器快捷搜索引擎
public enum SearchEngine: String, Codable, CaseIterable, Identifiable, Sendable {
    case bing
    case baidu
    case google
    case duckduckgo

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .bing: return "必应"
        case .baidu: return "百度"
        case .google: return "Google"
        case .duckduckgo: return "DuckDuckGo"
        }
    }

    public func searchURL(for query: String) -> URL? {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        switch self {
        case .bing:
            return URL(string: "https://cn.bing.com/search?q=\(encoded)")
        case .baidu:
            return URL(string: "https://m.baidu.com/s?word=\(encoded)")
        case .google:
            return URL(string: "https://www.google.com/search?q=\(encoded)")
        case .duckduckgo:
            return URL(string: "https://duckduckgo.com/?q=\(encoded)")
        }
    }
}

/// 阅读器与浏览器全局设置
public struct ReaderSettings: Codable, Equatable, Sendable {
    public var convertMode: ConvertMode = .tw2sp
    public var convertQuotes: Bool = true
    public var pageMode: PageMode = .scroll
    public var themeID: ReaderThemeID = .parchment
    public var followSystemDark: Bool = true
    /// 35 ~ 100，用于夜间低于系统最低亮度的柔和遮罩
    public var brightness: Double = 100
    public var fontFamily: ReaderFontFamily = .pingfang
    /// 14 ~ 30 pt
    public var fontSize: Double = 19
    /// 1.35 ~ 2.45 倍
    public var lineHeight: Double = 1.85
    /// 0.35 ~ 1.80 em
    public var paragraphSpacing: Double = 0.85
    /// 10 ~ 44 pt
    public var paddingX: Double = 20
    public var textIndent: Bool = true
    public var autoPreload: Bool = true
    public var showStatusBar: Bool = true
    public var volumeKeyPaging: Bool = false
    /// 15 ~ 140 pt/s
    public var autoScrollSpeed: Double = 40
    /// 0.70 ~ 2.00 x
    public var ttsRate: Double = 1.15
    public var ttsVoiceIdentifier: String = ""
    public var adBlockEnabled: Bool = true
    public var searchEngine: SearchEngine = .bing
    public var autoEnterGlobal: Bool = false
    /// 自定义净化规则（每行一条，支持 /pattern/flags 正则）
    public var customFilters: [String] = []

    public init() {}

    /// 遮罩不透明度（0.0 ~ 0.65）
    public var dimmerOpacity: Double {
        max(0, min(0.65, (100.0 - brightness) / 100.0))
    }

    public func resolvedTheme(systemIsDark: Bool) -> ReaderTheme {
        if followSystemDark && systemIsDark {
            return themeID == .oled ? .oled : .dark
        }
        return ReaderTheme.theme(for: themeID)
    }
}
