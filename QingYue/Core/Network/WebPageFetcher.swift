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
    case verificationRequired(String)
    case emptyContent
    case timeout

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let raw): return "无效网址：\(raw)"
        case .httpStatus(let code): return "网页请求失败（HTTP \(code)）"
        case .verificationRequired: return "该网站需要进行人机验证，请在弹窗中完成验证后继续"
        case .emptyContent: return "未能从该页面提取到有效正文"
        case .timeout: return "网页加载超时"
        }
    }
}

/// 双通道网页抓取器：优先高速 URLSession（双向同步 WKWebView Cookie + 自动识别 GBK/GB18030/Big5），
/// 对曾触发验证或依赖 JS 动态渲染正文的站点复用真实 WKWebView 会话，遇到人机验证立即交由用户在可见窗口完成。
public final class WebPageFetcher: @unchecked Sendable {
    public static let shared = WebPageFetcher()

    public static let mobileSafariUserAgent: String = {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let major = v.majorVersion > 0 ? v.majorVersion : 17
        let minor = v.minorVersion >= 0 ? v.minorVersion : 5
        return "Mozilla/5.0 (iPhone; CPU iPhone OS \(major)_\(minor) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(major).\(minor) Mobile/15E148 Safari/604.1"
    }()

    private let session: URLSession
    private let hostLock = NSLock()
    private var webViewPreferredHosts = Set<String>()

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

    public func markHostPrefersWebView(_ host: String) {
        let normalized = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return }
        hostLock.lock()
        webViewPreferredHosts.insert(normalized)
        hostLock.unlock()
    }

    public func shouldPreferWebView(for url: URL) -> Bool {
        guard let host = url.host?.lowercased(), !host.isEmpty else { return false }
        hostLock.lock()
        let matched = webViewPreferredHosts.contains(host)
        hostLock.unlock()
        return matched
    }

    /// 识别常见网站人机验证 / Cloudflare / 安全校验拦截页（不绕过，仅用于及时停止重试并弹出可见验证窗）
    public static func isVerificationGate(html: String, statusCode: Int = 200, finalURL: String = "") -> Bool {
        let lowerURL = finalURL.lowercased()
        if lowerURL.contains("/cdn-cgi/challenge")
            || lowerURL.contains("captcha")
            || lowerURL.contains("verify") && lowerURL.contains("human") {
            return true
        }

        // 若页面本身已包含大量小说正文，避免因剧情对话中提到“验证”而误判
        if statusCode == 200,
           let extracted = NovelExtractor.extractChapter(fromHTML: html, url: finalURL.isEmpty ? "https://example.com/1.html" : finalURL),
           extracted.cnCount >= 140,
           extracted.blocks.count >= 3 {
            return false
        }

        let sample = String(html.prefix(24_000)).lowercased()
        let markers = [
            "cdn-cgi/challenge-platform",
            "cf-browser-verification",
            "cf-turnstile",
            "challenges.cloudflare.com",
            "just a moment...",
            "attention required! | cloudflare",
            "checking your browser",
            "verify you are human",
            "enable javascript and cookies to continue",
            "g-recaptcha",
            "h-captcha",
            "hcaptcha.com",
            "recaptcha/api.js",
            "geetest",
            "ddos-guard",
            "人机验证",
            "安全验证",
            "行为验证",
            "验证您是真人",
            "请完成验证",
            "滑动验证",
            "点击验证",
            "访问过于频繁",
            "正在检查您的浏览器",
            "请稍候，正在验证",
        ]
        if markers.contains(where: { sample.contains($0) }) {
            return true
        }

        if statusCode == 403 || statusCode == 429 || statusCode == 503 {
            return sample.contains("cloudflare")
                || sample.contains("captcha")
                || sample.contains("challenge")
                || sample.contains("验证")
                || sample.contains("shield")
                || sample.contains("waf")
        }
        return false
    }

    private func persistResponseCookies(from response: HTTPURLResponse, url: URL) async {
        guard let headers = response.allHeaderFields as? [String: String] else { return }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: headers, for: url)
        guard !cookies.isEmpty else { return }
        await MainActor.run {
            let store = WKWebsiteDataStore.default().httpCookieStore
            for cookie in cookies {
                store.setCookie(cookie)
            }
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
        forcedCharset: String? = nil,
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
        let http = response as? HTTPURLResponse
        let statusCode = http?.statusCode ?? 200
        let finalURL = response.url?.absoluteString ?? urlString
        if let http, let respURL = response.url ?? URL(string: finalURL) {
            await persistResponseCookies(from: http, url: respURL)
        }
        let contentType = http?.value(forHTTPHeaderField: "Content-Type")
        let decoded = CharsetDecoder.decode(
            data: data,
            contentType: contentType,
            fallbackCharset: fallbackCharset,
            forcedCharset: forcedCharset
        )
        if Self.isVerificationGate(html: decoded.html, statusCode: statusCode, finalURL: finalURL) {
            if let host = url.host { markHostPrefersWebView(host) }
            throw WebFetchError.verificationRequired(finalURL)
        }
        if !(200...399).contains(statusCode) {
            throw WebFetchError.httpStatus(statusCode)
        }
        return FetchedPage(html: decoded.html, finalURL: finalURL, charset: decoded.charset, usedWebViewFallback: false)
    }

    /// 抓取单章并自动拼接同章分页（支持隐藏 WKWebView 动态渲染回退与强制编码覆盖）
    public func fetchAndExtractChapter(
        urlString: String,
        referer: String? = nil,
        fallbackCharset: String? = nil,
        forcedCharset: String? = nil,
        customFilters: [String] = [],
        allowWebViewFallback: Bool = true
    ) async throws -> NovelChapter {
        let initial = try await fetchSingleChapterPage(
            urlString: urlString,
            referer: referer,
            fallbackCharset: fallbackCharset,
            forcedCharset: forcedCharset,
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
                forcedCharset: forcedCharset,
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
        forcedCharset: String?,
        customFilters: [String],
        allowWebViewFallback: Bool
    ) async throws -> NovelChapter {
        var lastError: Error = WebFetchError.emptyContent
        var detectedCharset = forcedCharset ?? fallbackCharset ?? "utf-8"
        let targetURL = URL(string: urlString)
        let hasForcedCharset = !(forcedCharset?.isEmpty ?? true)
        let preferWebView = !hasForcedCharset && allowWebViewFallback && (targetURL.map { shouldPreferWebView(for: $0) } ?? false)

        if !preferWebView {
            do {
                let page = try await fetchHTML(
                    urlString: urlString,
                    referer: referer,
                    fallbackCharset: fallbackCharset,
                    forcedCharset: forcedCharset
                )
                detectedCharset = page.charset
                if let chapter = NovelExtractor.extractChapter(
                    fromHTML: page.html,
                    url: page.finalURL,
                    charset: page.charset,
                    customFilters: customFilters
                ), !chapter.blocks.isEmpty, chapter.cnCount >= 60 {
                    return chapter
                }
            } catch let error as WebFetchError {
                lastError = error
                // 若明确被验证页拦截且不允许 WebView 回退，直接上抛交由用户弹窗验证
                if case .verificationRequired = error, !allowWebViewFallback {
                    throw error
                }
            } catch {
                lastError = error
            }
        }

        guard allowWebViewFallback, let targetURL else {
            throw lastError
        }

        let rendered = try await HiddenWebFetcher.shared.fetchRenderedHTML(url: targetURL, referer: referer, timeout: 15)
        if Self.isVerificationGate(html: rendered.html, statusCode: 200, finalURL: rendered.finalURL) {
            if let host = targetURL.host { markHostPrefersWebView(host) }
            throw WebFetchError.verificationRequired(rendered.finalURL.isEmpty ? urlString : rendered.finalURL)
        }
        if let chapter = NovelExtractor.extractChapter(
            fromHTML: rendered.html,
            url: rendered.finalURL,
            charset: rendered.charset.isEmpty ? detectedCharset : rendered.charset,
            customFilters: customFilters
        ), !chapter.blocks.isEmpty {
            if let host = targetURL.host { markHostPrefersWebView(host) }
            return chapter
        }
        throw lastError
    }

    private func fetchPageWithOptionalFallback(
        urlString: String,
        referer: String?,
        fallbackCharset: String?,
        forcedCharset: String?,
        customFilters: [String],
        allowWebViewFallback: Bool
    ) async throws -> FetchedPage {
        let targetURL = URL(string: urlString)
        let hasForcedCharset = !(forcedCharset?.isEmpty ?? true)
        if !hasForcedCharset, allowWebViewFallback, let targetURL, shouldPreferWebView(for: targetURL) {
            let rendered = try await HiddenWebFetcher.shared.fetchRenderedHTML(url: targetURL, referer: referer, timeout: 15)
            if Self.isVerificationGate(html: rendered.html, statusCode: 200, finalURL: rendered.finalURL) {
                throw WebFetchError.verificationRequired(rendered.finalURL.isEmpty ? urlString : rendered.finalURL)
            }
            return rendered
        }

        do {
            let page = try await fetchHTML(
                urlString: urlString,
                referer: referer,
                fallbackCharset: fallbackCharset,
                forcedCharset: forcedCharset
            )
            if let chap = NovelExtractor.extractChapter(
                fromHTML: page.html,
                url: page.finalURL,
                charset: page.charset,
                customFilters: customFilters
            ), !chap.blocks.isEmpty {
                return page
            }
            if allowWebViewFallback, let url = targetURL {
                let rendered = try await HiddenWebFetcher.shared.fetchRenderedHTML(url: url, referer: referer, timeout: 15)
                if Self.isVerificationGate(html: rendered.html, statusCode: 200, finalURL: rendered.finalURL) {
                    throw WebFetchError.verificationRequired(rendered.finalURL.isEmpty ? urlString : rendered.finalURL)
                }
                return rendered
            }
            return page
        } catch {
            if allowWebViewFallback, let url = targetURL {
                let rendered = try await HiddenWebFetcher.shared.fetchRenderedHTML(url: url, referer: referer, timeout: 15)
                if Self.isVerificationGate(html: rendered.html, statusCode: 200, finalURL: rendered.finalURL) {
                    throw WebFetchError.verificationRequired(rendered.finalURL.isEmpty ? urlString : rendered.finalURL)
                }
                return rendered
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
            // 礼貌降频：并发上限 2 + 批次间隔，避免触发网站防刷风控
            let chunkSize = 2
            var cursor = 0
            while cursor < pendingIndices.count {
                let end = min(pendingIndices.count, cursor + chunkSize)
                let batch = Array(pendingIndices[cursor..<end])
                cursor = end

                let batchResults = await withTaskGroup(of: (Int, [TocItem], Bool).self) { group in
                    for entry in batch {
                        group.addTask { [weak self] in
                            guard let self else { return (entry.index, [], false) }
                            do {
                                let fetched = try await self.fetchHTML(
                                    urlString: entry.url,
                                    referer: referer,
                                    fallbackCharset: charset
                                )
                                return (entry.index, TocExtractor.extractToc(fromHTML: fetched.html, baseURL: fetched.finalURL), false)
                            } catch WebFetchError.verificationRequired {
                                return (entry.index, [], true)
                            } catch {
                                return (entry.index, [], false)
                            }
                        }
                    }
                    var out: [(Int, [TocItem], Bool)] = []
                    for await triple in group {
                        out.append(triple)
                    }
                    return out
                }

                var hitVerification = false
                for (idx, items, verifiedBlocked) in batchResults {
                    if verifiedBlocked { hitVerification = true }
                    if !items.isEmpty {
                        pagesByIndex[idx] = items
                    }
                }
                if hitVerification { break }
                if cursor < pendingIndices.count {
                    try? await Task.sleep(nanoseconds: 280_000_000)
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
                try? await Task.sleep(nanoseconds: 220_000_000)
            }

            let merged = TocExtractor.mergePaginatedTocPages(collectedPages)
            return (merged, collectedPages.count > 1 || expanded)
        }

        return (analysis.items, expanded)
    }
}
