import Combine
import Foundation

/// 章节内存/SQLite 协调缓存、后台静默预加载（后续 2 章）与一键批量离线缓存（20 / 50 / 100 / 全部）
@MainActor
public final class OfflineCacheService: ObservableObject {
    public static let shared = OfflineCacheService()
    /// 传入 `count <= 0` 表示缓存后续全部未读章节
    public static let cacheAllCount: Int = 0

    @Published public private(set) var progress: OfflineCacheProgress?
    @Published public private(set) var lastFinishedMessage: String?

    private let database: DatabaseManager
    private let fetcher: WebPageFetcher
    private var batchTask: Task<Void, Never>?
    private var inFlightURLs = Set<String>()

    public init(database: DatabaseManager = .shared, fetcher: WebPageFetcher = .shared) {
        self.database = database
        self.fetcher = fetcher
    }

    /// 优先从 SQLite 命中；未命中则抓取、拼接分页并写回离线缓存
    public func getOrFetchChapter(
        url: String,
        bookID: String,
        referer: String? = nil,
        fallbackCharset: String? = nil,
        customFilters: [String] = [],
        forceRefresh: Bool = false
    ) async throws -> NovelChapter {
        if !forceRefresh, let cached = await database.loadCachedChapter(url: url) {
            return cached
        }
        let chapter = try await fetcher.fetchAndExtractChapter(
            urlString: url,
            referer: referer,
            fallbackCharset: fallbackCharset,
            customFilters: customFilters,
            allowWebViewFallback: true
        )
        let resolvedBookID = bookID.isEmpty
            ? NovelChapter.makeBookID(tocURL: chapter.tocURL, chapterURL: chapter.url, bookTitle: chapter.bookTitle)
            : bookID
        await database.saveCachedChapter(chapter, bookID: resolvedBookID)
        if !NovelExtractor.isSameURL(url, chapter.url) {
            var alias = chapter
            alias.url = url
            await database.saveCachedChapter(alias, bookID: resolvedBookID)
        }
        return chapter
    }

    /// 后台静默预加载从 startChapter 起算的后续 count 章（默认 2 章）
    public func prefetchUpcoming(
        from startChapter: NovelChapter,
        count: Int = 2,
        bookID: String,
        customFilters: [String]
    ) {
        guard count > 0, !startChapter.nextURL.isEmpty else { return }
        let startNext = startChapter.nextURL
        let referer = startChapter.url
        let charset = startChapter.charset

        Task(priority: .utility) { [weak self] in
            guard let self else { return }
            var cursor = startNext
            var currentReferer = referer
            var remaining = count

            while remaining > 0 && !cursor.isEmpty && !Task.isCancelled {
                let key = NovelChapter.normalizeURLKey(cursor) ?? cursor
                let alreadyBusy = self.inFlightURLs.contains(key)
                if alreadyBusy { break }
                self.inFlightURLs.insert(key)
                defer { self.inFlightURLs.remove(key) }

                do {
                    let chap = try await self.getOrFetchChapter(
                        url: cursor,
                        bookID: bookID,
                        referer: currentReferer,
                        fallbackCharset: charset,
                        customFilters: customFilters
                    )
                    currentReferer = chap.url
                    cursor = chap.nextURL
                    remaining -= 1
                } catch {
                    break
                }
            }
        }
    }

    /// 取消正在进行的批量离线缓存任务
    public func cancelBatchDownload() {
        batchTask?.cancel()
        batchTask = nil
        if var current = progress {
            current.isRunning = false
            progress = current
            lastFinishedMessage = "已取消缓存（已完成 \(current.completed)/\(current.total) 章）"
        }
    }

    public func dismissProgressBanner() {
        if progress?.isRunning == false {
            progress = nil
        }
        lastFinishedMessage = nil
    }

    /// 一键批量缓存后续 N 章（20 / 50 / 100 / 全部[count <= 0]）：
    /// 优先沿目录列表定位当前章向后抓取；若站点无目录链接，则自动顺着 nextURL 链顺序抓取。
    public func startBatchDownload(
        bookID: String,
        bookTitle: String,
        currentChapterURL: String,
        tocURL: String,
        fallbackNextURL: String = "",
        count: Int,
        customFilters: [String]
    ) {
        batchTask?.cancel()
        lastFinishedMessage = nil

        let isCacheAll = count <= 0
        let targetCount = isCacheAll ? 500 : max(1, count)
        progress = OfflineCacheProgress(
            bookID: bookID,
            bookTitle: bookTitle,
            total: isCacheAll ? 1 : targetCount,
            currentTitle: isCacheAll ? "正在读取完整目录…" : "正在准备章节队列…",
            isRunning: true
        )

        batchTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }

            var tocTargets: [TocItem] = []
            var reachedLatestInToc = false
            if !tocURL.isEmpty {
                var toc = await self.database.loadToc(tocURL: tocURL)
                if toc.isEmpty || isCacheAll {
                    if let fetched = try? await self.fetcher.fetchToc(urlString: tocURL), !fetched.isEmpty {
                        toc = fetched
                        await self.database.saveToc(tocURL: tocURL, items: fetched)
                    }
                }
                if !toc.isEmpty {
                    if let currentIdx = toc.firstIndex(where: { NovelExtractor.isSameURL($0.url, currentChapterURL) }) {
                        let start = min(toc.count, currentIdx + 1)
                        let end = isCacheAll ? toc.count : min(toc.count, start + targetCount)
                        if start < end {
                            tocTargets = Array(toc[start..<end])
                        } else {
                            reachedLatestInToc = true
                        }
                    } else {
                        tocTargets = isCacheAll ? toc : Array(toc.prefix(targetCount))
                    }
                }
            }

            if reachedLatestInToc {
                if !Task.isCancelled {
                    self.progress = OfflineCacheProgress(
                        bookID: bookID,
                        bookTitle: bookTitle,
                        total: 0,
                        completed: 0,
                        currentTitle: "已是当前最新章节，暂无后续章节可缓存",
                        isRunning: false
                    )
                    self.lastFinishedMessage = "《\(bookTitle)》已是当前最新章节，暂无后续章节可缓存"
                }
                self.batchTask = nil
                return
            }

            if !tocTargets.isEmpty {
                await self.downloadFromTocList(
                    tocTargets,
                    bookID: bookID,
                    bookTitle: bookTitle,
                    referer: tocURL,
                    customFilters: customFilters
                )
            } else {
                await self.downloadFollowingNextChain(
                    startURL: fallbackNextURL,
                    currentURL: currentChapterURL,
                    count: targetCount,
                    bookID: bookID,
                    bookTitle: bookTitle,
                    customFilters: customFilters
                )
            }

            if var finished = self.progress, !Task.isCancelled {
                finished.isRunning = false
                self.progress = finished
                self.lastFinishedMessage = "《\(bookTitle)》离线缓存完成：成功 \(finished.completed) 章（含已缓存 \(finished.skippedCached) 章），失败 \(finished.failed) 章"
            }
            self.batchTask = nil
        }
    }

    private func downloadFromTocList(
        _ targets: [TocItem],
        bookID: String,
        bookTitle: String,
        referer: String,
        customFilters: [String]
    ) async {
        let converter = ChineseConverter.shared
        let existingURLs = await database.cachedURLs(forBookID: bookID)
        var completed = 0
        var skipped = 0
        var failed = 0

        progress = OfflineCacheProgress(
            bookID: bookID,
            bookTitle: bookTitle,
            total: targets.count,
            currentTitle: "开始下载…",
            isRunning: true
        )

        var pending: [TocItem] = []
        for item in targets {
            let key = NovelChapter.normalizeURLKey(item.url) ?? item.url
            if existingURLs.contains(key) {
                completed += 1
                skipped += 1
            } else {
                pending.append(item)
            }
        }

        progress?.completed = completed
        progress?.skippedCached = skipped

        // 礼貌并发度 = 2，兼顾速度与避免触发小说站限流
        let chunkSize = 2
        var idx = 0
        while idx < pending.count && !Task.isCancelled {
            let end = min(pending.count, idx + chunkSize)
            let batch = Array(pending[idx..<end])
            idx = end

            if let first = batch.first {
                progress?.currentTitle = converter.convert(first.title, mode: .tw2sp, convertQuotes: true)
            }

            let fetcher = self.fetcher
            let database = self.database
            let results = await withTaskGroup(of: Bool.self) { group in
                for item in batch {
                    group.addTask {
                        guard !Task.isCancelled else { return false }
                        do {
                            let chap = try await fetcher.fetchAndExtractChapter(
                                urlString: item.url,
                                referer: referer,
                                customFilters: customFilters,
                                allowWebViewFallback: false
                            )
                            await database.saveCachedChapter(chap, bookID: bookID)
                            return true
                        } catch {
                            return false
                        }
                    }
                }
                var outcomes: [Bool] = []
                for await ok in group {
                    outcomes.append(ok)
                }
                return outcomes
            }

            for ok in results {
                if ok { completed += 1 } else { failed += 1 }
            }
            progress?.completed = completed
            progress?.failed = failed
        }
    }

    private func downloadFollowingNextChain(
        startURL: String,
        currentURL: String,
        count: Int,
        bookID: String,
        bookTitle: String,
        customFilters: [String]
    ) async {
        let converter = ChineseConverter.shared
        var cursor = startURL
        var referer = currentURL

        if cursor.isEmpty, let cachedCurrent = await database.loadCachedChapter(url: currentURL) {
            cursor = cachedCurrent.nextURL
        }

        var completed = 0
        var skipped = 0
        var failed = 0
        var visited = Set<String>([NovelChapter.normalizeURLKey(currentURL) ?? currentURL])

        for _ in 0..<count {
            if Task.isCancelled || cursor.isEmpty { break }
            let key = NovelChapter.normalizeURLKey(cursor) ?? cursor
            if visited.contains(key) { break }
            visited.insert(key)

            let wasCached = await database.isChapterCached(url: cursor)
            do {
                let chap = try await getOrFetchChapter(
                    url: cursor,
                    bookID: bookID,
                    referer: referer,
                    customFilters: customFilters
                )
                completed += 1
                if wasCached { skipped += 1 }
                referer = chap.url
                cursor = chap.nextURL
                progress?.completed = completed
                progress?.skippedCached = skipped
                progress?.currentTitle = converter.convert(chap.title, mode: .tw2sp, convertQuotes: true)
            } catch {
                failed += 1
                progress?.failed = failed
                break
            }
        }

        if completed + failed < count {
            progress?.total = max(1, completed + failed)
        }
    }
}
