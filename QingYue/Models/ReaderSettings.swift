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

/// 左右分页翻页动画风格
public enum PageTurnStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case slide
    case curl
    case instant

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .slide: return "平滑滑动"
        case .curl: return "仿真卷页"
        case .instant: return "极速瞬切"
        }
    }
}

/// 左右分页点击热区模式
public enum TapZoneLayout: String, Codable, CaseIterable, Identifiable, Sendable {
    case standard
    case oneHandNext

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .standard: return "左退右进"
        case .oneHandNext: return "单手全屏下翻"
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

/// AI 乱码精校服务商预设（同时原生支持 Google Gemini 与 OpenAI 兼容协议）
public enum AIProviderPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case gemini
    case deepseek
    case siliconflow
    case customOpenAI

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .gemini: return "Gemini"
        case .deepseek: return "DeepSeek"
        case .siliconflow: return "硅基流动"
        case .customOpenAI: return "自定义"
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta"
        case .deepseek: return "https://api.deepseek.com/v1"
        case .siliconflow: return "https://api.siliconflow.cn/v1"
        case .customOpenAI: return "https://api.openai.com/v1"
        }
    }

    public var defaultModel: String {
        switch self {
        case .gemini: return "gemini-2.5-flash"
        case .deepseek: return "deepseek-chat"
        case .siliconflow: return "Qwen/Qwen2.5-7B-Instruct"
        case .customOpenAI: return "gpt-4o-mini"
        }
    }

    public var isGeminiNative: Bool {
        self == .gemini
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
    public var pageTurnStyle: PageTurnStyle = .slide
    public var tapZoneLayout: TapZoneLayout = .standard
    public var hapticFeedback: Bool = true
    public var themeID: ReaderThemeID = .parchment
    public var followSystemDark: Bool = true
    /// 35 ~ 100，用于夜间低于系统最低亮度的柔和遮罩
    public var brightness: Double = 100
    public var fontFamily: ReaderFontFamily = .pingfang
    /// 14 ~ 30 pt
    public var fontSize: Double = 19
    /// 正文加粗（暗色/OLED 屏幕更清晰省眼）
    public var fontBold: Bool = false
    /// 0.0 ~ 2.5 pt 字间距（默认 0.4pt 提升中文呼吸感）
    public var letterSpacing: Double = 0.4
    /// 1.35 ~ 2.45 倍
    public var lineHeight: Double = 1.85
    /// 0.35 ~ 1.80 em
    public var paragraphSpacing: Double = 0.85
    /// 10 ~ 44 pt
    public var paddingX: Double = 20
    public var textIndent: Bool = true
    public var autoPreload: Bool = true
    public var showStatusBar: Bool = true
    public var keepScreenOn: Bool = true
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
    /// AI 乱码精校配置（支持 Gemini 官方 API 与 OpenAI 兼容接口）
    public var aiAutoFixOnDetect: Bool = false
    public var aiProvider: AIProviderPreset = .gemini
    public var aiBaseURL: String = AIProviderPreset.gemini.defaultBaseURL
    public var aiModel: String = AIProviderPreset.gemini.defaultModel
    public var aiAPIKey: String = ""

    public init() {}

    enum CodingKeys: String, CodingKey {
        case convertMode
        case convertQuotes
        case pageMode
        case pageTurnStyle
        case tapZoneLayout
        case hapticFeedback
        case themeID
        case followSystemDark
        case brightness
        case fontFamily
        case fontSize
        case fontBold
        case letterSpacing
        case lineHeight
        case paragraphSpacing
        case paddingX
        case textIndent
        case autoPreload
        case showStatusBar
        case keepScreenOn
        case volumeKeyPaging
        case autoScrollSpeed
        case ttsRate
        case ttsVoiceIdentifier
        case adBlockEnabled
        case searchEngine
        case autoEnterGlobal
        case customFilters
        case aiAutoFixOnDetect
        case aiProvider
        case aiBaseURL
        case aiModel
        case aiAPIKey
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        convertMode = try c.decodeIfPresent(ConvertMode.self, forKey: .convertMode) ?? .tw2sp
        convertQuotes = try c.decodeIfPresent(Bool.self, forKey: .convertQuotes) ?? true
        pageMode = try c.decodeIfPresent(PageMode.self, forKey: .pageMode) ?? .scroll
        pageTurnStyle = try c.decodeIfPresent(PageTurnStyle.self, forKey: .pageTurnStyle) ?? .slide
        tapZoneLayout = try c.decodeIfPresent(TapZoneLayout.self, forKey: .tapZoneLayout) ?? .standard
        hapticFeedback = try c.decodeIfPresent(Bool.self, forKey: .hapticFeedback) ?? true
        themeID = try c.decodeIfPresent(ReaderThemeID.self, forKey: .themeID) ?? .parchment
        followSystemDark = try c.decodeIfPresent(Bool.self, forKey: .followSystemDark) ?? true
        brightness = try c.decodeIfPresent(Double.self, forKey: .brightness) ?? 100
        fontFamily = try c.decodeIfPresent(ReaderFontFamily.self, forKey: .fontFamily) ?? .pingfang
        fontSize = try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? 19
        fontBold = try c.decodeIfPresent(Bool.self, forKey: .fontBold) ?? false
        letterSpacing = try c.decodeIfPresent(Double.self, forKey: .letterSpacing) ?? 0.4
        lineHeight = try c.decodeIfPresent(Double.self, forKey: .lineHeight) ?? 1.85
        paragraphSpacing = try c.decodeIfPresent(Double.self, forKey: .paragraphSpacing) ?? 0.85
        paddingX = try c.decodeIfPresent(Double.self, forKey: .paddingX) ?? 20
        textIndent = try c.decodeIfPresent(Bool.self, forKey: .textIndent) ?? true
        autoPreload = try c.decodeIfPresent(Bool.self, forKey: .autoPreload) ?? true
        showStatusBar = try c.decodeIfPresent(Bool.self, forKey: .showStatusBar) ?? true
        keepScreenOn = try c.decodeIfPresent(Bool.self, forKey: .keepScreenOn) ?? true
        volumeKeyPaging = try c.decodeIfPresent(Bool.self, forKey: .volumeKeyPaging) ?? false
        autoScrollSpeed = try c.decodeIfPresent(Double.self, forKey: .autoScrollSpeed) ?? 40
        ttsRate = try c.decodeIfPresent(Double.self, forKey: .ttsRate) ?? 1.15
        ttsVoiceIdentifier = try c.decodeIfPresent(String.self, forKey: .ttsVoiceIdentifier) ?? ""
        adBlockEnabled = try c.decodeIfPresent(Bool.self, forKey: .adBlockEnabled) ?? true
        searchEngine = try c.decodeIfPresent(SearchEngine.self, forKey: .searchEngine) ?? .bing
        autoEnterGlobal = try c.decodeIfPresent(Bool.self, forKey: .autoEnterGlobal) ?? false
        customFilters = try c.decodeIfPresent([String].self, forKey: .customFilters) ?? []
        aiAutoFixOnDetect = try c.decodeIfPresent(Bool.self, forKey: .aiAutoFixOnDetect) ?? false
        aiProvider = try c.decodeIfPresent(AIProviderPreset.self, forKey: .aiProvider) ?? .gemini
        aiBaseURL = try c.decodeIfPresent(String.self, forKey: .aiBaseURL) ?? aiProvider.defaultBaseURL
        aiModel = try c.decodeIfPresent(String.self, forKey: .aiModel) ?? aiProvider.defaultModel
        aiAPIKey = try c.decodeIfPresent(String.self, forKey: .aiAPIKey) ?? ""
    }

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
