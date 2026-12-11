import Foundation

public struct ParagraphAnomaly: Equatable, Sendable {
    public let blockIndex: Int
    public let reasons: [String]

    public init(blockIndex: Int, reasons: [String]) {
        self.blockIndex = blockIndex
        self.reasons = reasons
    }
}

public enum ChapterQualityKind: Equatable, Sendable {
    case clean
    case localNoiseOrCorruption
    case possibleEncodingError
    case possibleFontEncryption
}

public struct ChapterQualityReport: Equatable, Sendable {
    public let kind: ChapterQualityKind
    public let anomalousParagraphs: [ParagraphAnomaly]
    public let summary: String

    public var hasIssues: Bool { kind != .clean }

    public static let clean = ChapterQualityReport(
        kind: .clean,
        anomalousParagraphs: [],
        summary: "状态良好 · 未检出明显乱码"
    )
}

/// 零费用本地乱码体检引擎：毫秒级区分「编码错乱 / 字体加密 / 局部乱码与和谐代字」
public enum GarbledTextDetector {
    private static let inlinePinyinRegex = NovelExtractor.makeRegex(
        "[\\u4E00-\\u9FFF][a-z]{2,8}[\\u4E00-\\u9FFF]"
    )
    private static let inlineCensorRegex = NovelExtractor.makeRegex(
        "(?:[\\u4E00-\\u9FFF][\\*\\?？□■█◆※]{1,4}[\\u4E00-\\u9FFF]|\\*{2,}|[□■█]{1,})"
    )
    private static let htmlEntityRegex = NovelExtractor.makeRegex(
        "&(?:nbsp|amp|quot|lt|gt|apos|#\\d{2,5}|#x[0-9a-fA-F]{2,4});",
        options: .caseInsensitive
    )
    private static let inlineURLRegex = NovelExtractor.makeRegex(
        "(?:https?://|www\\.|3w\\.|[a-z0-9-]{2,}\\.(?:com|net|org|cc|cn|tw|la|me|info|vip|xyz)(?:/|\\b))",
        options: .caseInsensitive
    )

    public static func analyze(
        chapter: NovelChapter,
        mode: ConvertMode = .tw2sp,
        convertQuotes: Bool = true,
        converter: ChineseConverter = .shared
    ) -> ChapterQualityReport {
        var totalChars = 0
        var totalReplacement = 0
        var totalPUA = 0
        var totalMojibake = 0
        var anomalies: [ParagraphAnomaly] = []

        for (idx, block) in chapter.blocks.enumerated() {
            guard case .text(let raw) = block else { continue }
            let text = converter.convert(raw, mode: mode, convertQuotes: convertQuotes)
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            totalChars += trimmed.count
            var reasons: [String] = []

            var replacementCount = 0
            var controlCount = 0
            var puaCount = 0
            var latin1Count = 0

            for scalar in trimmed.unicodeScalars {
                let v = scalar.value
                if v == 0xFFFD {
                    replacementCount += 1
                } else if (v < 0x20 && v != 0x09 && v != 0x0A && v != 0x0D) || v == 0x7F {
                    controlCount += 1
                } else if (0xE000...0xF8FF).contains(v) {
                    puaCount += 1
                } else if (0x00C0...0x00FF).contains(v) && v != 0x00D7 && v != 0x00F7 {
                    latin1Count += 1
                }
            }

            totalReplacement += replacementCount
            totalPUA += puaCount

            if replacementCount > 0 || controlCount > 0 {
                reasons.append("乱码字符")
            }
            if puaCount > 0 {
                reasons.append("加密字体符号")
            }
            if trimmed.contains("锟斤拷") || trimmed.contains("烫烫烫") || trimmed.contains("Ã¥") || trimmed.contains("Ã¤") || latin1Count >= 3 {
                totalMojibake += max(3, latin1Count)
                reasons.append("疑似编码错乱")
            }
            if matches(inlineCensorRegex, in: trimmed) {
                reasons.append("和谐星号/缺字")
            }
            if matches(inlinePinyinRegex, in: trimmed) {
                reasons.append("拼音代字")
            }
            if matches(htmlEntityRegex, in: trimmed) {
                reasons.append("残留 HTML 实体")
            }
            if matches(inlineURLRegex, in: trimmed) {
                reasons.append("句中夹杂网址水印")
            }

            if !reasons.isEmpty {
                anomalies.append(ParagraphAnomaly(blockIndex: idx, reasons: reasons))
            }
        }

        guard !anomalies.isEmpty else {
            return .clean
        }

        let safeTotal = max(1, totalChars)
        let puaRatio = Double(totalPUA) / Double(safeTotal)
        let encodingRatio = Double(totalReplacement + totalMojibake) / Double(safeTotal)

        if totalPUA >= 15 || puaRatio >= 0.05 {
            return ChapterQualityReport(
                kind: .possibleFontEncryption,
                anomalousParagraphs: anomalies,
                summary: "检出大量私有区加密字符（\(totalPUA) 处），建议点击「原页」阅读或换源"
            )
        }

        if totalMojibake >= 6 || totalReplacement >= 10 || encodingRatio >= 0.03 {
            return ChapterQualityReport(
                kind: .possibleEncodingError,
                anomalousParagraphs: anomalies,
                summary: "疑似网页编码错乱（涉及 \(anomalies.count) 段），建议先在下方切换 GB18030 / Big5 / UTF-8 重抓"
            )
        }

        let topReasons = Array(Set(anomalies.flatMap(\.reasons))).prefix(3).joined(separator: "、")
        return ChapterQualityReport(
            kind: .localNoiseOrCorruption,
            anomalousParagraphs: anomalies,
            summary: "检出 \(anomalies.count) 段疑似异常（\(topReasons)），适合使用 AI 精准纠正"
        )
    }

    private static func matches(_ regex: NSRegularExpression?, in text: String) -> Bool {
        guard let regex else { return false }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }
}
