import Foundation
import WebKit

public struct FetchedPage: Sendable {
    public let html: String
    public let finalURL: String
    public let charset: String
    public let usedWebViewFallback: Bool

    public init(html: String, finalURL: String, charset: String, usedWebViewFallback: Bool = false) {
        self.html = html
        self.finalURL = finalURL
        self.charset = charset
        self.usedWebViewFallback = usedWebViewFallback
    }
}

public enum WebFetchError: LocalizedError, Sendable {
    case invalidURL(String)
    case httpStatus(Int)
    case emptyContent
    case timeout

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let raw): return "无效网址：\(raw)"
        case .httpStatus(let code): return "网页请求失败（HTTP \(code)）"
        case .emptyContent: return "未能从该页面提取到有效正文"
        case .timeout: return "网页加载超时"
        }
    }
}

/// 双通道网页抓取器：优先高速 URLSession（同步 WKWebView Cookie + 自动识别 GBK/GB18030/Big5），
/// 遇到依赖 JS 动态渲染正文时自动回退至离屏隐藏 WKWebView。
public final class WebPageFetcher: @unchecked Sendable {
    public static let shared = WebPageFetcher()

    public static let mobileSafariUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"

    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 15
            config.timeoutIntervalForResource = 25
            config.httpShouldSetCookies = true
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(configuration: config)
        }
    }

    private func cookieHeader(for url: URL) async -> String? {
        let wkCookies: [HTTPCookie] = await withCheckedContinuation { continuation in
            Task { @MainActor in
                WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
                    continuation.resume(returning: cookies)
                }
            }
        }
        guard let host = url.host?.lowercased() else { return nil }
        let isSecure = url.scheme?.lowercased() == "https"
        let path = url.path.isEmpty ? "/" : url.path

        let matched = wkCookies.filter { cookie in
            if let expires = cookie.expiresDate, expires < Date() { return false }
            if cookie.isSecure && !isSecure { return false }
            let domain = cookie.domain.lowercased()
            let domainMatch: Bool
            if domain.hasPrefix(".") {
                let bare = String(domain.dropFirst())
                domainMatch = host == bare || host.hasSuffix(domain)
            } else {
                domainMatch = host == domain
            }
            return domainMatch && path.hasPrefix(cookie.path)
        }
        guard !matched.isEmpty else { return nil }
        return HTTPCookie.requestHeaderFields(with: matched)["Cookie"]
    }

    public func fetchHTML(
        urlString: String,
        referer: String? = nil,
        fallbackCharset: String? = nil,
        timeout: TimeInterval = 15
    ) async throws -> FetchedPage {
        guard let url = URL(string: urlString) else {
            throw WebFetchError.invalidURL(urlString)
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue(Self.mobileSafariUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue("zh-CN,zh;q=0.9,zh-TW;q=0.8", forHTTPHeaderField: "Accept-Language")
        if let referer, !referer.isEmpty {
            request.setValue(referer, forHTTPHeaderField: "Referer")
        }
        if let cookies = await cookieHeader(for: url) {
            request.setValue(cookies, forHTTPHeaderField: "Cookie")
        }

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...399).contains(http.statusCode) {
            throw WebFetchError.httpStatus(http.statusCode)
        }
        let contentType = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")
        let finalURL = response.url?.absoluteString ?? urlString
        let decoded = CharsetDecoder.decode(data: data, contentType: contentType, fallbackCharset: fallbackCharset)
        return FetchedPage(html: decoded.html, finalURL: finalURL, charset: decoded.charset, usedWebViewFallback: false)
    }

    /// 抓取单章并自动拼接同章分页（支持隐藏 WKWebView 动态渲染回退）
    public func fetchAndExtractChapter(
        urlString: String,
        referer: String? = nil,
        fallbackCharset: String? = nil,
        customFilters: [String] = [],
        allowWebViewFallback: Bool = true
    ) async throws -> NovelChapter {
        let initial = try await fetchSingleChapterPage(
            urlString: urlString,
            referer: referer,
            fallbackCharset: fallbackCharset,
            customFilters: customFilters,
            allowWebViewFallback: allowWebViewFallback
        )

        return await ChapterStitcher.stitchSubpages(
            initialChapter: initial,
            customFilters: customFilters,
            maxSubpages: 8
        ) { [weak self] subURL in
            guard let self else { throw WebFetchError.emptyContent }
            let page = try await self.fetchPageWithOptionalFallback(
                urlString: subURL,
                referer: initial.url,
                fallbackCharset: initial.charset,
                customFilters: customFilters,
                allowWebViewFallback: allowWebViewFallback
            )
            return (html: page.html, finalURL: page.finalURL, charset: page.charset)
        }
    }

    private func fetchSingleChapterPage(
        urlString: String,
        referer: String?,
        fallbackCharset: String?,
        customFilters: [String],
        allowWebViewFallback: Bool
    ) async throws -> NovelChapter {
        var lastError: Error = WebFetchError.emptyContent
        var detectedCharset = fallbackCharset ?? "utf-8"

        do {
            let page = try await fetchHTML(urlString: urlString, referer: referer, fallbackCharset: fallbackCharset)
            detectedCharset = page.charset
            if let chapter = NovelExtractor.extractChapter(
                fromHTML: page.html,
                url: page.finalURL,
                charset: page.charset,
                customFilters: customFilters
            ), !chapter.blocks.isEmpty, chapter.cnCount >= 60 {
                return chapter
            }
        } catch {
            lastError = error
        }

        guard allowWebViewFallback, let targetURL = URL(string: urlString) else {
            throw lastError
        }

        let rendered = try await HiddenWebFetcher.shared.fetchRenderedHTML(url: targetURL, timeout: 15)
        if let chapter = NovelExtractor.extractChapter(
            fromHTML: rendered.html,
            url: rendered.finalURL,
            charset: rendered.charset.isEmpty ? detectedCharset : rendered.charset,
            customFilters: customFilters
        ), !chapter.blocks.isEmpty {
            return chapter
        }
        throw lastError
    }

    private func fetchPageWithOptionalFallback(
        urlString: String,
        referer: String?,
        fallbackCharset: String?,
        customFilters: [String],
        allowWebViewFallback: Bool
    ) async throws -> FetchedPage {
        do {
            let page = try await fetchHTML(urlString: urlString, referer: referer, fallbackCharset: fallbackCharset)
            if let chap = NovelExtractor.extractChapter(
                fromHTML: page.html,
                url: page.finalURL,
                charset: page.charset,
                customFilters: customFilters
            ), !chap.blocks.isEmpty {
                return page
            }
            if allowWebViewFallback, let url = URL(string: urlString) {
                return try await HiddenWebFetcher.shared.fetchRenderedHTML(url: url, timeout: 15)
            }
            return page
        } catch {
            if allowWebViewFallback, let url = URL(string: urlString) {
                return try await HiddenWebFetcher.shared.fetchRenderedHTML(url: url, timeout: 15)
            }
            throw error
        }
    }

    /// 抓取并解析完整目录页：
    /// 1. 自动识别简介页中的「查看全部章节 / 完整目录」子页链接
    /// 2. 自动展开 `<select>` 下拉分页目录或跟随「下一页」抓取全部目录分页并合并去重
    /// 3. 遇到 JS 动态渲染目录时自动回退至离屏隐藏 WKWebView
    public func fetchToc(urlString: String, fallbackCharset: String? = nil) async throws -> [TocItem] {
        var lastError: Error?
        var urlSessionItems: [TocItem] = []
        var usedPaginationOrFullToc = false

        do {
            let page = try await fetchHTML(urlString: urlString, fallbackCharset: fallbackCharset)
            let (items, expanded) = await resolveCompleteToc(
                initialPage: page,
                fallbackCharset: page.charset.isEmpty ? fallbackCharset : page.charset
            )
            urlSessionItems = items
            usedPaginationOrFullToc = expanded
            if items.count >= 35 || (expanded && items.count >= 3) {
                return items
            }
        } catch {
            lastError = error
        }

        // 若目录项偏少且未发现静态分页，尝试离屏 WKWebView 渲染（兼容 AJAX/JS 动态展开的目录页）
        if let url = URL(string: urlString),
           let rendered = try? await HiddenWebFetcher.shared.fetchRenderedHTML(url: url, timeout: 15) {
            let (renderedItems, _) = await resolveCompleteToc(
                initialPage: rendered,
                fallbackCharset: rendered.charset.isEmpty ? fallbackCharset : rendered.charset
            )
            if renderedItems.count > urlSessionItems.count {
                return renderedItems
            }
        }

        if !urlSessionItems.isEmpty {
            return urlSessionItems
        }
        if let lastError, !usedPaginationOrFullToc {
            throw lastError
        }
        return []
    }

    private func resolveCompleteToc(
        initialPage: FetchedPage,
        fallbackCharset: String?
    ) async -> (items: [TocItem], expanded: Bool) {
        var activePage = initialPage
        var analysis = TocExtractor.analyzeTocPage(fromHTML: activePage.html, baseURL: activePage.finalURL)
        var expanded = false

        // 1. 若当前页是书籍简介页且存在「查看全部章节 / 完整目录」入口，优先跳转至完整目录页
        if let fullURL = analysis.fullTocURL, !NovelExtractor.isSameURL(fullURL, activePage.finalURL) {
            if let fullPage = try? await fetchHTML(
                urlString: fullURL,
                referer: activePage.finalURL,
                fallbackCharset: fallbackCharset
            ) {
                let fullAnalysis = TocExtractor.analyzeTocPage(fromHTML: fullPage.html, baseURL: fullPage.finalURL)
                if fullAnalysis.items.count > analysis.items.count
                    || fullAnalysis.paginatedURLs.count >= 2
                    || fullAnalysis.nextPageURL != nil {
                    activePage = fullPage
                    analysis = fullAnalysis
                    expanded = true
                }
            }
        }

        // 2. 优先使用 <select><option> 给出的全部分页目录 URL（并发抓取，速度最快）
        if analysis.paginatedURLs.count >= 2 {
            let maxPages = 60
            let pageURLs = Array(analysis.paginatedURLs.prefix(maxPages))
            let firstKey = NovelChapter.normalizeURLKey(activePage.finalURL) ?? activePage.finalURL
            var pagesByIndex: [Int: [TocItem]] = [:]

            var pendingIndices: [(index: Int, url: String)] = []
            for (idx, pageURL) in pageURLs.enumerated() {
                let key = NovelChapter.normalizeURLKey(pageURL) ?? pageURL
                if key == firstKey {
                    pagesByIndex[idx] = analysis.items
                } else {
                    pendingIndices.append((idx, pageURL))
                }
            }

            let referer = activePage.finalURL
            let charset = fallbackCharset
            let chunkSize = 4
            var cursor = 0
            while cursor < pendingIndices.count {
                let end = min(pendingIndices.count, cursor + chunkSize)
                let batch = Array(pendingIndices[cursor..<end])
                cursor = end

                let batchResults = await withTaskGroup(of: (Int, [TocItem]).self) { group in
                    for entry in batch {
                        group.addTask { [weak self] in
                            guard let self else { return (entry.index, []) }
                            guard let fetched = try? await self.fetchHTML(
                                urlString: entry.url,
                                referer: referer,
                                fallbackCharset: charset
                            ) else {
                                return (entry.index, [])
                            }
                            return (entry.index, TocExtractor.extractToc(fromHTML: fetched.html, baseURL: fetched.finalURL))
                        }
                    }
                    var out: [(Int, [TocItem])] = []
                    for await pair in group {
                        out.append(pair)
                    }
                    return out
                }

                for (idx, items) in batchResults where !items.isEmpty {
                    pagesByIndex[idx] = items
                }
            }

            let orderedPages = (0..<pageURLs.count).compactMap { pagesByIndex[$0] }
            let merged = TocExtractor.mergePaginatedTocPages(orderedPages.isEmpty ? [analysis.items] : orderedPages)
            return (merged, true)
        }

        // 3. 否则若存在「下一页 / 下一頁」链接，顺序翻页直到目录末尾
        if var nextURL = analysis.nextPageURL {
            let maxPages = 50
            var visited = Set<String>([NovelChapter.normalizeURLKey(activePage.finalURL) ?? activePage.finalURL])
            var collectedPages: [[TocItem]] = [analysis.items]
            var seenURLs = Set<String>(analysis.items.map { NovelChapter.normalizeURLKey($0.url) ?? $0.url })
            var referer = activePage.finalURL
            var emptyStreak = 0

            while collectedPages.count < maxPages {
                let key = NovelChapter.normalizeURLKey(nextURL) ?? nextURL
                if visited.contains(key) { break }
                visited.insert(key)

                guard let fetched = try? await fetchHTML(
                    urlString: nextURL,
                    referer: referer,
                    fallbackCharset: fallbackCharset
                ) else {
                    break
                }
                let pageAnalysis = TocExtractor.analyzeTocPage(fromHTML: fetched.html, baseURL: fetched.finalURL)
                guard !pageAnalysis.items.isEmpty else { break }

                let newCount = pageAnalysis.items.reduce(0) { acc, item in
                    let k = NovelChapter.normalizeURLKey(item.url) ?? item.url
                    return acc + (seenURLs.contains(k) ? 0 : 1)
                }
                for item in pageAnalysis.items {
                    seenURLs.insert(NovelChapter.normalizeURLKey(item.url) ?? item.url)
                }

                if newCount == 0 {
                    emptyStreak += 1
                    if emptyStreak >= 2 { break }
                } else {
                    emptyStreak = 0
                    collectedPages.append(pageAnalysis.items)
                }

                referer = fetched.finalURL
                guard let following = pageAnalysis.nextPageURL else { break }
                nextURL = following
            }

            let merged = TocExtractor.mergePaginatedTocPages(collectedPages)
            return (merged, collectedPages.count > 1 || expanded)
        }

        return (analysis.items, expanded)
    }
}
