import Foundation

/// 本地书架书籍记录
public struct BookRecord: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var title: String
    public var originalTitle: String
    public var sourceHost: String
    public var tocURL: String
    public var lastChapterURL: String
    public var lastChapterTitle: String
    public var isPinned: Bool
    public var isCustomTitle: Bool
    public var latestChapterTitle: String
    public var unreadChapterCount: Int
    public var lastCheckedAt: Date?
    public var updatedAt: Date
    public var createdAt: Date
    public var cachedChapterCount: Int

    public init(
        id: String,
        title: String,
        originalTitle: String,
        sourceHost: String,
        tocURL: String,
        lastChapterURL: String,
        lastChapterTitle: String,
        isPinned: Bool = false,
        isCustomTitle: Bool = false,
        latestChapterTitle: String = "",
        unreadChapterCount: Int = 0,
        lastCheckedAt: Date? = nil,
        updatedAt: Date = Date(),
        createdAt: Date = Date(),
        cachedChapterCount: Int = 0
    ) {
        self.id = id
        self.title = title
        self.originalTitle = originalTitle
        self.sourceHost = sourceHost
        self.tocURL = tocURL
        self.lastChapterURL = lastChapterURL
        self.lastChapterTitle = lastChapterTitle
        self.isPinned = isPinned
        self.isCustomTitle = isCustomTitle
        self.latestChapterTitle = latestChapterTitle
        self.unreadChapterCount = unreadChapterCount
        self.lastCheckedAt = lastCheckedAt
        self.updatedAt = updatedAt
        self.createdAt = createdAt
        self.cachedChapterCount = cachedChapterCount
    }
}

/// 单章精确阅读进度
public struct ChapterProgress: Hashable, Codable, Sendable {
    public var chapterURL: String
    public var bookID: String
    public var scrollRatio: Double
    public var pageIndex: Int
    public var updatedAt: Date

    public init(
        chapterURL: String,
        bookID: String,
        scrollRatio: Double = 0,
        pageIndex: Int = 0,
        updatedAt: Date = Date()
    ) {
        self.chapterURL = chapterURL
        self.bookID = bookID
        self.scrollRatio = scrollRatio
        self.pageIndex = pageIndex
        self.updatedAt = updatedAt
    }
}

/// 浏览器书签
public struct BookmarkItem: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var title: String
    public var url: String
    public var isQuickLink: Bool
    public var createdAt: Date

    public init(
        id: String = UUID().uuidString,
        title: String,
        url: String,
        isQuickLink: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.url = url
        self.isQuickLink = isQuickLink
        self.createdAt = createdAt
    }

    public var host: String {
        URL(string: url)?.host ?? url
    }
}

/// 浏览历史条目
public struct HistoryItem: Identifiable, Hashable, Codable, Sendable {
    public var id: String { url }
    public var url: String
    public var title: String
    public var visitedAt: Date

    public init(url: String, title: String, visitedAt: Date = Date()) {
        self.url = url
        self.title = title
        self.visitedAt = visitedAt
    }

    public var host: String {
        URL(string: url)?.host ?? url
    }
}

/// 批量离线缓存进度状态
public struct OfflineCacheProgress: Equatable, Sendable {
    public var bookID: String
    public var bookTitle: String
    public var total: Int
    public var completed: Int
    public var skippedCached: Int
    public var failed: Int
    public var currentTitle: String
    public var isRunning: Bool

    public init(
        bookID: String,
        bookTitle: String,
        total: Int,
        completed: Int = 0,
        skippedCached: Int = 0,
        failed: Int = 0,
        currentTitle: String = "",
        isRunning: Bool = true
    ) {
        self.bookID = bookID
        self.bookTitle = bookTitle
        self.total = total
        self.completed = completed
        self.skippedCached = skippedCached
        self.failed = failed
        self.currentTitle = currentTitle
        self.isRunning = isRunning
    }

    public var fraction: Double {
        guard total > 0 else { return 0 }
        return min(1.0, Double(completed + failed) / Double(total))
    }
}
