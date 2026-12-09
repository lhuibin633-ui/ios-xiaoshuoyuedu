import SwiftUI
import WebKit

/// 弱引用消息代理，防止 WKUserContentController 循环强引用 Coordinator
private final class WeakScriptMessageProxy: NSObject, WKScriptMessageHandler, WKScriptMessageHandlerWithReply {
    weak var delegate: ScriptBridgeDelegate?

    init(delegate: ScriptBridgeDelegate) {
        self.delegate = delegate
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.didReceiveMessage(message)
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping (Any?, String?) -> Void
    ) {
        delegate?.didReceiveReplyMessage(message, replyHandler: replyHandler)
    }
}

private protocol ScriptBridgeDelegate: AnyObject {
    func didReceiveMessage(_ message: WKScriptMessage)
    func didReceiveReplyMessage(_ message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void)
}

struct QuarkWebView: UIViewRepresentable {
    @ObservedObject var viewModel: BrowserViewModel
    let adBlockEnabled: Bool
    let convertMode: ConvertMode
    let convertQuotes: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(viewModel: viewModel)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let controller = config.userContentController
        let proxy = WeakScriptMessageProxy(delegate: context.coordinator)
        controller.add(proxy, name: "qyPageSnapshot")
        controller.addScriptMessageHandler(proxy, contentWorld: .page, name: "qyConvertBatch")

        if let detectorJS = BundleResourceLoader.loadText(
            name: "PageDetectorBridge",
            extension: "js",
            subdirectory: "WebScripts"
        ) {
            controller.addUserScript(WKUserScript(source: detectorJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        if let convertJS = BundleResourceLoader.loadText(
            name: "DomConvertBridge",
            extension: "js",
            subdirectory: "WebScripts"
        ) {
            controller.addUserScript(WKUserScript(source: convertJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.customUserAgent = WebPageFetcher.mobileSafariUserAgent
        webView.scrollView.keyboardDismissMode = .onDrag

        context.coordinator.attach(webView: webView)
        context.coordinator.convertMode = convertMode
        context.coordinator.convertQuotes = convertQuotes
        context.coordinator.applyAdBlock(enabled: adBlockEnabled, to: controller)

        Task { @MainActor in
            viewModel.webView = webView
            if !viewModel.isShowingStartPage,
               !viewModel.currentURLString.isEmpty,
               let url = URL(string: viewModel.currentURLString),
               webView.url == nil {
                webView.load(URLRequest(url: url))
            }
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.convertMode = convertMode
        context.coordinator.convertQuotes = convertQuotes
        if context.coordinator.lastAdBlockEnabled != adBlockEnabled {
            context.coordinator.applyAdBlock(enabled: adBlockEnabled, to: webView.configuration.userContentController)
        }
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        let controller = uiView.configuration.userContentController
        controller.removeScriptMessageHandler(forName: "qyPageSnapshot")
        controller.removeScriptMessageHandler(forName: "qyConvertBatch", contentWorld: .page)
        coordinator.detach()
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, ScriptBridgeDelegate {
        private let viewModel: BrowserViewModel
        private var observations: [NSKeyValueObservation] = []
        private var compiledRuleList: WKContentRuleList?
        var lastAdBlockEnabled: Bool?
        var convertMode: ConvertMode = .tw2sp
        var convertQuotes: Bool = true

        init(viewModel: BrowserViewModel) {
            self.viewModel = viewModel
        }

        func attach(webView: WKWebView) {
            observations = [
                webView.observe(\.isLoading, options: [.new]) { [weak self] wv, _ in
                    Task { @MainActor in self?.viewModel.isLoading = wv.isLoading }
                },
                webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
                    Task { @MainActor in self?.viewModel.estimatedProgress = wv.estimatedProgress }
                },
                webView.observe(\.canGoBack, options: [.new]) { [weak self] wv, _ in
                    Task { @MainActor in self?.viewModel.canGoBack = wv.canGoBack }
                },
                webView.observe(\.canGoForward, options: [.new]) { [weak self] wv, _ in
                    Task { @MainActor in self?.viewModel.canGoForward = wv.canGoForward }
                },
                webView.observe(\.title, options: [.new]) { [weak self] wv, _ in
                    let title = wv.title ?? ""
                    Task { @MainActor in
                        if !title.isEmpty && self?.viewModel.isShowingStartPage == false {
                            self?.viewModel.pageTitle = title
                        }
                    }
                },
                webView.observe(\.url, options: [.new]) { [weak self] wv, _ in
                    let urlStr = wv.url?.absoluteString ?? ""
                    Task { @MainActor in
                        if !urlStr.isEmpty && urlStr != "about:blank" && self?.viewModel.isShowingStartPage == false {
                            self?.viewModel.currentURLString = urlStr
                            self?.viewModel.addressInput = urlStr
                        }
                    }
                },
            ]
        }

        func detach() {
            observations.forEach { $0.invalidate() }
            observations.removeAll()
        }

        func applyAdBlock(enabled: Bool, to controller: WKUserContentController) {
            lastAdBlockEnabled = enabled
            if !enabled {
                controller.removeAllContentRuleLists()
                return
            }
            if let existing = compiledRuleList {
                controller.removeAllContentRuleLists()
                controller.add(existing)
                return
            }
            guard let json = BundleResourceLoader.loadText(
                name: "adblock_rules",
                extension: "json",
                subdirectory: "Rules"
            ) else { return }

            WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: "com.qingyue.adblock.v1",
                encodedContentRuleList: json
            ) { [weak self, weak controller] ruleList, _ in
                guard let self, let controller, let ruleList else { return }
                self.compiledRuleList = ruleList
                if self.lastAdBlockEnabled == true {
                    controller.removeAllContentRuleLists()
                    controller.add(ruleList)
                }
            }
        }

        // MARK: - WKNavigationDelegate

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            let url = webView.url?.absoluteString ?? ""
            Task { @MainActor in
                viewModel.didCommitNavigation(url: url)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            let url = webView.url?.absoluteString ?? ""
            let title = webView.title ?? ""
            Task { @MainActor in
                viewModel.didFinishNavigation(url: url, title: title)
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }
            let scheme = (url.scheme ?? "").lowercased()
            if scheme == "http" || scheme == "https" || scheme == "about" {
                decisionHandler(.allow)
            } else {
                // 拦截小说站常见唤起第三方 App 的诱导 scheme
                decisionHandler(.cancel)
            }
        }

        // 将 target="_blank" 新窗口链接在当前标签页内打开
        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
                let scheme = (url.scheme ?? "").lowercased()
                if scheme == "http" || scheme == "https" {
                    webView.load(URLRequest(url: url))
                }
            }
            return nil
        }

        // MARK: - ScriptBridgeDelegate

        func didReceiveMessage(_ message: WKScriptMessage) {
            guard message.name == "qyPageSnapshot",
                  let dict = message.body as? [String: Any],
                  let url = dict["url"] as? String,
                  let html = dict["html"] as? String else { return }
            let title = dict["title"] as? String ?? ""
            let charset = dict["charset"] as? String ?? "utf-8"
            let textSample = dict["textSample"] as? String ?? ""
            Task { @MainActor in
                viewModel.handlePageSnapshot(
                    url: url,
                    title: title,
                    charset: charset,
                    textSample: textSample,
                    html: html
                )
            }
        }

        func didReceiveReplyMessage(_ message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
            guard message.name == "qyConvertBatch",
                  let dict = message.body as? [String: Any],
                  let texts = dict["texts"] as? [String] else {
                replyHandler([], nil)
                return
            }
            let activeMode: ConvertMode = convertMode == .off ? .tw2sp : convertMode
            let quotes = convertQuotes
            DispatchQueue.global(qos: .userInitiated).async {
                let converted = ChineseConverter.shared.convertBatch(texts, mode: activeMode, convertQuotes: quotes)
                DispatchQueue.main.async {
                    replyHandler(converted, nil)
                }
            }
        }
    }
}
