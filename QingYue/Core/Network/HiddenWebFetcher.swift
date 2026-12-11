import Foundation
import WebKit

/// 离屏隐藏 WKWebView 抓取器，用于回退抓取依赖 JS 动态渲染正文或外部 CSS 混淆的反爬小说页
@MainActor
public final class HiddenWebFetcher: NSObject {
    public static let shared = HiddenWebFetcher()

    private struct QueuedRequest {
        let url: URL
        let referer: String?
        let timeout: TimeInterval
        let continuation: CheckedContinuation<FetchedPage, Error>
    }

    private var webView: WKWebView?
    private var queue: [QueuedRequest] = []
    private var activeRequest: QueuedRequest?
    private var timeoutTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var lastRequestDate: Date = .distantPast
    private let minRequestInterval: TimeInterval = 0.65

    private override init() {
        super.init()
    }

    private func ensureWebView() -> WKWebView {
        if let existing = webView {
            return existing
        }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.suppressesIncrementalRendering = true

        if let scriptSource = BundleResourceLoader.loadText(
            name: "PageDetectorBridge",
            extension: "js",
            subdirectory: "WebScripts"
        ) {
            let userScript = WKUserScript(source: scriptSource, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
            config.userContentController.addUserScript(userScript)
        }

        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        wv.navigationDelegate = self
        wv.customUserAgent = WebPageFetcher.mobileSafariUserAgent
        webView = wv
        return wv
    }

    public func fetchRenderedHTML(url: URL, referer: String? = nil, timeout: TimeInterval = 15) async throws -> FetchedPage {
        try await withCheckedThrowingContinuation { continuation in
            queue.append(QueuedRequest(url: url, referer: referer, timeout: timeout, continuation: continuation))
            processNextIfIdle()
        }
    }

    private func processNextIfIdle() {
        guard activeRequest == nil, !queue.isEmpty else { return }
        let next = queue.removeFirst()
        activeRequest = next

        let elapsed = Date().timeIntervalSince(lastRequestDate)
        let delay = max(0, minRequestInterval - elapsed)
        if delay > 0.05 {
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                self?.startActiveRequest(next)
            }
        } else {
            startActiveRequest(next)
        }
    }

    private func startActiveRequest(_ next: QueuedRequest) {
        guard activeRequest?.url == next.url else { return }
        lastRequestDate = Date()

        let wv = ensureWebView()
        wv.stopLoading()

        timeoutTask?.cancel()
        pollTask?.cancel()

        timeoutTask = Task { [weak self] in
            let nanos = UInt64(max(3.0, next.timeout) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled, let self else { return }
            await self.captureNowOrFail(errorOnEmpty: WebFetchError.timeout)
        }

        var request = URLRequest(url: next.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: next.timeout)
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        if let referer = next.referer, !referer.isEmpty {
            request.setValue(referer, forHTTPHeaderField: "Referer")
        }
        wv.load(request)
    }

    private func startContentStabilizationPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            // 最多轮询 8 次（约 2.8 秒），等待异步 XHR/JS 拼装正文完成；若检测到人机验证页立即返回交由用户处理
            for attempt in 0..<8 {
                try? await Task.sleep(nanoseconds: attempt == 0 ? 300_000_000 : 350_000_000)
                guard !Task.isCancelled, let self, let wv = self.webView else { return }
                if let snap = await self.readSnapshot(from: wv) {
                    let resolvedURL = snap.url.isEmpty ? (self.activeRequest?.url.absoluteString ?? "") : snap.url
                    if WebPageFetcher.isVerificationGate(html: snap.html, statusCode: 200, finalURL: resolvedURL) {
                        self.finishActive(with: .success(FetchedPage(
                            html: snap.html,
                            finalURL: resolvedURL,
                            charset: snap.charset.isEmpty ? "utf-8" : snap.charset,
                            usedWebViewFallback: true
                        )))
                        return
                    }
                    let cnCount = NovelExtractor.countChinese(snap.textSample)
                    if cnCount >= 220 || attempt == 7 {
                        self.finishActive(with: .success(FetchedPage(
                            html: snap.html,
                            finalURL: resolvedURL,
                            charset: snap.charset.isEmpty ? "utf-8" : snap.charset,
                            usedWebViewFallback: true
                        )))
                        return
                    }
                }
            }
            await self?.captureNowOrFail(errorOnEmpty: WebFetchError.emptyContent)
        }
    }

    private func captureNowOrFail(errorOnEmpty: Error) async {
        guard let req = activeRequest else { return }
        if let wv = webView, let snap = await readSnapshot(from: wv), !snap.html.isEmpty {
            finishActive(with: .success(FetchedPage(
                html: snap.html,
                finalURL: snap.url.isEmpty ? req.url.absoluteString : snap.url,
                charset: snap.charset.isEmpty ? "utf-8" : snap.charset,
                usedWebViewFallback: true
            )))
        } else {
            finishActive(with: .failure(errorOnEmpty))
        }
    }

    private struct RawSnapshot {
        let html: String
        let url: String
        let charset: String
        let textSample: String
    }

    private func readSnapshot(from webView: WKWebView) async -> RawSnapshot? {
        let js = """
        (function() {
          if (typeof window.__qySnapshotDocument === 'function') {
            return window.__qySnapshotDocument();
          }
          var body = document.body;
          return {
            url: window.location.href || '',
            charset: document.characterSet || 'utf-8',
            textSample: body ? (body.innerText || body.textContent || '').slice(0, 3200) : '',
            html: document.documentElement ? document.documentElement.outerHTML : ''
          };
        })();
        """
        guard let result = try? await webView.evaluateJavaScript(js) as? [String: Any],
              let html = result["html"] as? String else {
            return nil
        }
        return RawSnapshot(
            html: html,
            url: result["url"] as? String ?? "",
            charset: result["charset"] as? String ?? "utf-8",
            textSample: result["textSample"] as? String ?? ""
        )
    }

    private func finishActive(with result: Result<FetchedPage, Error>) {
        timeoutTask?.cancel()
        timeoutTask = nil
        pollTask?.cancel()
        pollTask = nil

        guard let req = activeRequest else { return }
        activeRequest = nil
        webView?.stopLoading()

        switch result {
        case .success(let page):
            req.continuation.resume(returning: page)
        case .failure(let error):
            req.continuation.resume(throwing: error)
        }

        processNextIfIdle()
    }
}

extension HiddenWebFetcher: WKNavigationDelegate {
    nonisolated public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor [weak self] in
            self?.startContentStabilizationPolling()
        }
    }

    nonisolated public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        if nsError.code == NSURLErrorCancelled { return }
        Task { @MainActor [weak self] in
            self?.finishActive(with: .failure(error))
        }
    }

    nonisolated public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        if nsError.code == NSURLErrorCancelled { return }
        Task { @MainActor [weak self] in
            self?.finishActive(with: .failure(error))
        }
    }
}

/// 统一读取 App Bundle 内的文本/JSON 资源（兼容扁平打包与子目录引用）
public enum BundleResourceLoader {
    public static func url(name: String, extension ext: String, subdirectory: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: ext)
            ?? Bundle.main.url(forResource: name, withExtension: ext, subdirectory: subdirectory)
            ?? Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "Resources/\(subdirectory)")
    }

    public static func loadText(name: String, extension ext: String, subdirectory: String) -> String? {
        guard let fileURL = url(name: name, extension: ext, subdirectory: subdirectory) else { return nil }
        return try? String(contentsOf: fileURL, encoding: .utf8)
    }
}
