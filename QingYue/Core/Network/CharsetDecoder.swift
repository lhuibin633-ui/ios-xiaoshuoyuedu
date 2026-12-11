import CoreFoundation
import Foundation

/// 解码后的 HTML 文本与最终命中字符集
public struct DecodedHTML: Equatable, Sendable {
    public let html: String
    public let charset: String

    public init(html: String, charset: String) {
        self.html = html
        self.charset = charset
    }
}

/// 智能编码识别解码器（UTF-8 / GB18030 / GBK / GB2312 / Big5 / Big5-HKSCS）
/// 完整移植自 ios-novel-reader/src/charset-fetch.js
public enum CharsetDecoder {
    private static let aliases: [String: String] = [
        "gbk": "gb18030",
        "gb2312": "gb18030",
        "gb_2312": "gb18030",
        "gb_2312-80": "gb18030",
        "gb18030": "gb18030",
        "x-gbk": "gb18030",
        "big5": "big5",
        "big5-hkscs": "big5",
        "cn-big5": "big5",
        "utf8": "utf-8",
        "utf-8": "utf-8",
        "unicode": "utf-8",
    ]

    private static let headerCharsetRegex = NovelExtractor.makeRegex(
        "charset\\s*=\\s*[\"']?([a-zA-Z0-9_-]+)",
        options: .caseInsensitive
    )
    private static let metaCharsetRegex = NovelExtractor.makeRegex(
        "<meta[^>]+charset\\s*=\\s*[\"']?\\s*([a-zA-Z0-9_-]+)",
        options: .caseInsensitive
    )
    private static let xmlEncodingRegex = NovelExtractor.makeRegex(
        "<\\?xml[^>]+encoding\\s*=\\s*[\"']([a-zA-Z0-9_-]+)[\"']",
        options: .caseInsensitive
    )

    public static let gb18030Encoding: String.Encoding = {
        let cfEnc = CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEnc))
    }()

    public static let big5HKSCSEncoding: String.Encoding = {
        let cfEnc = CFStringEncoding(CFStringEncodings.big5_HKSCS_1999.rawValue)
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEnc))
    }()

    public static let big5Encoding: String.Encoding = {
        let cfEnc = CFStringEncoding(CFStringEncodings.big5.rawValue)
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEnc))
    }()

    public static func normalizeCharset(_ raw: String?) -> String {
        guard let raw else { return "" }
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        guard !cleaned.isEmpty else { return "" }
        return aliases[cleaned] ?? cleaned
    }

    public static func detectCharsetFromHeader(_ contentType: String?) -> String {
        guard let contentType, !contentType.isEmpty else { return "" }
        guard let raw = NovelExtractor.firstCapture(headerCharsetRegex, in: contentType) else { return "" }
        return normalizeCharset(raw)
    }

    public static func detectCharsetFromBytes(_ data: Data) -> String {
        let bytes = [UInt8](data.prefix(4096))
        if bytes.count >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF {
            return "utf-8"
        }

        var asciiScalars = String.UnicodeScalarView()
        asciiScalars.reserveCapacity(bytes.count)
        for byte in bytes {
            asciiScalars.append(byte < 128 ? Unicode.Scalar(byte) : Unicode.Scalar(0x20))
        }
        let ascii = String(asciiScalars)

        if let meta = NovelExtractor.firstCapture(metaCharsetRegex, in: ascii) {
            return normalizeCharset(meta)
        }
        if let xml = NovelExtractor.firstCapture(xmlEncodingRegex, in: ascii) {
            return normalizeCharset(xml)
        }
        return ""
    }

    private static func decodeStrict(_ data: Data, charset: String) -> String? {
        switch charset {
        case "utf-8":
            return String(data: data, encoding: .utf8)
        case "gb18030":
            return String(data: data, encoding: gb18030Encoding)
        case "big5":
            return String(data: data, encoding: big5HKSCSEncoding)
                ?? String(data: data, encoding: big5Encoding)
        default:
            let cfEnc = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
            guard cfEnc != kCFStringEncodingInvalidId else { return nil }
            let nsEnc = CFStringConvertEncodingToNSStringEncoding(cfEnc)
            return String(data: data, encoding: String.Encoding(rawValue: nsEnc))
        }
    }

    /// 多级编码识别：forcedCharset > 字节 BOM/meta > HTTP Content-Type > fallbackCharset > 严格 UTF-8 > GB18030 > Big5 > 宽容 UTF-8
    public static func decode(
        data: Data,
        contentType: String? = nil,
        fallbackCharset: String? = nil,
        forcedCharset: String? = nil
    ) -> DecodedHTML {
        guard !data.isEmpty else {
            return DecodedHTML(html: "", charset: "utf-8")
        }

        let rawCandidates = [
            normalizeCharset(forcedCharset),
            detectCharsetFromBytes(data),
            detectCharsetFromHeader(contentType),
            normalizeCharset(fallbackCharset),
            "utf-8",
        ]

        var seen = Set<String>()
        var uniqueCandidates: [String] = []
        for candidate in rawCandidates where !candidate.isEmpty && !seen.contains(candidate) {
            seen.insert(candidate)
            uniqueCandidates.append(candidate)
        }

        for charset in uniqueCandidates {
            if let html = decodeStrict(data, charset: charset) {
                return DecodedHTML(html: html, charset: charset)
            }
        }

        for fallback in ["gb18030", "big5"] {
            if let html = decodeStrict(data, charset: fallback) {
                return DecodedHTML(html: html, charset: fallback)
            }
        }

        // 兜底非严格 UTF-8 解码，不返回空串
        let lossy = String(decoding: data, as: UTF8.self)
        return DecodedHTML(html: lossy, charset: "utf-8")
    }
}
