import Combine
import Foundation
import WebKit

@MainActor
final class BrowserViewModel: ObservableObject {
    @Published var isShowingStartPage: Bool = true
    @Published var currentURLString: String = ""
    @Published var addressInput: String = ""
    @Published var pageTitle: String = ""
    @Published var isLoading: Bool = false
    @Published var estimatedProgress: Double = 0
    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false

    @Published var detectedChapter: NovelChapter?
    @Published var detectedKind: PageKind = .other
    @Published var showReaderBanner: Bool = false
    @Published var showTraditionalBanner: Bool = false
    @Published var isPageConvertedInPlace: Bool = false
    @Published var isCurrentBookmarked: Bool = false
    @Published var isCurrentHostAutoEnter: Bool = false

    @Published private(set) var bookmarks: [BookmarkItem] = []
    @Published private(set) var history: [HistoryItem] = []
    @Published var toastMessage: String?

    /// 当命中「记住本站自动进入」或全站自动进入时由 BrowserView 消费
    @Published var pendingAutoEnterChapter: NovelChapter?

    weak var webView: WKWebView?

    private let database: DatabaseManager
    private let settingsStore: SettingsStore
    private var detectGeneration: Int = 0
    private var recentlyExitedURL: String = ""
    private var toastTask: Task<Void, Never>?

    init(database: DatabaseManager = .shared, settingsStore: SettingsStore = .shared) {
        self.database = database
        self.settingsStore = settingsStore
    }

    var currentHost: String {
        URL(string: currentURLString)?.host?.lowercased() ?? ""
    }

    var displayAddressText: String {
        if isShowingStartPage {
            return "搜索小说或输入网址"
        }
        if !pageTitle.isEmpty {
            return pageTitle
        }
        return currentHost.isEmpty ? currentURLString : currentHost
    }

    var quickLinks: [BookmarkItem] {
        bookmarks.filter(\.isQuickLink)
    }

    func loadStoredData() async {
        bookmarks = await database.fetchBookmarks()
        history = await database.fetchHistory(limit: 120)
        await refreshCurrentPageFlags()
    }

    func refreshCurrentPageFlags() async {
        guard !currentURLString.isEmpty else {
            isCurrentBookmarked = false
            isCurrentHostAutoEnter = false
            return
        }
        isCurrentBookmarked = await database.isBookmarked(url: currentURLString)
        let host = currentHost
        isCurrentHostAutoEnter = host.isEmpty ? false : await database.isAutoEnterEnabled(host: host)
    }

    func submitAddress(_ rawInput: String) {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        guard let targetURL = resolveInputToURL(trimmed, engine: settingsStore.settings.searchEngine) else {
            showToast("无法识别该网址")
            return
        }
        navigate(to: targetURL.absoluteString)
    }

    func resolveInputToURL(_ input: String, engine: SearchEngine) -> URL? {
        if input.hasPrefix("http://") || input.hasPrefix("https://") {
            return URL(string: input)
                ?? input.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URL.init(string:))
        }
        let hasSpace = input.contains(where: \.isWhitespace)
        let looksLikeDomain = !hasSpace && input.contains(".") && !input.hasPrefix(".") && !input.hasSuffix(".")
        if looksLikeDomain {
            let candidate = "https://\(input)"
            if let url = URL(string: candidate), url.host != nil {
                return url
            }
        }
        return engine.searchURL(for: input)
    }

    func navigate(to urlString: String) {
        guard let url = URL(string: urlString)
            ?? urlString.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URL.init(string:)) else {
            showToast("无效链接")
            return
        }
        isShowingStartPage = false
        resetDetectionState()
        currentURLString = url.absoluteString
        addressInput = url.absoluteString
        webView?.load(URLRequest(url: url))
    }

    func goHome() {
        webView?.stopLoading()
        isShowingStartPage = true
        isLoading = false
        estimatedProgress = 0
        currentURLString = ""
        addressInput = ""
        pageTitle = ""
        resetDetectionState()
    }

    func goBack() {
        if webView?.canGoBack == true {
            webView?.goBack()
        } else if !isShowingStartPage {
            goHome()
        }
    }

    func goForward() {
        webView?.goForward()
    }

    func reloadOrStop() {
        guard !isShowingStartPage else { return }
        if isLoading {
            webView?.stopLoading()
        } else {
            webView?.reload()
        }
    }

    func resetDetectionState() {
        detectGeneration += 1
        detectedChapter = nil
        detectedKind = .other
        showReaderBanner = false
        showTraditionalBanner = false
        isPageConvertedInPlace = false
    }

    func markRecentlyExited(url: String) {
        recentlyExitedURL = url
    }

    func didCommitNavigation(url: String) {
        if !url.isEmpty && url != "about:blank" {
            isShowingStartPage = false
            currentURLString = url
            addressInput = url
            resetDetectionState()
            Task { await refreshCurrentPageFlags() }
        }
    }

    func didFinishNavigation(url: String, title: String) {
        guard !url.isEmpty && url != "about:blank" else { return }
        isShowingStartPage = false
        currentURLString = url
        addressInput = url
        pageTitle = title

        Task {
            await database.recordHistory(url: url, title: title.isEmpty ? url : title)
            history = await database.fetchHistory(limit: 120)
            await refreshCurrentPageFlags()
        }

        triggerPageDetection()
        // 针对延迟 JS 渲染的小说页补检一次
        let gen = detectGeneration
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard let self, self.detectGeneration == gen, !self.isShowingStartPage else { return }
            if self.detectedKind == .other {
                self.triggerPageDetection()
            }
        }
    }

    func triggerPageDetection() {
        webView?.evaluateJavaScript("window.__qyTriggerDetect && window.__qyTriggerDetect();", completionHandler: nil)
    }

    func handlePageSnapshot(url: String, title: String, charset: String, textSample: String, html: String) {
        guard !isShowingStartPage, !html.isEmpty else { return }
        if !title.isEmpty { pageTitle = title }
        let generation = detectGeneration
        let customFilters = settingsStore.settings.customFilters
        let globalAuto = settingsStore.settings.autoEnterGlobal
        let host = URL(string: url)?.host?.lowercased() ?? ""

        Task.detached(priority: .userInitiated) {
            let result = NovelExtractor.detectPageKind(
                html: html,
                url: url,
                charset: charset.isEmpty ? "utf-8" : charset,
                customFilters: customFilters
            )
            let tradStats = ChineseConverter.shared.detectTraditionalStats(textSample)

            await MainActor.run { [weak self] in
                guard let self, self.detectGeneration == generation else { return }
                self.detectedKind = result.kind
                self.detectedChapter = result.chapter

                switch result.kind {
                case .chapter:
                    self.showTraditionalBanner = false
                    if let chapter = result.chapter {
                        self.showReaderBanner = true
                        Task {
                            let hostAuto = host.isEmpty ? false : await self.database.isAutoEnterEnabled(host: host)
                            let wasJustExited = NovelExtractor.isSameURL(self.recentlyExitedURL, chapter.url)
                            if (hostAuto || globalAuto) && !wasJustExited {
                                self.pendingAutoEnterChapter = chapter
                            }
                        }
                    }
                case .toc:
                    self.showReaderBanner = false
                    self.showTraditionalBanner = tradStats.looksTraditional
                case .other:
                    self.showReaderBanner = false
                    self.showTraditionalBanner = tradStats.looksTraditional
                }
            }
        }
    }

    /// 用户手动强制尝试对当前页进入小说模式
    func forceExtractCurrentChapter(completion: @escaping (NovelChapter?) -> Void) {
        if let existing = detectedChapter, !existing.blocks.isEmpty {
            completion(existing)
            return
        }
        guard let webView else {
            completion(nil)
            return
        }
        let customFilters = settingsStore.settings.customFilters
        webView.evaluateJavaScript("window.__qySnapshotDocument ? window.__qySnapshotDocument() : null;") { [weak self] raw, _ in
            guard let dict = raw as? [String: Any],
                  let html = dict["html"] as? String,
                  let url = dict["url"] as? String else {
                Task { @MainActor in
                    self?.showToast("当前页面未能提取到有效小说正文")
                    completion(nil)
                }
                return
            }
            let charset = dict["charset"] as? String ?? "utf-8"
            Task.detached(priority: .userInitiated) {
                let chapter = NovelExtractor.extractChapter(
                    fromHTML: html,
                    url: url,
                    charset: charset,
                    customFilters: customFilters
                )
                await MainActor.run {
                    if let chapter, !chapter.blocks.isEmpty {
                        self?.detectedChapter = chapter
                        completion(chapter)
                    } else {
                        self?.showToast("当前页面未能提取到有效小说正文")
                        completion(nil)
                    }
                }
            }
        }
    }

    func toggleInPlaceTraditionalConversion() {
        guard let webView, !isShowingStartPage else { return }
        if isPageConvertedInPlace {
            webView.evaluateJavaScript("window.__qyRestorePageInPlace && window.__qyRestorePageInPlace();") { [weak self] _, _ in
                Task { @MainActor in
                    self?.isPageConvertedInPlace = false
                    self?.showToast("已恢复网页原始繁体")
                }
            }
        } else {
            webView.callAsyncJavaScript(
                "return window.__qyConvertPageInPlace ? await window.__qyConvertPageInPlace() : 0;",
                arguments: [:],
                in: nil,
                in: .page
            ) { [weak self] result in
                Task { @MainActor in
                    switch result {
                    case .success(let val):
                        let count = (val as? Int) ?? 0
                        self?.isPageConvertedInPlace = true
                        self?.showToast(count > 0 ? "已转换 \(count) 处繁体为大陆简体" : "当前页已为简体")
                    case .failure:
                        self?.showToast("原地繁转简失败")
                    }
                }
            }
        }
    }

    func toggleBookmarkForCurrentPage() async {
        guard !currentURLString.isEmpty, !isShowingStartPage else { return }
        if isCurrentBookmarked {
            await database.removeBookmark(url: currentURLString)
            showToast("已取消书签")
        } else {
            let title = pageTitle.isEmpty ? currentHost : settingsStore.convert(pageTitle)
            await database.upsertBookmark(title: title, url: currentURLString, isQuickLink: true)
            showToast("已添加到书签与首页快捷入口")
        }
        await loadStoredData()
    }

    func toggleAutoEnterForCurrentHost() async {
        let host = currentHost
        guard !host.isEmpty else { return }
        let next = !isCurrentHostAutoEnter
        await database.setAutoEnter(host: host, enabled: next)
        isCurrentHostAutoEnter = next
        showToast(next ? "已记住 \(host) 自动进入小说模式" : "已取消 \(host) 自动进入")
    }

    func enableAutoEnterForHost(_ host: String) async {
        guard !host.isEmpty else { return }
        await database.setAutoEnter(host: host, enabled: true)
        if host.lowercased() == currentHost {
            isCurrentHostAutoEnter = true
        }
        showToast("已记住 \(host) 自动进入小说模式")
    }

    func addBookmark(title: String, url: String) async {
        let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let resolved = resolveInputToURL(trimmedURL, engine: settingsStore.settings.searchEngine) else {
            showToast("书签网址格式无效")
            return
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        await database.upsertBookmark(
            title: cleanTitle.isEmpty ? (resolved.host ?? resolved.absoluteString) : cleanTitle,
            url: resolved.absoluteString,
            isQuickLink: true
        )
        await loadStoredData()
    }

    func removeBookmark(url: String) async {
        await database.removeBookmark(url: url)
        await loadStoredData()
    }

    func removeHistory(url: String) async {
        await database.removeHistory(url: url)
        history = await database.fetchHistory(limit: 120)
    }

    func clearHistory() async {
        await database.clearHistory()
        history = []
    }

    func showToast(_ message: String) {
        toastTask?.cancel()
        toastMessage = message
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }
}
