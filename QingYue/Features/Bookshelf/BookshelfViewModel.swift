import Combine
import Foundation

@MainActor
final class BookshelfViewModel: ObservableObject {
    @Published private(set) var books: [BookRecord] = []
    @Published private(set) var totalCachedCount: Int = 0
    @Published var searchText: String = ""
    @Published private(set) var isCheckingUpdates: Bool = false
    @Published var statusToast: String?

    private let database: DatabaseManager
    private let fetcher: WebPageFetcher
    private var toastTask: Task<Void, Never>?

    init(database: DatabaseManager = .shared, fetcher: WebPageFetcher = .shared) {
        self.database = database
        self.fetcher = fetcher
    }

    var filteredBooks: [BookRecord] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return books }
        return books.filter {
            $0.title.lowercased().contains(query)
                || $0.lastChapterTitle.lowercased().contains(query)
                || $0.latestChapterTitle.lowercased().contains(query)
                || $0.sourceHost.lowercased().contains(query)
        }
    }

    func reload() async {
        books = await database.fetchBooks()
        totalCachedCount = await database.totalCachedChapterCount()
    }

    func togglePin(_ book: BookRecord) async {
        await database.togglePinBook(id: book.id)
        await reload()
    }

    func renameBook(_ book: BookRecord, newTitle: String) async {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        await database.renameBook(id: book.id, newTitle: trimmed)
        await reload()
        showToast("已重命名为《\(trimmed)》")
    }

    func remove(_ book: BookRecord) async {
        await database.removeBook(id: book.id, alsoDeleteCache: true)
        await reload()
    }

    func clearCache(for book: BookRecord) async {
        await database.clearCachedChapters(bookID: book.id)
        await reload()
    }

    func clearAllCaches() async {
        await database.clearAllCachedChapters()
        await reload()
    }

    /// 检查书架追更新章节（下拉刷新或菜单触发）
    func checkUpdates() async {
        await reload()
        guard !isCheckingUpdates else { return }
        let candidates = books.filter { !$0.tocURL.isEmpty }
        guard !candidates.isEmpty else {
            showToast("书架暂无带目录链接的书籍")
            return
        }

        isCheckingUpdates = true
        defer { isCheckingUpdates = false }

        let database = self.database
        let fetcher = self.fetcher
        let convertMode = SettingsStore.shared.settings.convertMode
        let convertQuotes = SettingsStore.shared.settings.convertQuotes

        var updatedBookCount = 0
        var checkedCount = 0
        let chunkSize = 3
        var idx = 0

        while idx < candidates.count {
            let end = min(candidates.count, idx + chunkSize)
            let batch = Array(candidates[idx..<end])
            idx = end

            let batchResults = await withTaskGroup(of: (checked: Bool, unread: Int).self) { group in
                for book in batch {
                    group.addTask {
                        do {
                            let toc = try await fetcher.fetchToc(urlString: book.tocURL)
                            guard !toc.isEmpty else { return (false, 0) }
                            await database.saveToc(tocURL: book.tocURL, items: toc)
                            let unread: Int
                            if let curIdx = toc.firstIndex(where: { NovelExtractor.isSameURL($0.url, book.lastChapterURL) }) {
                                unread = max(0, toc.count - 1 - curIdx)
                            } else {
                                unread = 0
                            }
                            let latestRaw = toc.last?.title ?? ""
                            let latestTitle = ChineseConverter.shared.convert(
                                latestRaw,
                                mode: convertMode,
                                convertQuotes: convertQuotes
                            )
                            await database.updateBookTracking(
                                id: book.id,
                                latestChapterTitle: latestTitle,
                                unreadCount: unread,
                                checkedAt: Date()
                            )
                            return (true, unread)
                        } catch {
                            return (false, 0)
                        }
                    }
                }
                var out: [(checked: Bool, unread: Int)] = []
                for await r in group {
                    out.append(r)
                }
                return out
            }

            for r in batchResults {
                if r.checked { checkedCount += 1 }
                if r.unread > 0 { updatedBookCount += 1 }
            }
        }

        await reload()
        if checkedCount == 0 {
            showToast("追更检查失败，请检查网络连接")
        } else if updatedBookCount > 0 {
            showToast("追更完成：\(updatedBookCount) 本书有未读新章节")
        } else {
            showToast("追更完成：已检查 \(checkedCount) 本书，均已是最新")
        }
    }

    func showToast(_ message: String) {
        toastTask?.cancel()
        statusToast = message
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            self?.statusToast = nil
        }
    }
}
