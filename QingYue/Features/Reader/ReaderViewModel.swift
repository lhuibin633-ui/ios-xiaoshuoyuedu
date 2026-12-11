import Combine
import Foundation
import UIKit

enum ReaderPanel: String, Identifiable {
    case toc
    case cache
    case autoTTS
    case theme
    case settings
    case aiProofread

    var id: String { rawValue }
}

struct ParagraphActionTarget: Identifiable, Equatable {
    let id = UUID()
    let chapterURL: String
    let blockIndex: Int
    let text: String
}

enum SleepTimerOption: Equatable, Hashable, Identifiable {
    case off
    case minutes(Int)
    case afterCurrentChapter

    static let presets: [SleepTimerOption] = [
        .off,
        .minutes(15),
        .minutes(30),
        .minutes(60),
        .afterCurrentChapter,
    ]

    var id: String {
        switch self {
        case .off: return "off"
        case .minutes(let m): return "min_\(m)"
        case .afterCurrentChapter: return "chapter"
        }
    }

    var label: String {
        switch self {
        case .off: return "关闭"
        case .minutes(let m): return "\(m)分"
        case .afterCurrentChapter: return "本章后"
        }
    }
}

/// 沉浸阅读器核心状态机：章节队列、分页拼接、预加载后 2 章、进度节流持久化、目录、自动滚屏、听书、定时关闭与音量键翻页
@MainActor
final class ReaderViewModel: ObservableObject {
    @Published private(set) var chapters: [NovelChapter] = []
    @Published private(set) var activeChapterIndex: Int = 0
    @Published private(set) var isInitialLoading: Bool = true
    @Published private(set) var errorMessage: String?
    @Published private(set) var isLoadingNext: Bool = false
    @Published private(set) var isLoadingPrev: Bool = false
    @Published private(set) var isRefreshingChapter: Bool = false
    @Published private(set) var nextChapterLoadFailed: Bool = false

    @Published var isHUDOpen: Bool = false
    @Published var activePanel: ReaderPanel?
    @Published var toastMessage: String?
    @Published var pendingVerification: VerificationRequest?
    @Published var selectedParagraph: ParagraphActionTarget?
    @Published var brightnessOverlayText: String?

    // 本地乱码体检与 AI 精校状态
    @Published private(set) var activeChapterQuality: ChapterQualityReport = .clean
    @Published private(set) var isAIProofreading: Bool = false
    @Published private(set) var aiLastStatusMessage: String?

    // 滚动模式同步令牌
    @Published private(set) var scrollResetToken: Int = 0
    @Published private(set) var pendingScrollRatio: Double?
    @Published var scrollProgressRatio: Double = 0
    @Published var isAutoScrolling: Bool = false

    // 睡眠定时关闭（同时作用于听书与自动滚屏）
    @Published private(set) var sleepTimerOption: SleepTimerOption = .off
    @Published private(set) var sleepRemainingSeconds: Int = 0

    // 左右分页状态
    @Published var pagedPageIndex: Int = 0
    @Published var pagedPageCount: Int = 1
    @Published private(set) var pagedCommandToken: Int = 0
    @Published private(set) var pagedTargetRatioOnChapterLoad: Double = 0
    @Published private(set) var pagedAnimateNextCommand: Bool = false

    // 听书高亮（章节 URL + 原始内容块索引）
    @Published private(set) var ttsHighlightChapterURL: String = ""
    @Published private(set) var ttsHighlightBlockIndex: Int = -1

    // 目录状态
    @Published private(set) var tocItems: [TocItem] = []
    @Published private(set) var isTocLoading: Bool = false
    @Published var tocReversed: Bool = false
    @Published var tocSearchQuery: String = ""
    @Published private(set) var cachedChapterURLs: Set<String> = []
    @Published private(set) var bookCachedCount: Int = 0

    // 站点自动进入开关状态
    @Published private(set) var isCurrentHostAutoEnter: Bool = false
    /// 自定义过滤规则版本号，触发 Scroll/Paged 视图重绘
    @Published private(set) var contentRevision: Int = 0

    let bookID: String
    private let fallbackBookTitle: String
    private let fallbackTocURL: String
    private let initialPayload: ReaderLaunchPayload
    private let database: DatabaseManager
    private let cacheService: OfflineCacheService
    private let settingsStore: SettingsStore
    private let speechManager: SpeechManager
    private let volumeHandler = VolumeButtonHandler()

    private var memoryCache: [String: NovelChapter] = [:]
    private var originalChaptersBeforeAI: [String: NovelChapter] = [:]
    private var autoFixedURLs = Set<String>()
    private var tocLoadedURL: String = ""
    private var ttsBlockIndexMap: [Int] = []
    private var saveProgressTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var brightnessOverlayTask: Task<Void, Never>?
    private var sleepTimerTask: Task<Void, Never>?
    private var preloadMemoryTask: Task<Void, Never>?
    private var pendingVerificationRetry: (() async -> Void)?
    private var isNavigatingChapter = false
    private var isClosed = false

    init(
        payload: ReaderLaunchPayload,
        database: DatabaseManager = .shared,
        cacheService: OfflineCacheService = .shared,
        settingsStore: SettingsStore = .shared,
        speechManager: SpeechManager = .shared
    ) {
        self.initialPayload = payload
        self.bookID = payload.bookID
        self.fallbackBookTitle = payload.fallbackBookTitle
        self.fallbackTocURL = payload.fallbackTocURL
        self.database = database
        self.cacheService = cacheService
        self.settingsStore = settingsStore
        self.speechManager = speechManager
        bindSpeechCallbacks()
        bindVolumeButtons()
    }

    var activeChapter: NovelChapter? {
        guard !chapters.isEmpty else { return nil }
        let safeIdx = max(0, min(activeChapterIndex, chapters.count - 1))
        return chapters[safeIdx]
    }

    var effectiveTocURL: String {
        if let toc = activeChapter?.tocURL, !toc.isEmpty { return toc }
        return fallbackTocURL
    }

    var displayBookTitle: String {
        if let raw = activeChapter?.bookTitle, !raw.isEmpty {
            return tr(raw)
        }
        return fallbackBookTitle.isEmpty ? "清阅小说" : fallbackBookTitle
    }

    var displayChapterTitle: String {
        guard let chap = activeChapter else { return "加载中…" }
        return tr(chap.title)
    }

    var progressLabel: String {
        if settingsStore.settings.pageMode == .paged {
            return "\(pagedPageIndex + 1) / \(max(1, pagedPageCount)) 页"
        }
        let pct = Int((max(0, min(1, scrollProgressRatio)) * 100).rounded())
        return "\(pct)%"
    }

    var hudProgressLabel: String {
        let base = settingsStore.settings.pageMode == .paged ? progressLabel : "本章 \(progressLabel)"
        if let idx = activeTocIndex, !tocItems.isEmpty {
            return "第 \(idx + 1) / \(tocItems.count) 章 · \(base)"
        }
        return base
    }

    var activeTocIndex: Int? {
        guard let url = activeChapter?.url, !tocItems.isEmpty else { return nil }
        return tocItems.firstIndex(where: { NovelExtractor.isSameURL($0.url, url) })
    }

    var hasPrevChapterForActive: Bool {
        guard let active = activeChapter else { return false }
        return !resolvedPrevURL(for: active).isEmpty
    }

    var hasNextChapterForActive: Bool {
        guard let active = activeChapter else { return false }
        return !resolvedNextURL(for: active).isEmpty
    }

    var hasNextChapterForLast: Bool {
        guard let last = chapters.last else { return false }
        return !resolvedNextURL(for: last).isEmpty
    }

    var canRestoreActiveChapterOriginal: Bool {
        guard let cur = activeChapter else { return false }
        let key = NovelChapter.normalizeURLKey(cur.url) ?? cur.url
        return originalChaptersBeforeAI[key] != nil
    }

    var sleepTimerBadgeText: String? {
        switch sleepTimerOption {
        case .off:
            return nil
        case .afterCurrentChapter:
            return "本章后停"
        case .minutes:
            guard sleepRemainingSeconds > 0 else { return nil }
            let mins = sleepRemainingSeconds / 60
            let secs = sleepRemainingSeconds % 60
            return String(format: "%02d:%02d", mins, secs)
        }
    }

    func resolvedNextURL(for chapter: NovelChapter) -> String {
        if !chapter.nextURL.isEmpty { return chapter.nextURL }
        guard !tocItems.isEmpty,
              let idx = tocItems.firstIndex(where: { NovelExtractor.isSameURL($0.url, chapter.url) }),
              idx + 1 < tocItems.count else {
            return ""
        }
        return tocItems[idx + 1].url
    }

    func resolvedPrevURL(for chapter: NovelChapter) -> String {
        if !chapter.prevURL.isEmpty { return chapter.prevURL }
        guard !tocItems.isEmpty,
              let idx = tocItems.firstIndex(where: { NovelExtractor.isSameURL($0.url, chapter.url) }),
              idx > 0 else {
            return ""
        }
        return tocItems[idx - 1].url
    }

    var filteredTocItems: [TocItem] {
        var list = tocReversed ? Array(tocItems.reversed()) : tocItems
        let query = tocSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !query.isEmpty {
            list = list.filter { tr($0.title).lowercased().contains(query) || $0.title.lowercased().contains(query) }
        }
        return list
    }

    func tr(_ text: String) -> String {
        settingsStore.convert(text)
    }

    // MARK: - 生命周期

    func start() async {
        isClosed = false
        errorMessage = nil
        updateVolumeKeyActivation()

        if let initial = initialPayload.initialChapter {
            chapters = [initial]
            activeChapterIndex = 0
            storeInMemory(initial)
            isInitialLoading = false
            await database.saveCachedChapter(initial, bookID: resolvedBookID(for: initial))
            await afterChapterActivated(initial, restoreSavedProgress: true)

            // 后台自动拼接同章分页（如 ch1.html + ch1_2.html）
            if !initial.nextPageURL.isEmpty {
                let filters = settingsStore.settings.customFilters
                let stitched = await ChapterStitcher.stitchSubpages(
                    initialChapter: initial,
                    customFilters: filters,
                    maxSubpages: 8
                ) { subURL in
                    let page = try await WebPageFetcher.shared.fetchHTML(
                        urlString: subURL,
                        referer: initial.url,
                        fallbackCharset: initial.charset
                    )
                    return (html: page.html, finalURL: page.finalURL, charset: page.charset)
                }
                guard !isClosed else { return }
                if let idx = chapters.firstIndex(where: { NovelExtractor.isSameURL($0.url, initial.url) }),
                   stitched.blocks.count > initial.blocks.count {
                    chapters[idx] = stitched
                    storeInMemory(stitched)
                    contentRevision += 1
                    await database.saveCachedChapter(stitched, bookID: resolvedBookID(for: stitched))
                    showToast("已自动拼接本章全部 \(stitched.stitchedPages) 页")
                    prefetchUpcoming(from: stitched)
                }
            } else {
                prefetchUpcoming(from: initial)
            }
        } else {
            isInitialLoading = true
            do {
                let loaded = try await fetchChapter(url: initialPayload.chapterURL, referer: nil)
                guard !isClosed else { return }
                chapters = [loaded]
                activeChapterIndex = 0
                isInitialLoading = false
                await afterChapterActivated(loaded, restoreSavedProgress: true)
                prefetchUpcoming(from: loaded)
            } catch WebFetchError.verificationRequired(let verifyURL) {
                guard !isClosed else { return }
                isInitialLoading = false
                errorMessage = "该网站需要完成人机验证"
                presentVerification(urlString: verifyURL) { [weak self] in
                    await self?.start()
                }
            } catch {
                guard !isClosed else { return }
                isInitialLoading = false
                errorMessage = error.localizedDescription
            }
        }
        await refreshCacheStats()
        // 仅读取本地已缓存目录（不发网络请求），彻底避免进章时后台联网抓目录触发网站风控
        await loadCachedTocOnly()
        inspectActiveChapterQuality(allowAutoFix: true)
    }

    func cleanupOnExit() {
        isClosed = true
        isAutoScrolling = false
        saveProgressTask?.cancel()
        brightnessOverlayTask?.cancel()
        sleepTimerTask?.cancel()
        preloadMemoryTask?.cancel()
        pendingVerification = nil
        pendingVerificationRetry = nil
        sleepTimerOption = .off
        sleepRemainingSeconds = 0
        saveProgressNow()
        volumeHandler.stop()
        speechManager.onParagraphChanged = nil
        speechManager.onChapterFinished = nil
        speechManager.onNextChapterCommand = nil
        speechManager.onPrevChapterCommand = nil
        if speechManager.isActive {
            speechManager.stop()
        }
    }

    func retryInitialLoad() {
        Task { await start() }
    }

    func updateVolumeKeyActivation() {
        let shouldEnable = !isClosed
            && settingsStore.settings.pageMode == .paged
            && settingsStore.settings.volumeKeyPaging
            && !speechManager.isActive
        volumeHandler.setActive(shouldEnable)
    }

    // MARK: - 章节读写与预加载

    private func resolvedBookID(for chapter: NovelChapter) -> String {
        if !bookID.isEmpty { return bookID }
        return NovelChapter.makeBookID(tocURL: chapter.tocURL, chapterURL: chapter.url, bookTitle: chapter.bookTitle)
    }

    private func storeInMemory(_ chapter: NovelChapter) {
        let key = NovelChapter.normalizeURLKey(chapter.url) ?? chapter.url
        memoryCache[key] = chapter
    }

    private func fetchChapter(url: String, referer: String?, forceRefresh: Bool = false) async throws -> NovelChapter {
        let key = NovelChapter.normalizeURLKey(url) ?? url
        if !forceRefresh, let cached = memoryCache[key] {
            return cached
        }
        let chapter = try await cacheService.getOrFetchChapter(
            url: url,
            bookID: bookID,
            referer: referer,
            fallbackCharset: activeChapter?.charset,
            customFilters: settingsStore.settings.customFilters,
            forceRefresh: forceRefresh
        )
        storeInMemory(chapter)
        if !NovelExtractor.isSameURL(url, chapter.url) {
            memoryCache[key] = chapter
        }
        return chapter
    }

    private func prefetchUpcoming(from chapter: NovelChapter) {
        guard settingsStore.settings.autoPreload else { return }
        // 仅礼貌预加载下 1 章，避免多章并发触发人机验证
        cacheService.prefetchUpcoming(
            from: chapter,
            count: 1,
            bookID: resolvedBookID(for: chapter),
            customFilters: settingsStore.settings.customFilters
        )
    }

    private func presentVerification(urlString: String, retry: @escaping () async -> Void) {
        guard !isClosed, pendingVerification == nil, let url = URL(string: urlString) else { return }
        isAutoScrolling = false
        pendingVerificationRetry = retry
        pendingVerification = VerificationRequest(url: url)
    }

    func handleVerificationCompleted(chapter: NovelChapter?, for request: VerificationRequest) {
        if let host = request.url.host {
            WebPageFetcher.shared.markHostPrefersWebView(host)
        }
        let retry = pendingVerificationRetry
        pendingVerification = nil
        pendingVerificationRetry = nil
        nextChapterLoadFailed = false

        Task { [weak self] in
            guard let self, !self.isClosed else { return }
            if let chapter {
                self.storeInMemory(chapter)
                if let reqKey = NovelChapter.normalizeURLKey(request.url.absoluteString) {
                    self.memoryCache[reqKey] = chapter
                }
                let bID = self.resolvedBookID(for: chapter)
                await self.database.saveCachedChapter(chapter, bookID: bID)
                if !NovelExtractor.isSameURL(request.url.absoluteString, chapter.url) {
                    var alias = chapter
                    alias.url = request.url.absoluteString
                    await self.database.saveCachedChapter(alias, bookID: bID)
                }
                self.showToast("验证完成，已自动继续阅读")
            } else {
                self.showToast("验证完成，正在继续加载…")
            }
            if let retry {
                await retry()
            }
        }
    }

    func handleVerificationCancelled() {
        pendingVerification = nil
        pendingVerificationRetry = nil
        showToast("已取消验证，可随时点击重试")
    }

    func handleVerificationSheetDismissed() {
        if pendingVerification == nil {
            pendingVerificationRetry = nil
        }
    }

    private func afterChapterActivated(_ chapter: NovelChapter, restoreSavedProgress: Bool) async {
        let bID = resolvedBookID(for: chapter)
        let titleSimplified = ChineseConverter.shared.convert(
            chapter.bookTitle.isEmpty ? fallbackBookTitle : chapter.bookTitle,
            mode: settingsStore.settings.convertMode,
            convertQuotes: settingsStore.settings.convertQuotes
        )
        let chapterSimplified = tr(chapter.title)

        await database.upsertBook(
            id: bID,
            title: titleSimplified,
            originalTitle: chapter.bookTitle.isEmpty ? fallbackBookTitle : chapter.bookTitle,
            sourceHost: chapter.host,
            tocURL: chapter.tocURL.isEmpty ? fallbackTocURL : chapter.tocURL,
            lastChapterURL: chapter.url,
            lastChapterTitle: chapterSimplified
        )

        isCurrentHostAutoEnter = chapter.host.isEmpty ? false : await database.isAutoEnterEnabled(host: chapter.host)

        if restoreSavedProgress, let saved = await database.loadProgress(chapterURL: chapter.url) {
            scrollProgressRatio = saved.scrollRatio
            pendingScrollRatio = saved.scrollRatio > 0.01 ? saved.scrollRatio : nil
            pagedPageIndex = max(0, saved.pageIndex)
            pagedTargetRatioOnChapterLoad = -1 // 表示优先使用 pagedPageIndex
        } else {
            scrollProgressRatio = 0
            pendingScrollRatio = nil
        }
        scrollResetToken += 1
        pagedAnimateNextCommand = false
        pagedCommandToken += 1
    }

    func jumpToChapter(url: String, initialRatio: Double = 0, autoStartTTS: Bool = false) async {
        guard !url.isEmpty, !isNavigatingChapter else { return }
        isNavigatingChapter = true
        defer { isNavigatingChapter = false }

        let wasSpeaking = autoStartTTS || speechManager.isPlaying
        if speechManager.isActive {
            speechManager.stop(deactivateSession: !wasSpeaking)
        }
        isAutoScrolling = false
        nextChapterLoadFailed = false

        let key = NovelChapter.normalizeURLKey(url) ?? url
        if memoryCache[key] == nil {
            showToast("正在加载章节…")
        }

        do {
            let nextChapter = try await fetchChapter(url: url, referer: activeChapter?.url)
            guard !isClosed else { return }
            chapters = [nextChapter]
            activeChapterIndex = 0
            pagedTargetRatioOnChapterLoad = max(0, min(1, initialRatio))
            pagedPageIndex = 0
            scrollProgressRatio = initialRatio
            pendingScrollRatio = initialRatio > 0.01 ? initialRatio : nil
            activePanel = nil
            isHUDOpen = false

            await recordBookAndHost(for: nextChapter)
            scrollResetToken += 1
            pagedAnimateNextCommand = false
            pagedCommandToken += 1

            prefetchUpcoming(from: nextChapter)
            await refreshCacheStats()
            inspectActiveChapterQuality(allowAutoFix: true)
            showToast(tr(nextChapter.title))

            if wasSpeaking {
                startTTS(fromBlockIndex: 0)
            }
        } catch WebFetchError.verificationRequired(let verifyURL) {
            presentVerification(urlString: verifyURL) { [weak self] in
                await self?.jumpToChapter(url: url, initialRatio: initialRatio, autoStartTTS: wasSpeaking)
            }
        } catch {
            showToast("章节加载失败：\(error.localizedDescription)")
        }
    }

    func jumpToTocIndex(_ index: Int) async {
        guard index >= 0, index < tocItems.count else { return }
        let target = tocItems[index]
        if let cur = activeChapter, NovelExtractor.isSameURL(cur.url, target.url) { return }
        await jumpToChapter(url: target.url, initialRatio: 0)
    }

    func jumpToPageIndex(_ index: Int) {
        guard settingsStore.settings.pageMode == .paged else { return }
        let clamped = max(0, min(index, max(0, pagedPageCount - 1)))
        guard clamped != pagedPageIndex else { return }
        pagedPageIndex = clamped
        pagedAnimateNextCommand = false
        pagedCommandToken += 1
        scheduleSaveProgress()
    }

    /// 强制重新联网抓取当前章节（跳过本地缓存）
    func refreshCurrentChapter() async {
        guard !isRefreshingChapter, let cur = activeChapter else { return }
        isRefreshingChapter = true
        defer { isRefreshingChapter = false }
        showToast("正在重新抓取本章…")

        do {
            let refreshed = try await fetchChapter(url: cur.url, referer: effectiveTocURL.isEmpty ? nil : effectiveTocURL, forceRefresh: true)
            guard !isClosed else { return }
            if let idx = chapters.firstIndex(where: { NovelExtractor.isSameURL($0.url, cur.url) }) {
                chapters[idx] = refreshed
            } else {
                chapters = [refreshed]
                activeChapterIndex = 0
            }
            nextChapterLoadFailed = false
            contentRevision += 1
            await recordBookAndHost(for: refreshed)
            await refreshCacheStats()
            let normKey = NovelChapter.normalizeURLKey(cur.url) ?? cur.url
            originalChaptersBeforeAI.removeValue(forKey: normKey)
            autoFixedURLs.remove(normKey)
            inspectActiveChapterQuality(allowAutoFix: true)
            showToast("已重新抓取：\(tr(refreshed.title))")
        } catch WebFetchError.verificationRequired(let verifyURL) {
            presentVerification(urlString: verifyURL) { [weak self] in
                guard let self else { return }
                let key = NovelChapter.normalizeURLKey(cur.url) ?? cur.url
                if let verified = self.memoryCache[key] {
                    if let idx = self.chapters.firstIndex(where: { NovelExtractor.isSameURL($0.url, cur.url) }) {
                        self.chapters[idx] = verified
                    }
                    self.nextChapterLoadFailed = false
                    self.contentRevision += 1
                    await self.recordBookAndHost(for: verified)
                    await self.refreshCacheStats()
                } else {
                    await self.refreshCurrentChapter()
                }
            }
        } catch {
            showToast("重新抓取失败：\(error.localizedDescription)")
        }
    }

    /// 提前将下一章拉入内存，保证左右分页滑到末页时无缝进入下一章
    func preloadNextChapterIntoMemory() {
        guard let active = activeChapter else { return }
        let nextURL = resolvedNextURL(for: active)
        guard !nextURL.isEmpty else { return }
        let key = NovelChapter.normalizeURLKey(nextURL) ?? nextURL
        if memoryCache[key] != nil { return }

        preloadMemoryTask?.cancel()
        preloadMemoryTask = Task { [weak self] in
            guard let self else { return }
            _ = try? await self.fetchChapter(url: nextURL, referer: active.url)
        }
    }

    private func recordBookAndHost(for chapter: NovelChapter) async {
        let bID = resolvedBookID(for: chapter)
        let titleSimplified = tr(chapter.bookTitle.isEmpty ? fallbackBookTitle : chapter.bookTitle)
        await database.upsertBook(
            id: bID,
            title: titleSimplified,
            originalTitle: chapter.bookTitle.isEmpty ? fallbackBookTitle : chapter.bookTitle,
            sourceHost: chapter.host,
            tocURL: chapter.tocURL.isEmpty ? fallbackTocURL : chapter.tocURL,
            lastChapterURL: chapter.url,
            lastChapterTitle: tr(chapter.title)
        )
        isCurrentHostAutoEnter = chapter.host.isEmpty ? false : await database.isAutoEnterEnabled(host: chapter.host)
        await syncBookUnreadCount(for: chapter)
    }

    private func syncBookUnreadCount(for chapter: NovelChapter) async {
        guard !tocItems.isEmpty,
              let curIdx = tocItems.firstIndex(where: { NovelExtractor.isSameURL($0.url, chapter.url) }) else {
            return
        }
        let unread = max(0, tocItems.count - 1 - curIdx)
        let latest = tocItems.last.map { tr($0.title) } ?? ""
        await database.updateBookTracking(
            id: resolvedBookID(for: chapter),
            latestChapterTitle: latest,
            unreadCount: unread,
            checkedAt: Date()
        )
    }

    func goNextChapter(autoStartTTS: Bool = false) async {
        guard let active = activeChapter else { return }
        var next = resolvedNextURL(for: active)
        if next.isEmpty && tocItems.isEmpty && !effectiveTocURL.isEmpty {
            await loadTocIfNeeded(silent: true)
            next = resolvedNextURL(for: active)
        }
        guard !next.isEmpty else {
            showToast("已是当前最新章节")
            return
        }
        await jumpToChapter(url: next, initialRatio: 0, autoStartTTS: autoStartTTS)
    }

    func goPrevChapter(toLastPage: Bool = false, autoStartTTS: Bool = false) async {
        guard let active = activeChapter else { return }
        var prev = resolvedPrevURL(for: active)
        if prev.isEmpty && tocItems.isEmpty && !effectiveTocURL.isEmpty {
            await loadTocIfNeeded(silent: true)
            prev = resolvedPrevURL(for: active)
        }
        guard !prev.isEmpty else {
            showToast("已是第一章")
            return
        }
        await jumpToChapter(url: prev, initialRatio: toLastPage ? 1.0 : 0.0, autoStartTTS: autoStartTTS)
    }

    /// 滚屏模式：触底自动无缝追加下一章（支持目录兜底，最多保留 10 章防止内存上涨）
    func appendNextChapterInScroll(userTriggeredRetry: Bool = false) async {
        guard !isLoadingNext, let last = chapters.last else { return }
        if nextChapterLoadFailed && !userTriggeredRetry { return }

        var nextURL = resolvedNextURL(for: last)
        if nextURL.isEmpty && tocItems.isEmpty && !effectiveTocURL.isEmpty {
            await loadTocIfNeeded(silent: true)
            guard !isClosed, let currentLast = chapters.last else { return }
            nextURL = resolvedNextURL(for: currentLast)
        }
        guard !nextURL.isEmpty else { return }
        if chapters.contains(where: { NovelExtractor.isSameURL($0.url, nextURL) }) { return }

        isLoadingNext = true
        nextChapterLoadFailed = false
        defer { isLoadingNext = false }

        do {
            let nextChap = try await fetchChapter(url: nextURL, referer: last.url)
            guard !isClosed else { return }
            if chapters.contains(where: { NovelExtractor.isSameURL($0.url, nextChap.url) }) { return }
            chapters.append(nextChap)
            if chapters.count > 10 && activeChapterIndex > 2 {
                chapters.removeFirst()
                activeChapterIndex = max(0, activeChapterIndex - 1)
            }
            prefetchUpcoming(from: nextChap)
            await refreshCacheStats()
        } catch WebFetchError.verificationRequired(let verifyURL) {
            nextChapterLoadFailed = true
            presentVerification(urlString: verifyURL) { [weak self] in
                await self?.appendNextChapterInScroll(userTriggeredRetry: true)
            }
        } catch {
            nextChapterLoadFailed = true
            showToast("自动获取下一章失败：\(error.localizedDescription)")
        }
    }

    /// 滚屏模式：顶部加载上一章
    func prependPrevChapterInScroll() async {
        guard !isLoadingPrev, let first = chapters.first else { return }
        let prevURL = resolvedPrevURL(for: first)
        guard !prevURL.isEmpty else { return }
        if chapters.contains(where: { NovelExtractor.isSameURL($0.url, prevURL) }) { return }

        isLoadingPrev = true
        defer { isLoadingPrev = false }

        do {
            let prevChap = try await fetchChapter(url: prevURL, referer: first.url)
            guard !isClosed else { return }
            if chapters.contains(where: { NovelExtractor.isSameURL($0.url, prevChap.url) }) { return }
            chapters.insert(prevChap, at: 0)
            activeChapterIndex += 1
        } catch WebFetchError.verificationRequired(let verifyURL) {
            presentVerification(urlString: verifyURL) { [weak self] in
                await self?.prependPrevChapterInScroll()
            }
        } catch {
            showToast("上一章加载失败：\(error.localizedDescription)")
        }
    }

    func handleScrollSpy(chapterURL: String, ratio: Double) {
        scrollProgressRatio = max(0, min(1, ratio))
        if let idx = chapters.firstIndex(where: { NovelExtractor.isSameURL($0.url, chapterURL) }),
           idx != activeChapterIndex {
            let movedForward = idx > activeChapterIndex
            activeChapterIndex = idx
            let current = chapters[idx]
            if movedForward && isAutoScrolling && sleepTimerOption == .afterCurrentChapter {
                isAutoScrolling = false
                setSleepTimer(.off, showToastMessage: false)
                showToast("本章已读完，自动滚屏定时停止")
            }
            Task {
                await recordBookAndHost(for: current)
                prefetchUpcoming(from: current)
            }
            inspectActiveChapterQuality(allowAutoFix: true)
        }
        scheduleSaveProgress()
    }

    func clearPendingScrollRatio() {
        pendingScrollRatio = nil
    }

    // MARK: - 左右分页控制

    func updatePagedState(pageIndex: Int, pageCount: Int) {
        pagedPageCount = max(1, pageCount)
        pagedPageIndex = max(0, min(pageIndex, pagedPageCount - 1))
        if pagedPageIndex >= max(0, pagedPageCount - 2) {
            preloadNextChapterIntoMemory()
        }
        scheduleSaveProgress()
    }

    func turnToNextPage() {
        if pagedPageIndex < pagedPageCount - 1 {
            pagedPageIndex += 1
            pagedAnimateNextCommand = true
            pagedCommandToken += 1
            scheduleSaveProgress()
        } else {
            Task { await goNextChapter() }
        }
    }

    func turnToPrevPage() {
        if pagedPageIndex > 0 {
            pagedPageIndex -= 1
            pagedAnimateNextCommand = true
            pagedCommandToken += 1
            scheduleSaveProgress()
        } else {
            Task { await goPrevChapter(toLastPage: true) }
        }
    }

    func consumePagedTargetRatio() -> Double {
        let value = pagedTargetRatioOnChapterLoad
        pagedTargetRatioOnChapterLoad = -1
        return value
    }

    func switchPageMode(to mode: PageMode) {
        if mode == .paged {
            isAutoScrolling = false
        }
        settingsStore.update { $0.pageMode = mode }
        pagedTargetRatioOnChapterLoad = mode == .paged ? scrollProgressRatio : -1
        scrollResetToken += 1
        pagedAnimateNextCommand = false
        pagedCommandToken += 1
        updateVolumeKeyActivation()
    }

    // MARK: - 进度持久化

    private func scheduleSaveProgress() {
        saveProgressTask?.cancel()
        saveProgressTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 550_000_000)
            guard !Task.isCancelled else { return }
            self?.saveProgressNow()
        }
    }

    private func saveProgressNow() {
        guard let chap = activeChapter else { return }
        let ratio: Double
        if settingsStore.settings.pageMode == .paged {
            ratio = pagedPageCount > 1 ? Double(pagedPageIndex) / Double(pagedPageCount - 1) : 0
        } else {
            ratio = scrollProgressRatio
        }
        let prog = ChapterProgress(
            chapterURL: chap.url,
            bookID: resolvedBookID(for: chap),
            scrollRatio: (ratio * 1000).rounded() / 1000,
            pageIndex: pagedPageIndex,
            updatedAt: Date()
        )
        let db = database
        Task.detached(priority: .utility) {
            await db.saveProgress(prog)
        }
    }

    // MARK: - HUD 与面板动作

    func toggleHUD() {
        if activePanel != nil {
            activePanel = nil
            return
        }
        isHUDOpen.toggle()
    }

    func dismissHUDAndPanels() {
        activePanel = nil
        isHUDOpen = false
    }

    func openPanel(_ panel: ReaderPanel) {
        if activePanel == panel {
            activePanel = nil
            return
        }
        activePanel = panel
        if panel == .toc {
            Task { await loadTocIfNeeded() }
        } else if panel == .cache {
            Task { await refreshCacheStats() }
        }
    }

    func cycleConvertMode() {
        let next = settingsStore.settings.convertMode.next()
        settingsStore.update { $0.convertMode = next }
        contentRevision += 1
        showToast(next.toastMessage)
        if speechManager.isPlaying {
            let currentBlk = ttsHighlightBlockIndex >= 0 ? ttsHighlightBlockIndex : 0
            startTTS(fromBlockIndex: currentBlk)
        }
    }

    func toggleHostAutoEnter() async {
        guard let host = activeChapter?.host, !host.isEmpty else { return }
        let next = !isCurrentHostAutoEnter
        await database.setAutoEnter(host: host, enabled: next)
        isCurrentHostAutoEnter = next
        showToast(next ? "已开启 \(host) 自动进入小说模式" : "已取消 \(host) 自动进入")
    }

    func applyCustomFilters(_ rawText: String) async {
        let rules = rawText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        settingsStore.update { $0.customFilters = rules }
        let regexes = NovelExtractor.compileCustomFilters(rules)
        chapters = chapters.map { chap in
            var copy = chap
            copy.blocks = chap.blocks.filter { block in
                guard case .text(let line) = block else { return true }
                return !NovelExtractor.isNoiseParagraph(line, customRegexes: regexes)
            }
            return copy
        }
        memoryCache.removeAll()
        for chap in chapters {
            storeInMemory(chap)
        }
        contentRevision += 1
        showToast("已保存并应用 \(rules.count) 条净化规则")
    }

    func bumpContentRevision() {
        contentRevision += 1
        inspectActiveChapterQuality(allowAutoFix: false)
    }

    // MARK: - 本地乱码检测、AI 精校与编码切换

    func inspectActiveChapterQuality(allowAutoFix: Bool) {
        guard let cur = activeChapter else {
            activeChapterQuality = .clean
            return
        }
        let report = GarbledTextDetector.analyze(
            chapter: cur,
            mode: settingsStore.settings.convertMode,
            convertQuotes: settingsStore.settings.convertQuotes
        )
        activeChapterQuality = report

        guard allowAutoFix, report.hasIssues else { return }
        let key = NovelChapter.normalizeURLKey(cur.url) ?? cur.url
        if report.kind == .possibleEncodingError {
            showToast("检测到疑似编码乱码，点顶栏 ✨ 可切换 GB18030/Big5 重抓")
            return
        }
        if report.kind == .localNoiseOrCorruption,
           settingsStore.settings.aiAutoFixOnDetect,
           !settingsStore.settings.aiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !autoFixedURLs.contains(key),
           !isAIProofreading {
            autoFixedURLs.insert(key)
            Task { [weak self] in
                await self?.runAIProofread(forceFullChapter: false, silentNoChange: true)
            }
        }
    }

    func runAIProofread(forceFullChapter: Bool, silentNoChange: Bool = false) async {
        guard !isAIProofreading, let cur = activeChapter else { return }
        let key = NovelChapter.normalizeURLKey(cur.url) ?? cur.url
        isAIProofreading = true
        aiLastStatusMessage = nil
        defer { isAIProofreading = false }

        if !silentNoChange {
            showToast(forceFullChapter ? "AI 正在深度精校全章…" : "AI 正在修复疑似乱码段落…")
        }

        do {
            let result = try await AIProofreadService.shared.proofreadChapter(
                cur,
                settings: settingsStore.settings,
                report: activeChapterQuality,
                forceFullChapter: forceFullChapter
            )
            guard !isClosed else { return }
            if result.fixedCount > 0 {
                if originalChaptersBeforeAI[key] == nil {
                    originalChaptersBeforeAI[key] = cur
                }
                if let idx = chapters.firstIndex(where: { NovelExtractor.isSameURL($0.url, cur.url) }) {
                    chapters[idx] = result.chapter
                }
                storeInMemory(result.chapter)
                await database.saveCachedChapter(result.chapter, bookID: resolvedBookID(for: result.chapter))
                contentRevision += 1
                inspectActiveChapterQuality(allowAutoFix: false)
                let msg = "AI 已修复 \(result.fixedCount) 段乱码/错字（已缓存）"
                aiLastStatusMessage = msg
                showToast(msg)
            } else {
                let msg = "已检查 \(result.inspectedCount) 段，未发现需要修复的内容"
                aiLastStatusMessage = msg
                if !silentNoChange {
                    showToast(msg)
                }
            }
        } catch {
            let msg = error.localizedDescription
            aiLastStatusMessage = msg
            if !silentNoChange {
                showToast(msg)
            }
        }
    }

    func restoreOriginalChapterBeforeAI() async {
        guard let cur = activeChapter else { return }
        let key = NovelChapter.normalizeURLKey(cur.url) ?? cur.url
        guard let original = originalChaptersBeforeAI.removeValue(forKey: key) else { return }
        if let idx = chapters.firstIndex(where: { NovelExtractor.isSameURL($0.url, cur.url) }) {
            chapters[idx] = original
        }
        storeInMemory(original)
        await database.saveCachedChapter(original, bookID: resolvedBookID(for: original))
        contentRevision += 1
        inspectActiveChapterQuality(allowAutoFix: false)
        aiLastStatusMessage = "已还原 AI 精校前原文"
        showToast("已还原 AI 精校前原文")
    }

    /// 强制以指定字符集重新抓取当前章（解决 GBK / Big5 / UTF-8 误判导致的整章编码乱码）
    func reloadCurrentChapterWithCharset(_ forcedCharset: String?) async {
        guard !isRefreshingChapter, let cur = activeChapter else { return }
        isRefreshingChapter = true
        defer { isRefreshingChapter = false }
        let label = forcedCharset?.uppercased() ?? "自动识别"
        showToast("正在以 \(label) 编码重抓本章…")

        do {
            let refreshed = try await cacheService.getOrFetchChapter(
                url: cur.url,
                bookID: resolvedBookID(for: cur),
                referer: effectiveTocURL.isEmpty ? nil : effectiveTocURL,
                fallbackCharset: nil,
                forcedCharset: forcedCharset,
                customFilters: settingsStore.settings.customFilters,
                forceRefresh: true
            )
            guard !isClosed else { return }
            let key = NovelChapter.normalizeURLKey(cur.url) ?? cur.url
            originalChaptersBeforeAI.removeValue(forKey: key)
            autoFixedURLs.remove(key)
            if let idx = chapters.firstIndex(where: { NovelExtractor.isSameURL($0.url, cur.url) }) {
                chapters[idx] = refreshed
            }
            storeInMemory(refreshed)
            contentRevision += 1
            inspectActiveChapterQuality(allowAutoFix: false)
            aiLastStatusMessage = "已切换为 \(refreshed.charset.uppercased()) 编码重新加载"
            showToast("已用 \(refreshed.charset.uppercased()) 编码重新加载")
        } catch WebFetchError.verificationRequired(let verifyURL) {
            presentVerification(urlString: verifyURL) { [weak self] in
                await self?.reloadCurrentChapterWithCharset(forcedCharset)
            }
        } catch {
            showToast("编码重抓失败：\(error.localizedDescription)")
        }
    }

    // MARK: - 长按段落快捷操作与手感微调

    func presentParagraphActions(chapterURL: String, blockIndex: Int, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        selectedParagraph = ParagraphActionTarget(
            chapterURL: chapterURL,
            blockIndex: blockIndex,
            text: trimmed
        )
    }

    func copySelectedParagraph() {
        guard let target = selectedParagraph else { return }
        UIPasteboard.general.string = target.text
        selectedParagraph = nil
        showToast("已复制该段文字")
    }

    func startTTSFromSelectedParagraph() {
        guard let target = selectedParagraph else { return }
        selectedParagraph = nil
        if let idx = chapters.firstIndex(where: { NovelExtractor.isSameURL($0.url, target.chapterURL) }) {
            activeChapterIndex = idx
        }
        dismissHUDAndPanels()
        startTTS(fromBlockIndex: target.blockIndex)
        showToast("已从选中段落开始听书")
    }

    func blockSelectedParagraph() async {
        guard let target = selectedParagraph else { return }
        selectedParagraph = nil
        var rules = settingsStore.settings.customFilters
        if !rules.contains(target.text) {
            rules.append(target.text)
        }
        await applyCustomFilters(rules.joined(separator: "\n"))
    }

    func adjustBrightnessByDrag(delta: Double) {
        let next = max(35, min(100, settingsStore.settings.brightness + delta))
        settingsStore.update { $0.brightness = next }
        brightnessOverlayText = "阅读亮度 \(Int(next.rounded()))%"
        brightnessOverlayTask?.cancel()
        brightnessOverlayTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            guard !Task.isCancelled else { return }
            self?.brightnessOverlayText = nil
        }
    }

    func resetTypographyDefaults() {
        settingsStore.update {
            $0.fontFamily = .pingfang
            $0.fontSize = 19
            $0.fontBold = false
            $0.letterSpacing = 0.4
            $0.lineHeight = 1.85
            $0.paragraphSpacing = 0.85
            $0.paddingX = 20
            $0.textIndent = true
        }
        showToast("已恢复默认舒适排版")
    }

    // MARK: - 目录与缓存统计

    /// 仅从本地 SQLite 加载已缓存目录（零网络请求）
    private func loadCachedTocOnly() async {
        let url = effectiveTocURL
        guard !url.isEmpty else { return }
        let cached = await database.loadToc(tocURL: url)
        if !cached.isEmpty {
            tocItems = cached
            tocLoadedURL = url
            if let active = activeChapter {
                await syncBookUnreadCount(for: active)
            }
        }
    }

    func loadTocIfNeeded(forceRefresh: Bool = false, silent: Bool = false) async {
        let url = effectiveTocURL
        guard !url.isEmpty else { return }
        if !forceRefresh && tocLoadedURL == url && !tocItems.isEmpty {
            await refreshCacheStats()
            return
        }
        if !silent {
            isTocLoading = true
        }
        defer {
            if !silent {
                isTocLoading = false
            }
        }

        if !forceRefresh {
            let cached = await database.loadToc(tocURL: url)
            if !cached.isEmpty {
                tocItems = cached
                tocLoadedURL = url
                if let active = activeChapter {
                    await syncBookUnreadCount(for: active)
                }
                await refreshCacheStats()
                // 本地已有目录缓存且非用户手动刷新时，直接复用不再发网络请求
                return
            }
        }

        do {
            let fetched = try await WebPageFetcher.shared.fetchToc(
                urlString: url,
                fallbackCharset: activeChapter?.charset
            )
            if !fetched.isEmpty {
                tocItems = fetched
                tocLoadedURL = url
                await database.saveToc(tocURL: url, items: fetched)
            }
        } catch WebFetchError.verificationRequired(let verifyURL) {
            if !silent {
                presentVerification(urlString: verifyURL) { [weak self] in
                    await self?.loadTocIfNeeded(forceRefresh: true, silent: false)
                }
            }
        } catch {
            if !silent && tocItems.isEmpty {
                showToast("目录抓取失败：\(error.localizedDescription)")
            }
        }
        if let active = activeChapter {
            await syncBookUnreadCount(for: active)
        }
        await refreshCacheStats()
    }

    func refreshCacheStats() async {
        let bID = activeChapter.map(resolvedBookID(for:)) ?? bookID
        guard !bID.isEmpty else { return }
        cachedChapterURLs = await database.cachedURLs(forBookID: bID)
        bookCachedCount = cachedChapterURLs.count
    }

    func startBatchCache(count: Int) {
        guard let chap = activeChapter else { return }
        let bID = resolvedBookID(for: chap)
        cacheService.startBatchDownload(
            bookID: bID,
            bookTitle: displayBookTitle,
            currentChapterURL: chap.url,
            tocURL: effectiveTocURL,
            fallbackNextURL: resolvedNextURL(for: chap),
            count: count,
            customFilters: settingsStore.settings.customFilters
        )
        showToast(count <= 0 ? "开始后台缓存后续全部章节" : "开始后台缓存后续 \(count) 章")
    }

    func clearCurrentBookCache() async {
        let bID = activeChapter.map(resolvedBookID(for:)) ?? bookID
        await database.clearCachedChapters(bookID: bID)
        memoryCache.removeAll()
        await refreshCacheStats()
        showToast("已清理本书离线缓存")
    }

    // MARK: - 自动滚屏

    func toggleAutoScroll() {
        if isAutoScrolling {
            isAutoScrolling = false
        } else {
            if settingsStore.settings.pageMode == .paged {
                switchPageMode(to: .scroll)
            }
            isAutoScrolling = true
            dismissHUDAndPanels()
        }
    }

    func adjustAutoScrollSpeed(delta: Double) {
        settingsStore.update {
            $0.autoScrollSpeed = max(15, min(140, $0.autoScrollSpeed + delta))
        }
    }

    // MARK: - 定时关闭（听书 / 自动滚屏）

    func setSleepTimer(_ option: SleepTimerOption, showToastMessage: Bool = true) {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepTimerOption = option

        switch option {
        case .off:
            sleepRemainingSeconds = 0
            if showToastMessage {
                showToast("已关闭定时停止")
            }
        case .afterCurrentChapter:
            sleepRemainingSeconds = 0
            if showToastMessage {
                showToast("已设定：本章结束后自动停止")
            }
        case .minutes(let mins):
            let total = max(60, mins * 60)
            sleepRemainingSeconds = total
            if showToastMessage {
                showToast("已设定 \(mins) 分钟后自动停止")
            }
            sleepTimerTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    guard !Task.isCancelled, let self else { return }
                    if self.sleepRemainingSeconds > 1 {
                        self.sleepRemainingSeconds -= 1
                    } else {
                        self.sleepRemainingSeconds = 0
                        self.sleepTimerOption = .off
                        self.isAutoScrolling = false
                        if self.speechManager.isActive {
                            self.stopTTS()
                        }
                        self.showToast("定时时间已到，已停止听书与滚屏")
                        return
                    }
                }
            }
        }
    }

    // MARK: - 后台锁屏听书

    private func bindSpeechCallbacks() {
        speechManager.onParagraphChanged = { [weak self] chapterURL, paraIdx in
            guard let self else { return }
            if paraIdx < 0 || paraIdx >= self.ttsBlockIndexMap.count {
                self.ttsHighlightChapterURL = ""
                self.ttsHighlightBlockIndex = -1
            } else {
                self.ttsHighlightChapterURL = chapterURL
                self.ttsHighlightBlockIndex = self.ttsBlockIndexMap[paraIdx]
            }
        }
        speechManager.onChapterFinished = { [weak self] in
            guard let self, !self.isClosed else { return }
            if self.sleepTimerOption == .afterCurrentChapter {
                self.setSleepTimer(.off, showToastMessage: false)
                self.stopTTS()
                self.showToast("本章朗读完毕，定时已停止")
                return
            }
            if let active = self.activeChapter {
                let next = self.resolvedNextURL(for: active)
                if !next.isEmpty {
                    await self.jumpToChapter(url: next, initialRatio: 0, autoStartTTS: true)
                    return
                }
            }
            self.speechManager.stop()
            self.updateVolumeKeyActivation()
            self.showToast("本章朗读完毕")
        }
        speechManager.onNextChapterCommand = { [weak self] in
            await self?.goNextChapter(autoStartTTS: true)
        }
        speechManager.onPrevChapterCommand = { [weak self] in
            await self?.goPrevChapter(toLastPage: false, autoStartTTS: true)
        }
    }

    private func bindVolumeButtons() {
        volumeHandler.onVolumeUp = { [weak self] in
            self?.turnToPrevPage()
        }
        volumeHandler.onVolumeDown = { [weak self] in
            self?.turnToNextPage()
        }
    }

    func startTTS(fromBlockIndex startBlock: Int = 0) {
        guard let chap = activeChapter else { return }
        var texts: [String] = []
        var mapping: [Int] = []
        for (idx, block) in chap.blocks.enumerated() {
            if case .text(let raw) = block {
                let converted = tr(raw).trimmingCharacters(in: .whitespacesAndNewlines)
                if !converted.isEmpty {
                    texts.append(converted)
                    mapping.append(idx)
                }
            }
        }
        guard !texts.isEmpty else {
            showToast("当前章节没有可朗读的文字")
            return
        }
        ttsBlockIndexMap = mapping
        let mappedStart = mapping.firstIndex(where: { $0 >= startBlock }) ?? 0
        isAutoScrolling = false
        speechManager.start(
            chapterURL: chap.url,
            bookTitle: displayBookTitle,
            chapterTitle: displayChapterTitle,
            paragraphs: texts,
            startIndex: mappedStart,
            rate: settingsStore.settings.ttsRate,
            voiceIdentifier: settingsStore.settings.ttsVoiceIdentifier
        )
        updateVolumeKeyActivation()
    }

    func stopTTS() {
        speechManager.stop()
        ttsHighlightChapterURL = ""
        ttsHighlightBlockIndex = -1
        updateVolumeKeyActivation()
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
