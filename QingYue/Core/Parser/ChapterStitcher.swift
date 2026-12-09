import Foundation

/// 章节同章分页 URL 识别与自动拼接（例如 ch1.html + ch1_2.html + ch1_3.html -> 完整章节）
public enum ChapterStitcher {
    private static let optionalSuffixRegex = NovelExtractor.makeRegex(
        "^(.*?)(?:[_-](\\d+))?(\\.[a-z0-9]+)?$",
        options: .caseInsensitive
    )
    private static let requiredSuffixRegex = NovelExtractor.makeRegex(
        "^(.*?)[_-](\\d+)(\\.[a-z0-9]+)?$",
        options: .caseInsensitive
    )
    private static let fractionHintRegex = NovelExtractor.makeRegex(
        "[（(]\\s*\\d+\\s*/\\s*\\d+\\s*[）)]"
    )

    private struct PathParts {
        let base: String
        let index: Int
        let ext: String
    }

    private static func originString(_ url: URL) -> String {
        let scheme = (url.scheme ?? "").lowercased()
        let host = (url.host ?? "").lowercased()
        let port = url.port.map { ":\($0)" } ?? ""
        return "\(scheme)://\(host)\(port)"
    }

    private static func queryPageNumber(from comps: URLComponents, defaultValue: Int) -> Int {
        guard let items = comps.queryItems else { return defaultValue }
        if let raw = items.first(where: { $0.name == "page" || $0.name == "p" })?.value,
           let parsed = Int(raw) {
            return parsed
        }
        return defaultValue
    }

    private static func splitBase(_ path: String) -> PathParts {
        let range = NSRange(path.startIndex..., in: path)
        guard let match = optionalSuffixRegex.firstMatch(in: path, options: [], range: range) else {
            return PathParts(base: path, index: 1, ext: "")
        }
        let base = Range(match.range(at: 1), in: path).map { String(path[$0]) } ?? path
        let idx = Range(match.range(at: 2), in: path).flatMap { Int(path[$0]) } ?? 1
        let ext = Range(match.range(at: 3), in: path).map { String(path[$0]) } ?? ""
        return PathParts(base: base, index: idx, ext: ext)
    }

    /// 判断候选 URL 是否属于当前章节的延续子页
    public static func isContinuationPageURL(currentURL: String, candidateURL: String, linkText: String = "") -> Bool {
        guard !currentURL.isEmpty,
              !candidateURL.isEmpty,
              !NovelExtractor.isSameURL(currentURL, candidateURL),
              let cu = URL(string: currentURL),
              let nu = URL(string: candidateURL),
              originString(cu) == originString(nu) else {
            return false
        }

        let trimmedText = linkText.trimmingCharacters(in: .whitespacesAndNewlines)
        if NovelExtractor.matches(NovelExtractor.nextPageTextRegex, in: trimmedText) {
            // 情况 1: ?page=2 或 ?p=2
            if let cc = URLComponents(url: cu, resolvingAgainstBaseURL: false),
               let nc = URLComponents(url: nu, resolvingAgainstBaseURL: false) {
                let cp = queryPageNumber(from: cc, defaultValue: 1)
                let np = queryPageNumber(from: nc, defaultValue: 0)
                if cu.path == nu.path && np == cp + 1 {
                    return true
                }
            }

            // 情况 2: /12345.html -> /12345_2.html 或 /12345-2.html
            let a = splitBase(cu.path)
            let b = splitBase(nu.path)
            if a.base == b.base && a.ext == b.ext && b.index == a.index + 1 {
                return true
            }

            // 情况 3: 按钮显式标注 (1/2) 或 (2/3)
            if NovelExtractor.matches(fractionHintRegex, in: linkText) {
                return true
            }
        }

        // 即使按钮文案写「下一章」，但 URL 明确呈现当前章 _2 / -2 延续特征
        let curRange = NSRange(cu.path.startIndex..., in: cu.path)
        let nextRange = NSRange(nu.path.startIndex..., in: nu.path)
        if let mCur = optionalSuffixRegex.firstMatch(in: cu.path, options: [], range: curRange),
           let mNext = requiredSuffixRegex.firstMatch(in: nu.path, options: [], range: nextRange) {
            let curBase = Range(mCur.range(at: 1), in: cu.path).map { String(cu.path[$0]) } ?? ""
            let nextBase = Range(mNext.range(at: 1), in: nu.path).map { String(nu.path[$0]) } ?? ""
            let curExt = Range(mCur.range(at: 3), in: cu.path).map { String(cu.path[$0]) } ?? ""
            let nextExt = Range(mNext.range(at: 3), in: nu.path).map { String(nu.path[$0]) } ?? ""
            if curBase == nextBase && curExt == nextExt {
                let curIdx = Range(mCur.range(at: 2), in: cu.path).flatMap { Int(cu.path[$0]) } ?? 1
                let nextIdx = Range(mNext.range(at: 2), in: nu.path).flatMap { Int(nu.path[$0]) } ?? -1
                if nextIdx == curIdx + 1 {
                    return true
                }
            }
        }

        return false
    }

    public typealias PageFetcher = @Sendable (_ url: String) async throws -> (html: String, finalURL: String, charset: String)

    /// 自动拼接同章分页（最多拼接 maxSubpages 页；抓取失败时安全退回把子页作为下一章链接）
    public static func stitchSubpages(
        initialChapter: NovelChapter,
        customFilters: [String] = [],
        maxSubpages: Int = 8,
        fetchPage: PageFetcher
    ) async -> NovelChapter {
        guard !initialChapter.nextPageURL.isEmpty else { return initialChapter }

        var mergedBlocks = initialChapter.blocks
        var visited: Set<String> = [NovelChapter.normalizeURLKey(initialChapter.url) ?? initialChapter.url]
        var cursorURL = initialChapter.nextPageURL
        var lastNextURL = initialChapter.nextURL
        var lastTocURL = initialChapter.tocURL
        var pages = max(1, initialChapter.stitchedPages)

        while !cursorURL.isEmpty && pages < maxSubpages {
            let key = NovelChapter.normalizeURLKey(cursorURL) ?? cursorURL
            if visited.contains(key) { break }
            visited.insert(key)

            do {
                let fetched = try await fetchPage(cursorURL)
                let resolvedURL = fetched.finalURL.isEmpty ? cursorURL : fetched.finalURL
                guard let sub = NovelExtractor.extractChapter(
                    fromHTML: fetched.html,
                    url: resolvedURL,
                    charset: fetched.charset,
                    customFilters: customFilters
                ), !sub.blocks.isEmpty else {
                    break
                }

                // 去除子页可能与前页重叠的重复首段
                var startIdx = 0
                if let tail = mergedBlocks.last?.textValue,
                   let head = sub.blocks.first?.textValue,
                   tail == head {
                    startIdx = 1
                }
                if startIdx < sub.blocks.count {
                    mergedBlocks.append(contentsOf: sub.blocks[startIdx...])
                }

                if !sub.nextURL.isEmpty { lastNextURL = sub.nextURL }
                if !sub.tocURL.isEmpty { lastTocURL = sub.tocURL }
                cursorURL = sub.nextPageURL
                pages += 1
            } catch {
                lastNextURL = cursorURL
                break
            }
        }

        var textCharCount = 0
        var cnCount = 0
        for block in mergedBlocks {
            if case .text(let text) = block {
                textCharCount += text.count
                cnCount += NovelExtractor.countChinese(text)
            }
        }

        var stitched = initialChapter
        stitched.blocks = mergedBlocks
        stitched.nextURL = lastNextURL
        stitched.nextPageURL = ""
        stitched.tocURL = lastTocURL
        stitched.stitchedPages = pages
        stitched.textCharCount = textCharCount
        stitched.cnCount = cnCount
        return stitched
    }
}
