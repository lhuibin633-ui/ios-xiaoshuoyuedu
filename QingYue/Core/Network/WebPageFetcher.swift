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

    /// 抓取并解析目录页（必要时回退隐藏 WKWebView）
    public func fetchToc(urlString: String, fallbackCharset: String? = nil) async throws -> [TocItem] {
        var lastError: Error?
        do {
            let page = try await fetchHTML(urlString: urlString, fallbackCharset: fallbackCharset)
            let items = TocExtractor.extractToc(fromHTML: page.html, baseURL: page.finalURL)
            if items.count >= 3 {
                return items
            }
        } catch {
            lastError = error
        }

        if let url = URL(string: urlString),
           let rendered = try? await HiddenWebFetcher.shared.fetchRenderedHTML(url: url, timeout: 15) {
            let items = TocExtractor.extractToc(fromHTML: rendered.html, baseURL: rendered.finalURL)
            if !items.isEmpty {
                return items
            }
        }

        if let lastError {
            throw lastError
        }
        return []
    }
}
