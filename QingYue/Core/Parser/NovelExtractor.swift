import Foundation
import SwiftSoup

/// 网页小说智能识别、正文提取、反爬隐藏过滤、广告净化与导航链接解析引擎
/// 完整移植自 ios-novel-reader/src/extractor.js
public enum NovelExtractor {
    public static let knownContentSelectors: [String] = [
        "#chaptercontent",
        "#chapterContent",
        "#BookText",
        "#booktext",
        "#TextContent",
        "#htmlContent",
        "#clickeye_content",
        "#read-content",
        "#nr1",
        "#nr",
        "#content",
        "#txt",
        ".txtnav",
        ".read-content",
        ".chapter-content",
        ".chapter_content",
        ".novel-content",
        ".book-content",
        ".article-content",
        ".text-content",
        ".yd_text2",
        ".showtxt",
        ".readmain",
        ".txtbox",
        ".content_read .box_con #content",
        ".read-section",
        ".novel-text",
        ".userstuff",
        "[itemprop=\"articleBody\"]",
        "article .content",
        "article",
    ]

    public static let removeSelectors: [String] = [
        "script",
        "style",
        "noscript",
        "iframe",
        "ins",
        "object",
        "embed",
        "form",
        "button",
        "input",
        "select",
        "textarea",
        "nav",
        "footer",
        "aside",
        "svg",
        ".ads",
        ".ad",
        ".advert",
        ".advertisement",
        "[class*=\"google-auto\"]",
        "[id*=\"google_ads\"]",
        "[class*=\"ad-wrap\"]",
        "[class*=\"ad_box\"]",
        ".tuijian",
        ".recommend",
        ".chapter-nav",
        ".bottem",
        ".bottem1",
        ".bottem2",
        ".page_chapter",
        ".readinline",
        ".copyright",
        ".posterror",
        ".share",
        ".comment",
        ".comments",
        ".breadcrumb",
        ".bookname",
        ".con_top",
        ".path",
        ".nav-bar",
        ".txtinfo",
        ".hide720",
        "#qingyue-reader-host",
        "[data-qy-hidden=\"1\"]",
    ]

    private static let negativeClassRegex = makeRegex(
        "comment|reply|footer|header|nav|sidebar|menu|banner|recommend|tuijian|hot|list|catalog|mulu|rank|copyright|share|login|modal|popup|toast|ad[-_]?box|advert",
        options: .caseInsensitive
    )

    private static let positiveClassRegex = makeRegex(
        "content|chapter|novel|read|txt|text|article|story|book|body|nr|section|userstuff",
        options: .caseInsensitive
    )

    public static let chapterTitleRegex = makeRegex(
        "(第\\s*[零一二三四五六七八九十百千万两兩0-9]+\\s*[章回节節卷话話集幕部篇]|chapter\\s*\\d+|序章|楔子|引子|尾声|尾聲|番外|后记|後記|终章|終章|大结局|大結局)",
        options: .caseInsensitive
    )

    /// 绝对垃圾广告句（无论长度）
    private static let hardNoisePatterns: [NSRegularExpression] = [
        makeRegex("天才一[秒分][记記]住", options: .caseInsensitive),
        makeRegex("[请請][记記]住本[书書站].{0,12}(域名|网址|網址)", options: .caseInsensitive),
        makeRegex("本[章页頁]未完[,，、\\s]*[请請][点點][击擊]下一[页頁]", options: .caseInsensitive),
        makeRegex("未完待[续續][,，、\\s]*[请請][点點][击擊]下一[页頁]", options: .caseInsensitive),
        makeRegex("小主[，,][这這][个個]章[节節][后後]面[还還]有哦", options: .caseInsensitive),
        makeRegex("手[机機]版[阅閱][读讀][网網]址", options: .caseInsensitive),
        makeRegex("最新章[节節][请請][访訪][问問]", options: .caseInsensitive),
        makeRegex("本站所有小[说說][为為][转轉][载載]作品", options: .caseInsensitive),
        makeRegex("喜[欢歡]《?.{1,30}》?[请請]大家收藏", options: .caseInsensitive),
        makeRegex("一秒[记記]住.{0,20}(提供|精彩|小[说說])", options: .caseInsensitive),
        makeRegex("[无無][弹彈]窗.{0,12}最快更新", options: .caseInsensitive),
        makeRegex("最快更新.{0,12}[无無][弹彈]窗", options: .caseInsensitive),
    ]

    /// 短行推广/导航提示句（仅在行长 < 130 字符时过滤，避免误伤正常剧情对话）
    private static let shortNoisePatterns: [NSRegularExpression] = [
        makeRegex("^[（(【\\[]?\\s*(求推荐票|求推薦票|求月票|求订阅|求訂閱|求收藏|求打赏|求打賞|求鲜花|求評價票|求评价票|投推荐票|投推薦票|加入书签|加入書籤|加入书架|加入書架|章节报错|章節報錯|举报错误|舉報錯誤|返回目录|返回目錄|上一章|下一章|下一页|下一頁)", options: .caseInsensitive),
        makeRegex("(记住本站|記住本站|请收藏本站|請收藏本站|收藏本站|笔趣阁|筆趣閣|顶点小说|頂點小說|飘天文学|飄天文學|69书吧|69書吧|UU看书|UU看書|黄金屋|黃金屋|无弹窗|無彈窗|最快更新|免费阅读|免費閱讀|全文阅读|全文閱讀)", options: .caseInsensitive),
        makeRegex("(https?://|www\\.|m\\.)[a-z0-9-]+\\.[a-z]{2,}", options: .caseInsensitive),
        makeRegex("^[（(]?(ps|p\\.s\\.|作者有[话話]要[说說]|温馨提示|溫馨提示)[:：]?\\s*$", options: .caseInsensitive),
        makeRegex("^上一[章页頁]\\s*[|/｜·\\-]?\\s*(目[录錄]|返回目[录錄])\\s*[|/｜·\\-]?\\s*下一[章页頁]$", options: .caseInsensitive),
        makeRegex("^第?\\s*\\d+\\s*/\\s*\\d+\\s*[页頁]$"),
        makeRegex("^(推荐阅读|推薦閱讀|相关推荐|相關推薦|热门小说|熱門小說|猜你喜欢|猜你喜歡)[:：]?$"),
    ]

    public static let nextPageTextRegex = makeRegex(
        "^(下[一]?[页頁]|下[一]?[页頁]\\s*[（(]?\\d+/\\d+[）)]?|继续阅读|繼續閱讀|次[页頁])$",
        options: .caseInsensitive
    )

    private static let nextChapterTextRegex = makeRegex(
        "^(下[一]?[章回节節话話集]|下章|下一篇|next\\s*chapter|next|→|››|>>|»)$",
        options: .caseInsensitive
    )

    private static let prevChapterTextRegex = makeRegex(
        "^(上[一]?[章回节節话話集]|上章|上一篇|上[一]?[页頁]|prev(ious)?\\s*(chapter)?|prev|←|‹‹|<<|«)$",
        options: .caseInsensitive
    )

    private static let tocTextRegex = makeRegex(
        "^(目[录錄]|章[节節]目[录錄]|返回目[录錄]|回目[录錄]|返回[书書][页頁]|[书書][页頁]|全部章[节節]|章[节節]列表|[书書]籍[详詳]情|返回[书書]籍|toc|index|contents)$",
        options: .caseInsensitive
    )

    private static let hiddenStylePatterns: [NSRegularExpression] = [
        makeRegex("display\\s*:\\s*none"),
        makeRegex("visibility\\s*:\\s*hidden"),
        makeRegex("opacity\\s*:\\s*0(?:\\.0+)?(?:\\s*;|\\s*$)"),
        makeRegex("font-size\\s*:\\s*0(?:px|em|rem|pt)?(?:\\s*;|\\s*$)"),
        makeRegex("text-indent\\s*:\\s*-\\d{3,}"),
        makeRegex("left\\s*:\\s*-\\d{3,}"),
    ]

    private static let dividerOnlyRegex = makeRegex("^[\\s\\-_=*~·•.。…—]+$")
    private static let titleSplitRegex = makeRegex("[\\s]*[-_|｜–—]+[\\s]*")
    private static let titlePageSuffixRegex = makeRegex("\\s*[（(]\\s*\\d+\\s*/\\s*\\d+\\s*[）)]\\s*$")
    private static let titleSiteSuffixRegex = makeRegex("\\s*[-_|｜]\\s*(最新章节|全文阅读|无弹窗|笔趣阁|筆趣閣).*$", options: .caseInsensitive)
    private static let crumbIgnoreRegex = makeRegex("^(首页|首頁|主页|主頁|阅读记录|閱讀記錄|书架|書架|我的书架|我的書架|历史记录|歷史記錄|最近阅读|最近閱讀|登录|登錄|注册|註冊|搜索|玄幻|奇幻|武侠|仙侠|都市|言情|科幻|历史|军事|游戏|网游|轻小说|其他|排行|书库|分類|分类)$", options: .caseInsensitive)
    private static let siteWordRegex = makeRegex("小[说說][网網]|笔趣阁|筆趣閣|阅读|閱讀|在线|在線", options: .caseInsensitive)
    private static let nextChapterLooseRegex = makeRegex("下一[章回节節话話]")
    private static let prevChapterLooseRegex = makeRegex("上一[章回节節话話]")
    private static let tocLooseRegex = makeRegex("(章[节節]目[录錄]|返回目[录錄]|返回[书書][页頁])")
    private static let nextIdClassRegex = makeRegex("next|xiayizhang|pb_next", options: .caseInsensitive)
    private static let prevIdClassRegex = makeRegex("prev|shangyizhang|pb_prev", options: .caseInsensitive)
    private static let tocIdClassRegex = makeRegex("mulu|toc|index|list|pb_mulu", options: .caseInsensitive)
    private static let onclickURLRegex = makeRegex("(?:location\\.href|window\\.location)\\s*=\\s*['\"]([^'\"]+)['\"]", options: .caseInsensitive)
    private static let scriptNextRegex = makeRegex("\\b(?:next_page|nextpage|next_url|nextChapterUrl)\\s*=\\s*['\"]([^'\"]+)['\"]", options: .caseInsensitive)
    private static let scriptPrevRegex = makeRegex("\\b(?:prev_page|preview_page|prevpage|prev_url)\\s*=\\s*['\"]([^'\"]+)['\"]", options: .caseInsensitive)
    private static let scriptTocRegex = makeRegex("\\b(?:index_page|toc_url|book_url|mulu_url)\\s*=\\s*['\"]([^'\"]+)['\"]", options: .caseInsensitive)
    private static let gifDataURIRegex = makeRegex("^data:image/gif", options: .caseInsensitive)
    private static let blockedSchemeRegex = makeRegex("^(javascript|mailto|tel):", options: .caseInsensitive)
    private static let compareStripRegex = makeRegex("[\\s\\-_|｜:：·()（）【】\\[\\]]+")

    private static let blockTags: Set<String> = [
        "P", "DIV", "LI", "BLOCKQUOTE", "SECTION", "ARTICLE",
        "H1", "H2", "H3", "H4", "H5", "H6", "TR", "DT", "DD",
    ]

    private static let containerTags: Set<String> = ["DIV", "ARTICLE", "SECTION", "MAIN"]
    private static let excludedCandidateTags: Set<String> = ["BODY", "HTML", "HEAD", "NAV", "FOOTER", "HEADER"]

    private static let chinesePunctSet: Set<UInt32> = Set(
        "，。！？；：「」『』“”‘’…—、".unicodeScalars.map(\.value)
    )

    // MARK: - Helpers

    static func makeRegex(_ pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression {
        // 全部内置正则为编译期常量，确保模式合法
        try! NSRegularExpression(pattern: pattern, options: options)
    }

    static func matches(_ regex: NSRegularExpression, in text: String) -> Bool {
        let range = NSRange(text.startIndex..., in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }

    static func firstCapture(_ regex: NSRegularExpression, in text: String, group: Int = 1) -> String? {
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              group < match.numberOfRanges,
              let swiftRange = Range(match.range(at: group), in: text) else {
            return nil
        }
        return String(text[swiftRange])
    }

    public static func countChinese(_ text: String) -> Int {
        var count = 0
        for scalar in text.unicodeScalars where scalar.value >= 0x4E00 && scalar.value <= 0x9FFF {
            count += 1
        }
        return count
    }

    private static func countChinesePunct(_ text: String) -> Int {
        var count = 0
        for scalar in text.unicodeScalars where chinesePunctSet.contains(scalar.value) {
            count += 1
        }
        return count
    }

    public static func isHiddenElement(_ element: Element) -> Bool {
        if element.hasAttr("hidden") { return true }
        if ((try? element.attr("aria-hidden")) ?? "").lowercased() == "true" { return true }
        if ((try? element.attr("data-qy-hidden")) ?? "") == "1" { return true }
        let style = ((try? element.attr("style")) ?? "").lowercased()
        guard !style.isEmpty else { return false }
        for regex in hiddenStylePatterns {
            if matches(regex, in: style) {
                return true
            }
        }
        return false
    }

    private static func getLinkTextLength(_ element: Element) -> Int {
        guard let links = try? element.select("a") else { return 0 }
        var total = 0
        for link in links {
            let txt = ((try? link.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            total += txt.count
        }
        return total
    }

    private static func scoreContentCandidate(_ element: Element) -> Double {
        let tag = element.tagName().uppercased()
        if excludedCandidateTags.contains(tag) { return -1 }
        if isHiddenElement(element) { return -1 }

        let rawText = ((try? element.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let totalLen = rawText.count
        if totalLen < 120 { return -1 }

        let cnCount = countChinese(rawText)
        if cnCount < 80 { return -1 }

        let linkLen = getLinkTextLength(element)
        let linkRatio = Double(linkLen) / Double(max(totalLen, 1))
        if linkRatio > 0.35 { return -1 }

        let pureCn = Double(max(0, cnCount - Int((Double(linkLen) * 0.8).rounded())))
        let punctCount = Double(countChinesePunct(rawText))
        let pCount = (try? element.select("p").size()) ?? 0
        let brCount = (try? element.select("br").size()) ?? 0
        let paraSignal = Double(min(pCount + brCount / 2, 120))

        var score = pureCn + punctCount * 4.0 + paraSignal * 18.0
        score *= 1.0 - linkRatio * 1.8

        let idStr = element.id()
        let classStr = (try? element.className()) ?? ""
        let idClass = "\(idStr) \(classStr)"
        if matches(positiveClassRegex, in: idClass) { score *= 1.35 }
        if matches(negativeClassRegex, in: idClass) { score *= 0.25 }

        let aCount = (try? element.select("a").size()) ?? 0
        if aCount > 15 && pureCn / Double(aCount) < 60.0 {
            score *= 0.15
        }

        return score
    }

    public static func findContentElement(in doc: Document) -> Element? {
        var bestEl: Element?
        var bestScore: Double = -1

        // 1. 优先检验常见小说站选择器
        for selector in knownContentSelectors {
            guard let matches = try? doc.select(selector) else { continue }
            for el in matches {
                let sc = scoreContentCandidate(el)
                if sc > 0 {
                    let boosted = sc * 1.25
                    if boosted > bestScore {
                        bestScore = boosted
                        bestEl = el
                    }
                }
            }
        }

        if let found = bestEl, bestScore >= 600 {
            return refineDeepestContainer(found)
        }

        // 2. 通用中文正文密度打分扫描
        if let candidates = try? doc.select("div, article, section, main, td") {
            for el in candidates {
                let sc = scoreContentCandidate(el)
                if sc > bestScore {
                    bestScore = sc
                    bestEl = el
                }
            }
        }

        return bestEl.map { refineDeepestContainer($0) }
    }

    private static func refineDeepestContainer(_ element: Element) -> Element {
        var current = element
        let baseCn = countChinese((try? current.text()) ?? "")
        var changed = true
        while changed {
            changed = false
            for child in current.children() {
                if !containerTags.contains(child.tagName().uppercased()) { continue }
                let childCn = countChinese((try? child.text()) ?? "")
                if Double(childCn) >= Double(baseCn) * 0.85 && scoreContentCandidate(child) > 0 {
                    current = child
                    changed = true
                    break
                }
            }
        }
        return current
    }

    // MARK: - 广告与净化过滤

    public static func compileCustomFilters(_ rawFilters: [String]) -> [NSRegularExpression] {
        var compiled: [NSRegularExpression] = []
        for raw in rawFilters {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if trimmed.hasPrefix("/"),
               let lastSlash = trimmed.lastIndex(of: "/"),
               lastSlash > trimmed.startIndex {
                let bodyStart = trimmed.index(after: trimmed.startIndex)
                let body = String(trimmed[bodyStart..<lastSlash])
                let flagsStr = String(trimmed[trimmed.index(after: lastSlash)...])
                var opts: NSRegularExpression.Options = []
                if flagsStr.isEmpty || flagsStr.contains("i") { opts.insert(.caseInsensitive) }
                if flagsStr.contains("m") { opts.insert(.anchorsMatchLines) }
                if flagsStr.contains("s") { opts.insert(.dotMatchesLineSeparators) }
                if let regex = try? NSRegularExpression(pattern: body, options: opts) {
                    compiled.append(regex)
                    continue
                }
            }
            let escaped = NSRegularExpression.escapedPattern(for: trimmed)
            if let regex = try? NSRegularExpression(pattern: escaped, options: .caseInsensitive) {
                compiled.append(regex)
            }
        }
        return compiled
    }

    public static func isNoiseParagraph(_ line: String, customRegexes: [NSRegularExpression] = []) -> Bool {
        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return true }
        if matches(dividerOnlyRegex, in: text) { return true }

        for regex in hardNoisePatterns where matches(regex, in: text) {
            return true
        }
        if text.count < 130 {
            for regex in shortNoisePatterns where matches(regex, in: text) {
                return true
            }
        }
        for regex in customRegexes where matches(regex, in: text) {
            return true
        }
        return false
    }

    public static func normalizeParagraphText(_ text: String) -> String {
        guard !text.isEmpty else { return "" }
        var result = String.UnicodeScalarView()
        result.reserveCapacity(text.unicodeScalars.count)
        var lastWasSpace = false

        for scalar in text.unicodeScalars {
            let v = scalar.value
            if v == 0x0D { continue } // \r
            if v == 0x20 || v == 0x09 || v == 0x0B || v == 0x0C || v == 0x00A0 || v == 0x3000 {
                if !lastWasSpace {
                    result.append(Unicode.Scalar(0x20)!)
                    lastWasSpace = true
                }
            } else {
                result.append(scalar)
                lastWasSpace = false
            }
        }
        return String(result).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizeForCompare(_ text: String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        return compareStripRegex
            .stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "")
            .lowercased()
    }

    private static func safeRemove(_ elements: Elements) {
        for el in elements where el.parent() != nil {
            try? el.remove()
        }
    }

    public static func extractCleanBlocks(
        from contentEl: Element,
        baseURL: String,
        chapterTitle: String = "",
        customFilters: [String] = []
    ) -> [ContentBlock] {
        guard let outerHTML = try? contentEl.outerHtml(),
              let fragmentDoc = try? SwiftSoup.parseBodyFragment(outerHTML, baseURL),
              let clone = fragmentDoc.body() else {
            return []
        }

        // 1. 移除常见干扰节点
        for selector in removeSelectors {
            if let nodes = try? clone.select(selector) {
                safeRemove(nodes)
            }
        }

        // 2. 移除行内及预标记的隐藏反爬节点
        if let allNodes = try? clone.select("*") {
            for el in allNodes where el.parent() != nil && el != clone {
                if isHiddenElement(el) {
                    try? el.remove()
                }
            }
        }

        // 3. 移除纯导航型短链接段落
        if let containers = try? clone.select("p, div") {
            for el in containers where el.parent() != nil && el != clone {
                let aCount = (try? el.select("a").size()) ?? 0
                if aCount > 0 {
                    let txt = ((try? el.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let linkLen = getLinkTextLength(el)
                    if !txt.isEmpty && txt.count < 120 && Double(linkLen) / Double(txt.count) > 0.7 {
                        try? el.remove()
                    }
                }
            }
        }

        var rawBlocks: [ContentBlock] = []
        var buffer = ""

        func flushBuffer() {
            guard !buffer.isEmpty else { return }
            for rawLine in buffer.split(separator: "\n", omittingEmptySubsequences: false) {
                let clean = normalizeParagraphText(String(rawLine))
                if !clean.isEmpty {
                    rawBlocks.append(.text(clean))
                }
            }
            buffer.removeAll(keepingCapacity: true)
        }

        func walk(_ node: Node) {
            if let textNode = node as? TextNode {
                buffer.append(textNode.getWholeText())
                return
            }
            guard let el = node as? Element else { return }
            let tag = el.tagName().uppercased()
            if tag == "BR" {
                buffer.append("\n")
                return
            }
            if tag == "IMG" {
                let dataOriginal = ((try? el.attr("data-original")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let dataSrc = ((try? el.attr("data-src")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let src = ((try? el.attr("src")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let rawSrc = !dataOriginal.isEmpty ? dataOriginal : (!dataSrc.isEmpty ? dataSrc : src)
                if !rawSrc.isEmpty && !matches(gifDataURIRegex, in: rawSrc) {
                    let resolved = resolveURL(rawSrc, baseURL: baseURL)
                    if !resolved.isEmpty {
                        flushBuffer()
                        let alt = ((try? el.attr("alt")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        rawBlocks.append(.image(src: resolved, alt: alt))
                    }
                }
                return
            }
            let isBlock = blockTags.contains(tag)
            if isBlock { flushBuffer() }
            for child in el.getChildNodes() {
                walk(child)
            }
            if isBlock { flushBuffer() }
        }

        walk(clone)
        flushBuffer()

        let customRegexes = compileCustomFilters(customFilters)
        let normalizedTitle = normalizeForCompare(chapterTitle)
        var filtered: [ContentBlock] = []
        filtered.reserveCapacity(rawBlocks.count)
        var prevText = ""

        for block in rawBlocks {
            switch block {
            case .image:
                filtered.append(block)
            case .text(let line):
                // 过滤正文开头重复出现的章节标题
                if filtered.isEmpty && !normalizedTitle.isEmpty {
                    let normLine = normalizeForCompare(line)
                    if normLine == normalizedTitle
                        || (normLine.count < 85 && min(normLine.count, normalizedTitle.count) > 4
                            && (normalizedTitle.contains(normLine) || normLine.contains(normalizedTitle))) {
                        continue
                    }
                }
                if isNoiseParagraph(line, customRegexes: customRegexes) {
                    continue
                }
                // 去除相邻重复段落
                if line == prevText && line.count > 10 {
                    continue
                }
                prevText = line
                filtered.append(.text(line))
            }
        }

        return filtered
    }

    // MARK: - 标题与书名提取

    private static func splitTitleParts(_ rawTitle: String) -> [String] {
        let range = NSRange(rawTitle.startIndex..., in: rawTitle)
        let sentinel = "\u{001F}"
        let replaced = titleSplitRegex.stringByReplacingMatches(in: rawTitle, options: [], range: range, withTemplate: sentinel)
        return replaced
            .components(separatedBy: sentinel)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func cleanTitleSuffix(_ title: String) -> String {
        var result = title
        let r1 = NSRange(result.startIndex..., in: result)
        result = titlePageSuffixRegex.stringByReplacingMatches(in: result, options: [], range: r1, withTemplate: "")
        let r2 = NSRange(result.startIndex..., in: result)
        result = titleSiteSuffixRegex.stringByReplacingMatches(in: result, options: [], range: r2, withTemplate: "")
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func extractChapterTitle(in doc: Document, contentEl: Element?) -> String {
        let selectors = [
            ".bookname h1",
            ".txtnav h1",
            ".chapter-title",
            ".title h1",
            "h1.title",
            "article h1",
            "h1",
            ".bookname h2",
            "h2.title",
            ".title",
        ]
        var candidates: [String] = []
        for selector in selectors {
            if let el = try? doc.select(selector).first() {
                let text = normalizeParagraphText((try? el.text()) ?? "")
                if text.count >= 2 && text.count <= 90 {
                    candidates.append(text)
                }
            }
        }

        if let preferred = candidates.first(where: { matches(chapterTitleRegex, in: $0) }) {
            return cleanTitleSuffix(preferred)
        }
        if let first = candidates.first {
            return cleanTitleSuffix(first)
        }

        let docTitle = normalizeParagraphText((try? doc.title()) ?? "")
        if !docTitle.isEmpty {
            let parts = splitTitleParts(docTitle)
            if let chapPart = parts.first(where: { matches(chapterTitleRegex, in: $0) }) {
                return chapPart
            }
            if let first = parts.first {
                return first
            }
        }

        if let contentEl {
            let firstLine = normalizeParagraphText(
                ((try? contentEl.text()) ?? "").components(separatedBy: "\n").first ?? ""
            )
            if !firstLine.isEmpty && firstLine.count <= 50 && matches(chapterTitleRegex, in: firstLine) {
                return firstLine
            }
        }

        return "当前章节"
    }

    public static func extractBookTitle(in doc: Document, baseURL: String, chapterTitle: String = "") -> String {
        let metaSelectors = [
            "meta[property=\"og:novel:book_name\"]",
            "meta[property=\"og:title\"]",
            "meta[name=\"og:novel:book_name\"]",
        ]
        for selector in metaSelectors {
            if let meta = try? doc.select(selector).first() {
                let val = normalizeParagraphText((try? meta.attr("content")) ?? "")
                if !val.isEmpty && val.count <= 45 && !matches(chapterTitleRegex, in: val) {
                    return val
                }
            }
        }

        let crumbSelectors = [".con_top a", ".breadcrumb a", ".path a", ".bread a", ".nav a"]
        for selector in crumbSelectors {
            if let links = try? doc.select(selector).array(), links.count >= 2 {
                for link in links.reversed() {
                    let text = normalizeParagraphText((try? link.text()) ?? "")
                    if text.count >= 2
                        && text.count <= 35
                        && !matches(crumbIgnoreRegex, in: text)
                        && !matches(chapterTitleRegex, in: text) {
                        return text
                    }
                }
            }
        }

        let docTitle = normalizeParagraphText((try? doc.title()) ?? "")
        let parts = splitTitleParts(docTitle)
        let normChap = normalizeForCompare(chapterTitle)
        for part in parts {
            let normPart = normalizeForCompare(part)
            if normPart.isEmpty || normPart == normChap || normChap.contains(normPart) { continue }
            if part.count >= 2 && part.count <= 35 && !matches(siteWordRegex, in: part) {
                return part
            }
        }

        return URL(string: baseURL)?.host ?? "网页小说"
    }

    // MARK: - URL 处理与导航识别

    public static func resolveURL(_ href: String?, baseURL: String) -> String {
        guard let href else { return "" }
        let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "#", !matches(blockedSchemeRegex, in: trimmed) else {
            return ""
        }
        let base = URL(string: baseURL)
        if let resolved = URL(string: trimmed, relativeTo: base)?.absoluteURL {
            return resolved.absoluteString
        }
        if let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed),
           let resolved = URL(string: encoded, relativeTo: base)?.absoluteURL {
            return resolved.absoluteString
        }
        return ""
    }

    public static func isSameURL(_ lhs: String, _ rhs: String) -> Bool {
        guard !lhs.isEmpty, !rhs.isEmpty else { return false }
        if var c1 = URLComponents(string: lhs), var c2 = URLComponents(string: rhs) {
            c1.fragment = nil
            c2.fragment = nil
            return c1.string == c2.string
        }
        return lhs == rhs
    }

    public static func extractNavLinks(in doc: Document, baseURL: String) -> NavLinks {
        struct ScoredLink {
            let url: String
            let score: Int
        }

        var nextPageURL = ""
        var nextCandidates: [ScoredLink] = []
        var prevCandidates: [ScoredLink] = []
        var tocCandidates: [ScoredLink] = []

        if let anchors = try? doc.select("a[href]") {
            for anchor in anchors {
                let rawHref = try? anchor.attr("href")
                let url = resolveURL(rawHref, baseURL: baseURL)
                if url.isEmpty || isSameURL(url, baseURL) { continue }

                let anchorText = (try? anchor.text()) ?? ""
                let titleAttr = (try? anchor.attr("title")) ?? ""
                let text = normalizeParagraphText(!anchorText.isEmpty ? anchorText : titleAttr)
                if text.isEmpty || text.count > 24 { continue }

                let idClass = "\(anchor.id()) \((try? anchor.className()) ?? "")".lowercased()

                if ChapterStitcher.isContinuationPageURL(currentURL: baseURL, candidateURL: url, linkText: text) {
                    if nextPageURL.isEmpty { nextPageURL = url }
                    continue
                }

                if matches(nextPageTextRegex, in: text) {
                    nextCandidates.append(ScoredLink(url: url, score: 85))
                } else if matches(nextChapterTextRegex, in: text) || matches(nextChapterLooseRegex, in: text) {
                    var score = matches(nextChapterTextRegex, in: text) ? 100 : 75
                    if matches(nextIdClassRegex, in: idClass) { score += 20 }
                    nextCandidates.append(ScoredLink(url: url, score: score))
                } else if matches(prevChapterTextRegex, in: text) || matches(prevChapterLooseRegex, in: text) {
                    var score = matches(prevChapterTextRegex, in: text) ? 100 : 75
                    if matches(prevIdClassRegex, in: idClass) { score += 20 }
                    prevCandidates.append(ScoredLink(url: url, score: score))
                } else if matches(tocTextRegex, in: text) || matches(tocLooseRegex, in: text) {
                    var score = matches(tocTextRegex, in: text) ? 100 : 80
                    if matches(tocIdClassRegex, in: idClass) { score += 20 }
                    tocCandidates.append(ScoredLink(url: url, score: score))
                }
            }
        }

        // 检查常见 onclick 跳转按钮
        if let clickables = try? doc.select("[onclick]") {
            for el in clickables {
                let onclick = (try? el.attr("onclick")) ?? ""
                guard let raw = firstCapture(onclickURLRegex, in: onclick) else { continue }
                let url = resolveURL(raw, baseURL: baseURL)
                if url.isEmpty || isSameURL(url, baseURL) { continue }
                let text = normalizeParagraphText((try? el.text()) ?? "")
                if ChapterStitcher.isContinuationPageURL(currentURL: baseURL, candidateURL: url, linkText: text) {
                    if nextPageURL.isEmpty { nextPageURL = url }
                } else if matches(nextChapterTextRegex, in: text) || matches(nextPageTextRegex, in: text) {
                    nextCandidates.append(ScoredLink(url: url, score: 70))
                } else if matches(prevChapterTextRegex, in: text) {
                    prevCandidates.append(ScoredLink(url: url, score: 70))
                } else if matches(tocTextRegex, in: text) {
                    tocCandidates.append(ScoredLink(url: url, score: 70))
                }
            }
        }

        // 检查 script 中的笔趣阁常见翻页变量（SwiftSoup 需使用 script.data() 读取脚本文本）
        if let scripts = try? doc.select("script") {
            for script in scripts {
                let code = script.data()
                if code.isEmpty || code.count > 15_000 { continue }
                if let rawNext = firstCapture(scriptNextRegex, in: code) {
                    let url = resolveURL(rawNext, baseURL: baseURL)
                    if !url.isEmpty && !isSameURL(url, baseURL) {
                        if ChapterStitcher.isContinuationPageURL(currentURL: baseURL, candidateURL: url, linkText: "下一页") {
                            if nextPageURL.isEmpty { nextPageURL = url }
                        } else {
                            nextCandidates.append(ScoredLink(url: url, score: 65))
                        }
                    }
                }
                if let rawPrev = firstCapture(scriptPrevRegex, in: code) {
                    let url = resolveURL(rawPrev, baseURL: baseURL)
                    if !url.isEmpty && !isSameURL(url, baseURL) {
                        prevCandidates.append(ScoredLink(url: url, score: 65))
                    }
                }
                if let rawToc = firstCapture(scriptTocRegex, in: code) {
                    let url = resolveURL(rawToc, baseURL: baseURL)
                    if !url.isEmpty && !isSameURL(url, baseURL) {
                        tocCandidates.append(ScoredLink(url: url, score: 65))
                    }
                }
            }
        }

        if let relNext = try? doc.select("link[rel=\"next\"]").first(),
           let href = try? relNext.attr("href") {
            let url = resolveURL(href, baseURL: baseURL)
            if !url.isEmpty && !isSameURL(url, baseURL) {
                nextCandidates.append(ScoredLink(url: url, score: 60))
            }
        }
        if let relPrev = try? doc.select("link[rel=\"prev\"]").first(),
           let href = try? relPrev.attr("href") {
            let url = resolveURL(href, baseURL: baseURL)
            if !url.isEmpty && !isSameURL(url, baseURL) {
                prevCandidates.append(ScoredLink(url: url, score: 60))
            }
        }

        nextCandidates.sort { $0.score > $1.score }
        prevCandidates.sort { $0.score > $1.score }
        tocCandidates.sort { $0.score > $1.score }

        let tocURL = tocCandidates.first?.url ?? ""
        let prevURL = prevCandidates.first { !isSameURL($0.url, tocURL) }?.url ?? ""
        let nextURL = nextCandidates.first { !isSameURL($0.url, tocURL) }?.url ?? ""

        return NavLinks(prevURL: prevURL, nextURL: nextURL, nextPageURL: nextPageURL, tocURL: tocURL)
    }

    // MARK: - 顶层入口

    public static func extractChapter(
        fromHTML html: String,
        url: String,
        charset: String = "utf-8",
        customFilters: [String] = []
    ) -> NovelChapter? {
        guard !html.isEmpty, let doc = try? SwiftSoup.parse(html, url) else { return nil }
        return extractChapter(from: doc, url: url, charset: charset, customFilters: customFilters)
    }

    public static func extractChapter(
        from doc: Document,
        url: String,
        charset: String = "utf-8",
        customFilters: [String] = []
    ) -> NovelChapter? {
        guard let contentEl = findContentElement(in: doc) else { return nil }
        let title = extractChapterTitle(in: doc, contentEl: contentEl)
        let bookTitle = extractBookTitle(in: doc, baseURL: url, chapterTitle: title)
        let blocks = extractCleanBlocks(from: contentEl, baseURL: url, chapterTitle: title, customFilters: customFilters)
        let nav = extractNavLinks(in: doc, baseURL: url)

        var textCharCount = 0
        var cnCount = 0
        for block in blocks {
            if case .text(let text) = block {
                textCharCount += text.count
                cnCount += countChinese(text)
            }
        }

        return NovelChapter(
            url: url,
            title: title,
            bookTitle: bookTitle,
            blocks: blocks,
            prevURL: nav.prevURL,
            nextURL: nav.nextURL,
            nextPageURL: nav.nextPageURL,
            tocURL: nav.tocURL,
            textCharCount: textCharCount,
            cnCount: cnCount,
            stitchedPages: 1,
            charset: charset
        )
    }

    public static func detectPageKind(
        html: String,
        url: String,
        charset: String = "utf-8",
        customFilters: [String] = []
    ) -> PageDetectionResult {
        guard !html.isEmpty, let doc = try? SwiftSoup.parse(html, url) else {
            return PageDetectionResult(kind: .other, confidence: 0)
        }
        let chapter = extractChapter(from: doc, url: url, charset: charset, customFilters: customFilters)
        if let chapter {
            let hasNav = !chapter.nextURL.isEmpty || !chapter.nextPageURL.isEmpty || !chapter.prevURL.isEmpty || !chapter.tocURL.isEmpty
            let hasChapTitle = matches(chapterTitleRegex, in: chapter.title)
            let hasEnoughText = chapter.cnCount >= 220
            let hasRichProse = chapter.cnCount >= 650 && chapter.blocks.count >= 4

            if (hasEnoughText && (hasNav || hasChapTitle)) || hasRichProse {
                let confidence = (hasNav && hasChapTitle) ? 0.98 : (hasNav ? 0.90 : 0.78)
                return PageDetectionResult(kind: .chapter, confidence: confidence, chapter: chapter)
            }
        }

        // 检测小说目录页（至少 12 个章节样式链接）
        var chapLinks = 0
        if let anchors = try? doc.select("a[href]") {
            for anchor in anchors {
                let text = normalizeParagraphText((try? anchor.text()) ?? "")
                if text.count >= 2 && text.count <= 60 && matches(chapterTitleRegex, in: text) {
                    chapLinks += 1
                }
            }
        }
        if chapLinks >= 12 {
            return PageDetectionResult(kind: .toc, confidence: 0.90, tocLinksCount: chapLinks, chapter: nil)
        }

        return PageDetectionResult(kind: .other, confidence: 0, chapter: chapter)
    }
}
