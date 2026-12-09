import Foundation
import SwiftSoup

/// 小说目录页章节列表解析引擎（移植自 ios-novel-reader/src/toc.js）
public enum TocExtractor {
    private static let chapterLinkRegex = NovelExtractor.makeRegex(
        "(第\\s*[零一二三四五六七八九十百千万两兩0-9]+\\s*[章回节節卷话話集幕部篇]|chapter\\s*\\d+|^\\d+[\\.、\\s]+|序章|楔子|引子|尾声|尾聲|番外|终章|終章|大结局|大結局)",
        options: .caseInsensitive
    )

    private static let ignoreLinkTextRegex = NovelExtractor.makeRegex(
        "^(首页|首頁|主页|主頁|上一[章页頁]|下一[章页頁]|目[录錄]|返回|书架|書架|排行|分类|分類|登录|登錄|注册|註冊|搜索|报错|報錯|加入书架|开始阅读|開始閱讀|最新章节|最新章節|更多|展开|展開|收起)$",
        options: .caseInsensitive
    )

    private static let numericChapterURLRegex = NovelExtractor.makeRegex(
        "/\\d+(\\.html?|/)?$",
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
        guard !html.isEmpty, let doc = try? SwiftSoup.parse(html, baseURL) else { return [] }
        return extractToc(from: doc, baseURL: baseURL)
    }

    public static func extractToc(from doc: Document, baseURL: String) -> [TocItem] {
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

        // 按 URL 去重并保留最后出现的一项（跳过小说站顶部的“最新 9 章”预览区）
        var lastIndexByURL: [String: Int] = [:]
        lastIndexByURL.reserveCapacity(best.count)
        for (index, item) in best.enumerated() {
            lastIndexByURL[item.url] = index
        }

        var deduplicated: [TocItem] = []
        deduplicated.reserveCapacity(lastIndexByURL.count)
        for (index, item) in best.enumerated() where lastIndexByURL[item.url] == index {
            deduplicated.append(item)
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
}
