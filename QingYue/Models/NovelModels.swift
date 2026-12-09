import Foundation

/// 章节正文块（纯文本段落或插图）
public enum ContentBlock: Codable, Hashable, Sendable {
    case text(String)
    case image(src: String, alt: String)

    private enum CodingKeys: String, CodingKey {
        case type
        case text
        case src
        case alt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        if type == "image" {
            let src = try container.decode(String.self, forKey: .src)
            let alt = try container.decodeIfPresent(String.self, forKey: .alt) ?? ""
            self = .image(src: src, alt: alt)
        } else {
            let text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
            self = .text(text)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .text(let value):
            try container.encode("text", forKey: .type)
            try container.encode(value, forKey: .text)
        case .image(let src, let alt):
            try container.encode("image", forKey: .type)
            try container.encode(src, forKey: .src)
            try container.encode(alt, forKey: .alt)
        }
    }

    public var isText: Bool {
        if case .text = self { return true }
        return false
    }

    public var textValue: String? {
        if case .text(let value) = self { return value }
        return nil
    }
}

/// 章节导航链接集合
public struct NavLinks: Codable, Hashable, Sendable {
    public var prevURL: String
    public var nextURL: String
    public var nextPageURL: String
    public var tocURL: String

    public init(prevURL: String = "", nextURL: String = "", nextPageURL: String = "", tocURL: String = "") {
        self.prevURL = prevURL
        self.nextURL = nextURL
        self.nextPageURL = nextPageURL
        self.tocURL = tocURL
    }
}

/// 解析后的单章数据模型（始终存储原始文本，渲染与听书时按当前模式即时繁转简）
public struct NovelChapter: Codable, Hashable, Sendable, Identifiable {
    public var id: String { url }
    public var url: String
    public var title: String
    public var bookTitle: String
    public var blocks: [ContentBlock]
    public var prevURL: String
    public var nextURL: String
    public var nextPageURL: String
    public var tocURL: String
    public var textCharCount: Int
    public var cnCount: Int
    public var stitchedPages: Int
    public var charset: String

    public init(
        url: String,
        title: String,
        bookTitle: String,
        blocks: [ContentBlock],
        prevURL: String = "",
        nextURL: String = "",
        nextPageURL: String = "",
        tocURL: String = "",
        textCharCount: Int = 0,
        cnCount: Int = 0,
        stitchedPages: Int = 1,
        charset: String = "utf-8"
    ) {
        self.url = url
        self.title = title
        self.bookTitle = bookTitle
        self.blocks = blocks
        self.prevURL = prevURL
        self.nextURL = nextURL
        self.nextPageURL = nextPageURL
        self.tocURL = tocURL
        self.textCharCount = textCharCount
        self.cnCount = cnCount
        self.stitchedPages = stitchedPages
        self.charset = charset
    }

    public var host: String {
        URL(string: url)?.host ?? ""
    }

    /// 计算稳定的书籍唯一标识（优先同站目录 URL，否则按域名+规范化书名）
    public static func makeBookID(tocURL: String, chapterURL: String, bookTitle: String) -> String {
        if !tocURL.isEmpty, let normalized = normalizeURLKey(tocURL) {
            return "toc:\(normalized)"
        }
        let host = (URL(string: chapterURL)?.host ?? "local").lowercased()
        let cleanedTitle = bookTitle
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return "book:\(host):\(cleanedTitle)"
    }

    public static func normalizeURLKey(_ raw: String) -> String? {
        guard var comps = URLComponents(string: raw) else { return nil }
        comps.fragment = nil
        return comps.string
    }
}

/// 目录条目
public struct TocItem: Codable, Hashable, Sendable, Identifiable {
    public var id: String { url }
    public var title: String
    public var url: String

    public init(title: String, url: String) {
        self.title = title
        self.url = url
    }
}

/// 网页智能识别结果
public enum PageKind: String, Sendable {
    case chapter
    case toc
    case other
}

public struct PageDetectionResult: Sendable {
    public var kind: PageKind
    public var confidence: Double
    public var tocLinksCount: Int
    public var chapter: NovelChapter?

    public init(kind: PageKind, confidence: Double, tocLinksCount: Int = 0, chapter: NovelChapter? = nil) {
        self.kind = kind
        self.confidence = confidence
        self.tocLinksCount = tocLinksCount
        self.chapter = chapter
    }
}

/// 繁体特有字符统计
public struct TraditionalStats: Equatable, Sendable {
    public var tradCount: Int
    public var hanCount: Int
    public var ratio: Double

    public init(tradCount: Int, hanCount: Int, ratio: Double) {
        self.tradCount = tradCount
        self.hanCount = hanCount
        self.ratio = ratio
    }

    /// 是否明显为繁体页面（适合提示一键原地繁转简）
    public var looksTraditional: Bool {
        tradCount >= 12 && ratio >= 0.08
    }
}

/// 繁转简模式
public enum ConvertMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case tw2sp
    case t2s
    case off

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .tw2sp: return "大陆简"
        case .t2s: return "纯简"
        case .off: return "原繁"
        }
    }

    public var fullLabel: String {
        switch self {
        case .tw2sp: return "全面大陆用语"
        case .t2s: return "纯繁转简"
        case .off: return "原始繁体"
        }
    }

    public var badgeLabel: String {
        switch self {
        case .tw2sp: return "繁→简·大陆用语"
        case .t2s: return "繁→简"
        case .off: return "原文"
        }
    }

    public var toastMessage: String {
        switch self {
        case .tw2sp: return "已切换：全面转大陆用语"
        case .t2s: return "已切换：纯繁转简（保留港台词）"
        case .off: return "已切换：显示原始繁体"
        }
    }

    public func next() -> ConvertMode {
        switch self {
        case .tw2sp: return .t2s
        case .t2s: return .off
        case .off: return .tw2sp
        }
    }
}
