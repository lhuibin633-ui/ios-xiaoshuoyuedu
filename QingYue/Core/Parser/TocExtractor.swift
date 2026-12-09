import Foundation
import SwiftSoup

/// 单页目录解析结果（含正文目录项、完整目录子页链接、下拉分页 URL 列表与「下一页」链接）
public struct TocPageAnalysis: Sendable {
    public let items: [TocItem]
    public let fullTocURL: String?
    public let paginatedURLs: [String]
    public let nextPageURL: String?

    public init(
        items: [TocItem],
        fullTocURL: String? = nil,
        paginatedURLs: [String] = [],
        nextPageURL: String? = nil
    ) {
        self.items = items
        self.fullTocURL = fullTocURL
        self.paginatedURLs = paginatedURLs
        self.nextPageURL = nextPageURL
    }
}

/// 小说目录页章节列表解析引擎（支持多页分页目录、`<select>` 分页下拉框与简介页→完整目录自动跳转）
public enum TocExtractor {
    private static let chapterLinkRegex = NovelExtractor.makeRegex(
        "(第\\s*[零一二三四五六七八九十百千万两兩0-9]+\\s*[章回节節卷话話集幕部篇]|chapter\\s*\\d+|^\\d+[\\.、\\s]+|序章|楔子|引子|尾声|尾聲|番外|终章|終章|大结局|大結局)",
        options: .caseInsensitive
    )

    private static let ignoreLinkTextRegex = NovelExtractor.makeRegex(
        "^(首页|首頁|主页|主頁|上一[章页頁]|下一[章页頁]|目[录錄]|返回|书架|書架|排行|分类|分類|登录|登錄|注册|註冊|搜索|报错|報錯|加入书架|开始阅读|開始閱讀|最新章节|最新章節|更多|展开|展開|收起|尾[页頁]|末[页頁]|查看全部|全部章[节節]|完整目[录錄])$",
        options: .caseInsensitive
    )

    private static let numericChapterURLRegex = NovelExtractor.makeRegex(
        "/\\d+(\\.html?|/)?$",
        options: .caseInsensitive
    )

    private static let fullTocExactTextRegex = NovelExtractor.makeRegex(
        "^(查看全部章[节節]|全部章[节節]|完整目[录錄]|全部目[录錄]|查看完整目[录錄]|查看目[录錄]|更多章[节節]|展开全部章[节節]|展開全部章[節]|展开全部|展開全部|所有章[节節]|章[节節]列表|章[节節]目[录錄]|目[录錄]列表|进入目[录錄]|進入目[錄]|点击查看全部|點擊查看全部|全部章[节節]目[录錄]|all\\s*chapters|full\\s*(catalog|toc|index))$",
        options: .caseInsensitive
    )

    private static let fullTocLooseTextRegex = NovelExtractor.makeRegex(
        "(全部章[节節]|完整目[录錄]|全部目[录錄]|查看全部|更多章[节節]|章[节節]列表|章[节節]目[录錄]|展开全部|展開全部)",
        options: .caseInsensitive
    )

    private static let fullTocHrefHintRegex = NovelExtractor.makeRegex(
        "(/(all|list|catalog|chapters|mulu|indexlist)(/|\\.html?)?$|[?&](all|full)=1)",
        options: .caseInsensitive
    )

    private static let nextTocPageTextRegex = NovelExtractor.makeRegex(
        "^(下[一]?[页頁]|下[一]?[页頁]\\s*[（(]?\\d+/\\d+[）)]?|次[页頁]|next\\s*page|next|›|»|>>|>)$",
        options: .caseInsensitive
    )

    private static let pageOptionTextRegex = NovelExtractor.makeRegex(
        "(第\\s*\\d+\\s*[页頁]|\\d+\\s*[-~—至到]\\s*\\d+|^\\s*\\d+\\s*/\\s*\\d+\\s*$|^\\s*\\d+\\s*$)",
        options: .caseInsensitive
    )

    private static let pageSelectAttrHintRegex = NovelExtractor.makeRegex(
        "(page|index|list|mulu|chapter|jump|select|pagelist)",
        options: .caseInsensitive
    )

    private static let paginationContainerHintRegex = NovelExtractor.makeRegex(
        "(page|pagination|pagelist|listpage|index-container|middle|right|pager|next)",
        options: .caseInsensitive
    )

    private static let onclickURLRegex = NovelExtractor.makeRegex(
        "(?:location\\.href|window\\.location(?:\\.href)?)\\s*=\\s*['\"]([^'\"]+)['\"]",
        options: .caseInsensitive
    )

    private static let containerSelectors: [String] = [
        "#list",
        "#chapterlist",
        "#chapters",
        ".listmain",
        ".chapter-list",
        ".chapter_list",
        ".catalog",
        ".book-list",
        ".mulu",
        ".box_con #list",
        "ul.chapters",
        "ul.chapter",
        "dl",
    ]

    public static func extractToc(fromHTML html: String, baseURL: String) -> [TocItem] {
        analyzeTocPage(fromHTML: html, baseURL: baseURL).items
    }

    public static func extractToc(from doc: Document, baseURL: String) -> [TocItem] {
        analyzeTocPage(from: doc, baseURL: baseURL).items
    }

    public static func analyzeTocPage(fromHTML html: String, baseURL: String) -> TocPageAnalysis {
        guard !html.isEmpty, let doc = try? SwiftSoup.parse(html, baseURL) else {
            return TocPageAnalysis(items: [])
        }
        return analyzeTocPage(from: doc, baseURL: baseURL)
    }

    public static func analyzeTocPage(from doc: Document, baseURL: String) -> TocPageAnalysis {
        let items = extractSinglePageItems(from: doc, baseURL: baseURL)
        let chapterURLSet = Set(items.map { NovelChapter.normalizeURLKey($0.url) ?? $0.url })
        let fullTocURL = extractFullTocURL(in: doc, baseURL: baseURL, chapterURLSet: chapterURLSet)
        let paginatedURLs = extractSelectPaginatedURLs(in: doc, baseURL: baseURL)
        let nextPageURL = extractNextTocPageURL(in: doc, baseURL: baseURL, chapterURLSet: chapterURLSet)
        return TocPageAnalysis(
            items: items,
            fullTocURL: fullTocURL,
            paginatedURLs: paginatedURLs,
            nextPageURL: nextPageURL
        )
    }

    /// 合并多页目录并智能剥离每页顶部重复出现的“最新章节”预览栏
    public static func mergePaginatedTocPages(_ pages: [[TocItem]]) -> [TocItem] {
        let nonEmpty = pages.filter { !$0.isEmpty }
        guard !nonEmpty.isEmpty else { return [] }
        if nonEmpty.count == 1 {
            return deduplicateKeepingLast(nonEmpty[0])
        }

        // 若第 1 页和第 2 页前 15 项里存在相同 URL，说明站点在每页顶部重复渲染了「最新章节」预览区
        let head0 = Set(nonEmpty[0].prefix(15).map { NovelChapter.normalizeURLKey($0.url) ?? $0.url })
        let head1 = Set(nonEmpty[1].prefix(15).map { NovelChapter.normalizeURLKey($0.url) ?? $0.url })
        let repeatedHeaderURLs = head0.intersection(head1)

        var repeatedFallback: [TocItem] = []
        var merged: [TocItem] = []
        var seen = Set<String>()

        for page in nonEmpty {
            // 仅剥离位于页面头部连续/前段出现的重复预览项，保留正文真实位置
            var mainStartIdx = 0
            if !repeatedHeaderURLs.isEmpty {
                var lastHeaderHit = -1
                let scanLimit = min(page.count, 20)
                for idx in 0..<scanLimit {
                    let key = NovelChapter.normalizeURLKey(page[idx].url) ?? page[idx].url
                    if repeatedHeaderURLs.contains(key) {
                        lastHeaderHit = idx
                    }
                }
                if lastHeaderHit >= 0 && lastHeaderHit < page.count - 1 {
                    for idx in 0...lastHeaderHit {
                        let item = page[idx]
                        let key = NovelChapter.normalizeURLKey(item.url) ?? item.url
                        if repeatedHeaderURLs.contains(key) {
                            repeatedFallback.append(item)
                        }
                    }
                    mainStartIdx = lastHeaderHit + 1
                }
            }

            for idx in mainStartIdx..<page.count {
                let item = page[idx]
                let key = NovelChapter.normalizeURLKey(item.url) ?? item.url
                if seen.insert(key).inserted {
                    merged.append(item)
                }
            }
        }

        // 若某些最新章节尚未出现在抓取到的分页正文中，按逆序补到末尾（避免丢失最新章）
        for item in repeatedFallback.reversed() {
            let key = NovelChapter.normalizeURLKey(item.url) ?? item.url
            if seen.insert(key).inserted {
                merged.append(item)
            }
        }

        return merged
    }

    // MARK: - 单页提取

    private static func extractSinglePageItems(from doc: Document, baseURL: String) -> [TocItem] {
        var candidates: [(items: [TocItem], score: Double)] = []

        for selector in containerSelectors {
            guard let containers = try? doc.select(selector) else { continue }
            for container in containers {
                let items = collectChapterLinks(in: container, baseURL: baseURL)
                if items.count >= 5 {
                    candidates.append((items: items, score: Double(items.count) * 1.4))
                }
            }
        }

        let root: Element = doc.body() ?? doc
        let allItems = collectChapterLinks(in: root, baseURL: baseURL)
        candidates.append((items: allItems, score: Double(allItems.count)))

        candidates.sort { $0.score > $1.score }
        let best = candidates.first?.items ?? []
        return deduplicateKeepingLast(best)
    }

    private static func deduplicateKeepingLast(_ items: [TocItem]) -> [TocItem] {
        // 按规范化 URL 去重并保留最后出现的一项（跳过小说站顶部的“最新 9 章”预览区）
        var lastIndexByURL: [String: Int] = [:]
        lastIndexByURL.reserveCapacity(items.count)
        for (index, item) in items.enumerated() {
            let key = NovelChapter.normalizeURLKey(item.url) ?? item.url
            lastIndexByURL[key] = index
        }

        var deduplicated: [TocItem] = []
        deduplicated.reserveCapacity(lastIndexByURL.count)
        for (index, item) in items.enumerated() {
            let key = NovelChapter.normalizeURLKey(item.url) ?? item.url
            if lastIndexByURL[key] == index {
                deduplicated.append(item)
            }
        }
        return deduplicated
    }

    private static func collectChapterLinks(in container: Element, baseURL: String) -> [TocItem] {
        guard let anchors = try? container.select("a[href]") else { return [] }
        var strict: [TocItem] = []
        var loose: [TocItem] = []

        for anchor in anchors {
            let url = NovelExtractor.resolveURL(try? anchor.attr("href"), baseURL: baseURL)
            guard !url.isEmpty else { continue }
            let title = NovelExtractor.normalizeParagraphText((try? anchor.text()) ?? "")
            guard title.count >= 2 && title.count <= 70 else { continue }
            if NovelExtractor.matches(ignoreLinkTextRegex, in: title) { continue }

            if NovelExtractor.matches(chapterLinkRegex, in: title) {
                strict.append(TocItem(title: title, url: url))
            } else if NovelExtractor.matches(numericChapterURLRegex, in: url) {
                loose.append(TocItem(title: title, url: url))
            }
        }

        if strict.count >= 5 || strict.count >= loose.count {
            return strict
        }
        return loose
    }

    // MARK: - 完整目录跳转 & 分页检测

    private static func isSameOrigin(_ a: String, _ b: String) -> Bool {
        guard let ua = URL(string: a), let ub = URL(string: b) else { return false }
        return ua.scheme?.lowercased() == ub.scheme?.lowercased()
            && ua.host?.lowercased() == ub.host?.lowercased()
            && ua.port == ub.port
    }

    private static func extractFullTocURL(
        in doc: Document,
        baseURL: String,
        chapterURLSet: Set<String>
    ) -> String? {
        guard let anchors = try? doc.select("a[href]") else { return nil }
        var bestURL: String?
        var bestScore = 0

        for anchor in anchors {
            let url = NovelExtractor.resolveURL(try? anchor.attr("href"), baseURL: baseURL)
            guard !url.isEmpty,
                  !NovelExtractor.isSameURL(url, baseURL),
                  isSameOrigin(url, baseURL),
                  let parsed = URL(string: url),
                  parsed.path != "/" && !parsed.path.isEmpty else {
                continue
            }
            let key = NovelChapter.normalizeURLKey(url) ?? url
            if chapterURLSet.contains(key) { continue }

            let text = NovelExtractor.normalizeParagraphText((try? anchor.text()) ?? "")
            guard !text.isEmpty && text.count <= 22 else { continue }

            var score = 0
            if NovelExtractor.matches(fullTocExactTextRegex, in: text) {
                score = 100
            } else if NovelExtractor.matches(fullTocLooseTextRegex, in: text) {
                score = 80
            } else if NovelExtractor.matches(fullTocHrefHintRegex, in: url)
                && (text.contains("目录") || text.contains("目錄") || text.contains("章节") || text.contains("章節") || text.contains("全部") || text.contains("更多")) {
                score = 75
            }

            if score > 0 && NovelExtractor.matches(fullTocHrefHintRegex, in: url) {
                score += 15
            }

            if score > bestScore {
                bestScore = score
                bestURL = url
            }
        }
        return bestURL
    }

    private static func extractSelectPaginatedURLs(in doc: Document, baseURL: String) -> [String] {
        guard let selects = try? doc.select("select") else { return [] }
        var bestURLs: [String] = []

        for select in selects {
            guard let options = try? select.select("option") else { continue }
            var urls: [String] = []
            var seen = Set<String>()
            var pageLikeCount = 0

            for option in options {
                let rawVal = ((try? option.attr("value")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let resolved = NovelExtractor.resolveURL(rawVal, baseURL: baseURL)
                guard !resolved.isEmpty, isSameOrigin(resolved, baseURL) else { continue }
                let key = NovelChapter.normalizeURLKey(resolved) ?? resolved
                if seen.insert(key).inserted {
                    urls.append(resolved)
                }
                let label = NovelExtractor.normalizeParagraphText((try? option.text()) ?? "")
                if NovelExtractor.matches(pageOptionTextRegex, in: label) {
                    pageLikeCount += 1
                }
            }

            guard urls.count >= 2 else { continue }

            let attrHint = [
                select.id(),
                (try? select.className()) ?? "",
                (try? select.attr("name")) ?? "",
                (try? select.attr("onchange")) ?? "",
            ].joined(separator: " ")

            let isPageSelect = pageLikeCount * 2 >= urls.count
                || NovelExtractor.matches(pageSelectAttrHintRegex, in: attrHint)

            if isPageSelect && urls.count > bestURLs.count {
                bestURLs = urls
            }
        }

        return bestURLs
    }

    private static func extractNextTocPageURL(
        in doc: Document,
        baseURL: String,
        chapterURLSet: Set<String>
    ) -> String? {
        var candidates: [(url: String, score: Int)] = []

        if let anchors = try? doc.select("a[href]") {
            for anchor in anchors {
                let url = NovelExtractor.resolveURL(try? anchor.attr("href"), baseURL: baseURL)
                guard !url.isEmpty,
                      !NovelExtractor.isSameURL(url, baseURL),
                      isSameOrigin(url, baseURL) else {
                    continue
                }
                let key = NovelChapter.normalizeURLKey(url) ?? url
                if chapterURLSet.contains(key) { continue }

                let text = NovelExtractor.normalizeParagraphText((try? anchor.text()) ?? "")
                guard !text.isEmpty && text.count <= 16 else { continue }
                guard NovelExtractor.matches(nextTocPageTextRegex, in: text) else { continue }

                var score = 80
                if text.contains("下一页") || text.contains("下一頁") || text.contains("下页") || text.contains("下頁") {
                    score += 20
                }
                let parentClass = ((try? anchor.parent()?.className()) ?? "") + " " + ((try? anchor.className()) ?? "")
                if NovelExtractor.matches(paginationContainerHintRegex, in: parentClass) {
                    score += 15
                }
                candidates.append((url: url, score: score))
            }
        }

        if let clickables = try? doc.select("[onclick]") {
            for el in clickables {
                let text = NovelExtractor.normalizeParagraphText((try? el.text()) ?? "")
                guard NovelExtractor.matches(nextTocPageTextRegex, in: text) else { continue }
                let onclick = (try? el.attr("onclick")) ?? ""
                guard let raw = NovelExtractor.firstCapture(onclickURLRegex, in: onclick) else { continue }
                let url = NovelExtractor.resolveURL(raw, baseURL: baseURL)
                guard !url.isEmpty, !NovelExtractor.isSameURL(url, baseURL), isSameOrigin(url, baseURL) else { continue }
                candidates.append((url: url, score: 75))
            }
        }

        candidates.sort { $0.score > $1.score }
        return candidates.first?.url
    }
}
