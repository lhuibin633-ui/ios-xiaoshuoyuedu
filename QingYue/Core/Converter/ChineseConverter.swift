import Foundation

/// App Bundle 内置的 10 份 OpenCC 序列化词典数据结构
public struct OpenCCDictionaryPayload: Codable, Sendable {
    public let norm: String
    public let tsPhrases: String
    public let tsChars: String
    public let twPhrasesRev: String
    public let twVarPhrasesRev: String
    public let twVarRev: String
    public let hkPhrasesRev: String
    public let hkVarPhrasesRev: String
    public let hkVarRev: String
    public let extraModern: String

    public static let empty = OpenCCDictionaryPayload(
        norm: "",
        tsPhrases: "",
        tsChars: "",
        twPhrasesRev: "",
        twVarPhrasesRev: "",
        twVarRev: "",
        hkPhrasesRev: "",
        hkVarPhrasesRev: "",
        hkVarRev: "",
        extraModern: ""
    )

    public static func loadFromBundle(_ bundle: Bundle) -> OpenCCDictionaryPayload? {
        let candidateURL = bundle.url(forResource: "opencc_dicts", withExtension: "json")
            ?? bundle.url(forResource: "opencc_dicts", withExtension: "json", subdirectory: "Dictionaries")
            ?? bundle.url(forResource: "opencc_dicts", withExtension: "json", subdirectory: "Resources/Dictionaries")
        guard let url = candidateURL,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(OpenCCDictionaryPayload.self, from: data) else {
            return nil
        }
        return decoded
    }
}

/// 离线精准「繁体 → 大陆习惯用语简体」转换引擎（OpenCC tw2sp + hk2sp + t2s）
/// - 懒加载 + 线程安全：仅首次转换时构建 Trie，非小说浏览阶段零额外开销
/// - 完整保留原 ios-novel-reader/src/converter.js 的分阶段转换优先级
public final class ChineseConverter: @unchecked Sendable {
    public static let shared: ChineseConverter = {
        let payload = OpenCCDictionaryPayload.loadFromBundle(.main)
            ?? OpenCCDictionaryPayload.loadFromBundle(Bundle(for: ChineseConverter.self))
            ?? .empty
        return ChineseConverter(payload: payload)
    }()

    private let payload: OpenCCDictionaryPayload
    private let lock = NSLock()

    private var normTrie: UnicodeTrie?
    private var segTrie: UnicodeTrie?
    private var regionalPhraseTrie: UnicodeTrie?
    private var regionalVariantTrie: UnicodeTrie?
    private var tsTrie: UnicodeTrie?
    private var tradCharSet: Set<UInt32>?

    public var isDictionaryLoaded: Bool {
        !payload.tsChars.isEmpty
    }

    public init(payload: OpenCCDictionaryPayload) {
        self.payload = payload
    }

    private func ensureCoreLocked() {
        if normTrie == nil {
            normTrie = UnicodeTrie(dictGroup: [payload.norm])
        }
        if tsTrie == nil {
            tsTrie = UnicodeTrie(dictGroup: [payload.tsPhrases, payload.tsChars])
        }
        if segTrie == nil {
            segTrie = UnicodeTrie(dictGroup: [payload.tsPhrases])
        }
        if regionalVariantTrie == nil {
            regionalVariantTrie = UnicodeTrie(dictGroup: [
                payload.twVarPhrasesRev,
                payload.hkVarPhrasesRev,
                payload.twVarRev,
                payload.hkVarRev,
            ])
        }
    }

    private func ensureTw2spLocked() {
        ensureCoreLocked()
        if regionalPhraseTrie == nil {
            // 优先级：精选现代用语补充 > OpenCC 台湾词组 > OpenCC 香港词组
            regionalPhraseTrie = UnicodeTrie(dictGroup: [
                payload.extraModern,
                payload.twPhrasesRev,
                payload.hkPhrasesRev,
            ])
        }
    }

    private func ensureTradCharSetLocked() -> Set<UInt32> {
        if let cached = tradCharSet {
            return cached
        }
        var set = Set<UInt32>()
        set.reserveCapacity(3200)
        for entry in payload.tsChars.split(separator: "|", omittingEmptySubsequences: true) {
            guard let sep = entry.firstIndex(of: " "), sep > entry.startIndex else { continue }
            let src = entry[..<sep]
            let dst = entry[entry.index(after: sep)...]
            if src != dst, src.unicodeScalars.count == 1, let scalar = src.unicodeScalars.first {
                set.insert(scalar.value)
            }
        }
        tradCharSet = set
        return set
    }

    /// 港台弯角引号「」『』（含竖排变体）转大陆弯引号“”‘’
    public static func convertQuotesToMainland(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var out = String.UnicodeScalarView()
        out.reserveCapacity(text.unicodeScalars.count)
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x300C, 0xFE41: // 「 ﹁
                out.append(Unicode.Scalar(0x201C)!) // “
            case 0x300D, 0xFE42: // 」 ﹂
                out.append(Unicode.Scalar(0x201D)!) // ”
            case 0x300E, 0xFE43: // 『 ﹃
                out.append(Unicode.Scalar(0x2018)!) // ‘
            case 0x300F, 0xFE44: // 』 ﹄
                out.append(Unicode.Scalar(0x2019)!) // ’
            default:
                out.append(scalar)
            }
        }
        return String(out)
    }

    /// 文本繁转简主接口
    public func convert(_ text: String, mode: ConvertMode = .tw2sp, convertQuotes: Bool = true) -> String {
        guard !text.isEmpty, mode != .off else { return text }

        let (norm, seg, variant, ts, regional): (UnicodeTrie, UnicodeTrie, UnicodeTrie, UnicodeTrie, UnicodeTrie?) = lock.withLock {
            if mode == .tw2sp {
                ensureTw2spLocked()
                return (normTrie!, segTrie!, regionalVariantTrie!, tsTrie!, regionalPhraseTrie!)
            } else {
                ensureCoreLocked()
                return (normTrie!, segTrie!, regionalVariantTrie!, tsTrie!, nil)
            }
        }

        // Trie 构建后只读，锁外并发安全执行转换
        var result = norm.convert(text)
        if let regional {
            // Step 1: 区域词组直转（台湾/香港习惯用语 -> 大陆习惯用语对应写法）
            result = regional.convert(result)
        }
        // Step 2: 在保护 TSPhrases 词组边界的前提下归一化港台异体字，再执行繁转简
        let segments = seg.segment(result)
        if segments.count == 1 {
            result = ts.convert(variant.convert(segments[0]))
        } else {
            var joined = String()
            joined.reserveCapacity(result.utf8.count)
            for segment in segments {
                joined.append(ts.convert(variant.convert(segment)))
            }
            result = joined
        }

        if convertQuotes {
            result = Self.convertQuotesToMainland(result)
        }
        return result
    }

    /// 批量转换（供内置浏览器 WKWebView 原地繁转简桥接调用）
    public func convertBatch(_ texts: [String], mode: ConvertMode = .tw2sp, convertQuotes: Bool = true) -> [String] {
        guard mode != .off else { return texts }
        return texts.map { convert($0, mode: mode, convertQuotes: convertQuotes) }
    }

    /// 快速检测文本中繁体特有汉字比例（抽样前 3000 个标量）
    public func detectTraditionalStats(_ text: String) -> TraditionalStats {
        guard !text.isEmpty else {
            return TraditionalStats(tradCount: 0, hanCount: 0, ratio: 0)
        }
        let tradSet = lock.withLock { ensureTradCharSetLocked() }
        var tradCount = 0
        var hanCount = 0

        for scalar in text.unicodeScalars.prefix(3000) {
            let value = scalar.value
            if value >= 0x4E00 && value <= 0x9FFF {
                hanCount += 1
                if tradSet.contains(value) {
                    tradCount += 1
                }
            }
        }
        let ratio = hanCount > 0 ? Double(tradCount) / Double(hanCount) : 0
        return TraditionalStats(tradCount: tradCount, hanCount: hanCount, ratio: ratio)
    }
}
