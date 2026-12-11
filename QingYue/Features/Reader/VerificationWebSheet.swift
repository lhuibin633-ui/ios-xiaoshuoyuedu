import SwiftUI
import WebKit

/// 弹窗负载：当网站触发人机验证时，在阅读器内直接弹出可见网页供用户亲自完成验证
struct VerificationRequest: Identifiable, Equatable {
    let id = UUID()
    let url: URL
}

/// 阅读器内可见人机验证弹窗：
/// - 与 App 内置浏览器共享 WKWebsiteDataStore.default() Cookie 与会话
/// - 用户亲自完成人机验证后，一旦检测到正文已加载即自动关闭并返回正文，无需退出小说模式
struct VerificationWebSheet: View {
    let request: VerificationRequest
    let customFilters: [String]
    let onCompleted: (NovelChapter?) -> Void
    let onCancel: () -> Void

    @State private var isLoading: Bool = true
    @State private var estimatedProgress: Double = 0
    @State private var pageTitle: String = ""
    @State private var hasDelivered = false

    private var hostText: String {
        request.url.host ?? request.url.absoluteString
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "person.badge.shield.checkmark.fill")
                        .foregroundStyle(Color(hex: 0xC06A22))
                    Text("该网站要求人机验证，请在下方完成验证；正文出现后会自动返回阅读。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color(.secondarySystemBackground))

                if isLoading {
                    ProgressView(value: max(0.08, estimatedProgress))
                        .progressViewStyle(.linear)
                        .tint(Color(hex: 0xC06A22))
                        .frame(height: 2)
                } else {
                    Divider()
                }

                VerificationWKWebView(
                    url: request.url,
                    customFilters: customFilters,
                    isLoading: $isLoading,
                    estimatedProgress: $estimatedProgress,
                    pageTitle: $pageTitle,
                    onChapterReady: { chapter in
                        guard !hasDelivered else { return }
                        hasDelivered = true
                        onCompleted(chapter)
                    }
                )
            }
            .navigationTitle(pageTitle.isEmpty ? "网站人机验证" : pageTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") {
                        guard !hasDelivered else { return }
                        hasDelivered = true
                        onCancel()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("已完成") {
                        guard !hasDelivered else { return }
                        hasDelivered = true
                        onCompleted(nil)
                    }
                    .fontWeight(.semibold)
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Text(hostText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Text("验证通过后将自动记住本站会话")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.bar)
            }
        }
    }
}

private struct VerificationWKWebView: UIViewRepresentable {
    let url: URL
    let customFilters: [String]
    @Binding var isLoading: Bool
    @Binding var estimatedProgress: Double
    @Binding var pageTitle: String
    let onChapterReady: (NovelChapter) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        if let detectorJS = BundleResourceLoader.loadText(
            name: "PageDetectorBridge",
            extension: "js",
            subdirectory: "WebScripts"
        ) {
            config.userContentController.addUserScript(
                WKUserScript(source: detectorJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
            )
        }

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.customUserAgent = WebPageFetcher.mobileSafariUserAgent
        context.coordinator.attach(webView: webView)
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.parent = self
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: VerificationWKWebView
        private var observations: [NSKeyValueObservation] = []
        private var checkTask: Task<Void, Never>?
        private var delivered = false

        init(parent: VerificationWKWebView) {
            self.parent = parent
        }

        func attach(webView: WKWebView) {
            observations = [
                webView.observe(\.isLoading, options: [.new]) { [weak self] wv, _ in
                    let loading = wv.isLoading
                    Task { @MainActor in self?.parent.isLoading = loading }
                },
                webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
                    let prog = wv.estimatedProgress
                    Task { @MainActor in self?.parent.estimatedProgress = prog }
                },
                webView.observe(\.title, options: [.new]) { [weak self] wv, _ in
                    let t = wv.title ?? ""
                    Task { @MainActor in
                        if !t.isEmpty { self?.parent.pageTitle = t }
                    }
                },
            ]
        }

        func detach() {
            checkTask?.cancel()
            observations.forEach { $0.invalidate() }
            observations.removeAll()
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            scheduleChapterCheck(webView: webView)
        }

        private func scheduleChapterCheck(webView: WKWebView) {
            guard !delivered else { return }
            checkTask?.cancel()
            checkTask = Task { @MainActor [weak self, weak webView] in
                // 给页面短暂时间完成验证后跳转与正文渲染，不执行任何自动点击操作
                for delayMs in [450, 900, 1500] {
                    try? await Task.sleep(nanoseconds: UInt64(delayMs) * 1_000_000)
                    guard !Task.isCancelled, let self, !self.delivered, let webView else { return }
                    if let chapter = await self.tryExtractValidChapter(from: webView) {
                        self.delivered = true
                        self.parent.onChapterReady(chapter)
                        return
                    }
                }
            }
        }

        @MainActor
        private func tryExtractValidChapter(from webView: WKWebView) async -> NovelChapter? {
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
            let currentURL = (result["url"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? webView.url?.absoluteString
                ?? parent.url.absoluteString
            let charset = (result["charset"] as? String) ?? "utf-8"

            guard !WebPageFetcher.isVerificationGate(html: html, statusCode: 200, finalURL: currentURL) else {
                return nil
            }
            guard let chapter = NovelExtractor.extractChapter(
                fromHTML: html,
                url: currentURL,
                charset: charset,
                customFilters: parent.customFilters
            ), !chapter.blocks.isEmpty, chapter.cnCount >= 90 else {
                return nil
            }
            return chapter
        }
    }
}
