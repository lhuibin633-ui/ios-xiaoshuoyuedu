import Foundation
import SQLite3

/// 基于系统原生 SQLite3（WAL 模式）的线程安全持久化存储，全面兼容 iOS 16+
public actor DatabaseManager {
    public static let shared = DatabaseManager()

    private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private var db: OpaquePointer?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(databaseURL: URL? = nil) {
        let targetURL = databaseURL ?? Self.defaultDatabaseURL()
        do {
            let folder = targetURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var handle: OpaquePointer?
            let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
            if sqlite3_open_v2(targetURL.path, &handle, flags, nil) == SQLITE_OK {
                self.db = handle
                Self.bootstrap(db: handle)
            } else {
                if let handle { sqlite3_close(handle) }
            }
        } catch {
            self.db = nil
        }
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    private static func defaultDatabaseURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("QingYue", isDirectory: true)
            .appendingPathComponent("qingyue.sqlite")
    }

    private static func bootstrap(db: OpaquePointer?) {
        let sql = """
        PRAGMA journal_mode = WAL;
        PRAGMA foreign_keys = ON;
        PRAGMA busy_timeout = 5000;

        CREATE TABLE IF NOT EXISTS books (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            original_title TEXT NOT NULL,
            source_host TEXT NOT NULL,
            toc_url TEXT NOT NULL,
            last_chapter_url TEXT NOT NULL,
            last_chapter_title TEXT NOT NULL,
            is_pinned INTEGER NOT NULL DEFAULT 0,
            is_custom_title INTEGER NOT NULL DEFAULT 0,
            latest_chapter_title TEXT NOT NULL DEFAULT '',
            unread_chapter_count INTEGER NOT NULL DEFAULT 0,
            last_checked_at REAL NOT NULL DEFAULT 0,
            updated_at REAL NOT NULL,
            created_at REAL NOT NULL
        );

        CREATE TABLE IF NOT EXISTS chapter_progress (
            chapter_url TEXT PRIMARY KEY,
            book_id TEXT NOT NULL,
            scroll_ratio REAL NOT NULL DEFAULT 0,
            page_index INTEGER NOT NULL DEFAULT 0,
            updated_at REAL NOT NULL
        );

        CREATE TABLE IF NOT EXISTS cached_chapters (
            url TEXT PRIMARY KEY,
            book_id TEXT NOT NULL,
            title TEXT NOT NULL,
            book_title TEXT NOT NULL,
            blocks_json TEXT NOT NULL,
            prev_url TEXT NOT NULL,
            next_url TEXT NOT NULL,
            toc_url TEXT NOT NULL,
            stitched_pages INTEGER NOT NULL DEFAULT 1,
            charset TEXT NOT NULL DEFAULT 'utf-8',
            cached_at REAL NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_cached_chapters_book ON cached_chapters(book_id);

        CREATE TABLE IF NOT EXISTS toc_cache (
            toc_url TEXT PRIMARY KEY,
            items_json TEXT NOT NULL,
            updated_at REAL NOT NULL
        );

        CREATE TABLE IF NOT EXISTS bookmarks (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            url TEXT NOT NULL UNIQUE,
            is_quick_link INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL
        );

        CREATE TABLE IF NOT EXISTS browsing_history (
            url TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            visited_at REAL NOT NULL
        );

        CREATE TABLE IF NOT EXISTS auto_enter_hosts (
            host TEXT PRIMARY KEY,
            enabled INTEGER NOT NULL DEFAULT 1
        );
        """
        sqlite3_exec(db, sql, nil, nil, nil)

        // 兼容旧版本数据库的平滑列迁移（若列已存在则 SQLite 自动忽略）
        let migrations = [
            "ALTER TABLE books ADD COLUMN is_custom_title INTEGER NOT NULL DEFAULT 0;",
            "ALTER TABLE books ADD COLUMN latest_chapter_title TEXT NOT NULL DEFAULT '';",
            "ALTER TABLE books ADD COLUMN unread_chapter_count INTEGER NOT NULL DEFAULT 0;",
            "ALTER TABLE books ADD COLUMN last_checked_at REAL NOT NULL DEFAULT 0;",
        ]
        for migration in migrations {
            sqlite3_exec(db, migration, nil, nil, nil)
        }
    }

    private func bindText(_ stmt: OpaquePointer?, index: Int32, value: String) {
        value.withCString { ptr in
            sqlite3_bind_text(stmt, index, ptr, -1, sqliteTransient)
        }
    }

    private func columnText(_ stmt: OpaquePointer?, index: Int32) -> String {
        guard let ptr = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: ptr)
    }

    private func prepare(_ sql: String) -> OpaquePointer? {
        guard let db else { return nil }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            return nil
        }
        return stmt
    }

    // MARK: - 书架 (Books)

    public func upsertBook(
        id: String,
        title: String,
        originalTitle: String,
        sourceHost: String,
        tocURL: String,
        lastChapterURL: String,
        lastChapterTitle: String
    ) {
        let now = Date().timeIntervalSince1970
        let sql = """
        INSERT INTO books (id, title, original_title, source_host, toc_url, last_chapter_url, last_chapter_title, is_pinned, updated_at, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, 0, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            title = CASE WHEN books.is_custom_title = 1 THEN books.title ELSE excluded.title END,
            original_title = excluded.original_title,
            source_host = CASE WHEN excluded.source_host != '' THEN excluded.source_host ELSE books.source_host END,
            toc_url = CASE WHEN excluded.toc_url != '' THEN excluded.toc_url ELSE books.toc_url END,
            last_chapter_url = excluded.last_chapter_url,
            last_chapter_title = excluded.last_chapter_title,
            updated_at = excluded.updated_at;
        """
        guard let stmt = prepare(sql) else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: id)
        bindText(stmt, index: 2, value: title)
        bindText(stmt, index: 3, value: originalTitle)
        bindText(stmt, index: 4, value: sourceHost)
        bindText(stmt, index: 5, value: tocURL)
        bindText(stmt, index: 6, value: lastChapterURL)
        bindText(stmt, index: 7, value: lastChapterTitle)
        sqlite3_bind_double(stmt, 8, now)
        sqlite3_bind_double(stmt, 9, now)
        sqlite3_step(stmt)
    }

    public func fetchBooks() -> [BookRecord] {
        let sql = """
        SELECT b.id, b.title, b.original_title, b.source_host, b.toc_url,
               b.last_chapter_url, b.last_chapter_title, b.is_pinned,
               b.is_custom_title, b.latest_chapter_title, b.unread_chapter_count, b.last_checked_at,
               b.updated_at, b.created_at,
               (SELECT COUNT(*) FROM cached_chapters c WHERE c.book_id = b.id) AS cached_count
        FROM books b
        ORDER BY b.is_pinned DESC, b.updated_at DESC;
        """
        guard let stmt = prepare(sql) else { return [] }
        defer { sqlite3_finalize(stmt) }
        var rows: [BookRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let checkedTS = sqlite3_column_double(stmt, 11)
            rows.append(BookRecord(
                id: columnText(stmt, index: 0),
                title: columnText(stmt, index: 1),
                originalTitle: columnText(stmt, index: 2),
                sourceHost: columnText(stmt, index: 3),
                tocURL: columnText(stmt, index: 4),
                lastChapterURL: columnText(stmt, index: 5),
                lastChapterTitle: columnText(stmt, index: 6),
                isPinned: sqlite3_column_int(stmt, 7) != 0,
                isCustomTitle: sqlite3_column_int(stmt, 8) != 0,
                latestChapterTitle: columnText(stmt, index: 9),
                unreadChapterCount: Int(sqlite3_column_int(stmt, 10)),
                lastCheckedAt: checkedTS > 0 ? Date(timeIntervalSince1970: checkedTS) : nil,
                updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 12)),
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 13)),
                cachedChapterCount: Int(sqlite3_column_int(stmt, 14))
            ))
        }
        return rows
    }

    public func togglePinBook(id: String) {
        let sql = "UPDATE books SET is_pinned = CASE WHEN is_pinned = 0 THEN 1 ELSE 0 END WHERE id = ?;"
        guard let stmt = prepare(sql) else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: id)
        sqlite3_step(stmt)
    }

    public func renameBook(id: String, newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let sql = "UPDATE books SET title = ?, is_custom_title = 1 WHERE id = ?;"
        guard let stmt = prepare(sql) else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: trimmed)
        bindText(stmt, index: 2, value: id)
        sqlite3_step(stmt)
    }

    public func updateBookTracking(id: String, latestChapterTitle: String, unreadCount: Int, checkedAt: Date = Date()) {
        let sql = """
        UPDATE books
        SET latest_chapter_title = ?, unread_chapter_count = ?, last_checked_at = ?
        WHERE id = ?;
        """
        guard let stmt = prepare(sql) else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: latestChapterTitle)
        sqlite3_bind_int(stmt, 2, Int32(max(0, unreadCount)))
        sqlite3_bind_double(stmt, 3, checkedAt.timeIntervalSince1970)
        bindText(stmt, index: 4, value: id)
        sqlite3_step(stmt)
    }

    public func removeBook(id: String, alsoDeleteCache: Bool = true) {
        if let stmt = prepare("DELETE FROM books WHERE id = ?;") {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: id)
            sqlite3_step(stmt)
        }
        if alsoDeleteCache {
            clearCachedChapters(bookID: id)
        }
        if let stmt = prepare("DELETE FROM chapter_progress WHERE book_id = ?;") {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: id)
            sqlite3_step(stmt)
        }
    }

    // MARK: - 精确阅读进度 (ChapterProgress)

    public func saveProgress(_ progress: ChapterProgress) {
        let key = NovelChapter.normalizeURLKey(progress.chapterURL) ?? progress.chapterURL
        let sql = """
        INSERT INTO chapter_progress (chapter_url, book_id, scroll_ratio, page_index, updated_at)
        VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(chapter_url) DO UPDATE SET
            book_id = excluded.book_id,
            scroll_ratio = excluded.scroll_ratio,
            page_index = excluded.page_index,
            updated_at = excluded.updated_at;
        """
        guard let stmt = prepare(sql) else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: key)
        bindText(stmt, index: 2, value: progress.bookID)
        sqlite3_bind_double(stmt, 3, progress.scrollRatio)
        sqlite3_bind_int(stmt, 4, Int32(progress.pageIndex))
        sqlite3_bind_double(stmt, 5, progress.updatedAt.timeIntervalSince1970)
        sqlite3_step(stmt)
    }

    public func loadProgress(chapterURL: String) -> ChapterProgress? {
        let key = NovelChapter.normalizeURLKey(chapterURL) ?? chapterURL
        let sql = "SELECT chapter_url, book_id, scroll_ratio, page_index, updated_at FROM chapter_progress WHERE chapter_url = ? LIMIT 1;"
        guard let stmt = prepare(sql) else { return nil }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: key)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return ChapterProgress(
            chapterURL: columnText(stmt, index: 0),
            bookID: columnText(stmt, index: 1),
            scrollRatio: sqlite3_column_double(stmt, 2),
            pageIndex: Int(sqlite3_column_int(stmt, 3)),
            updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4))
        )
    }

    // MARK: - 离线章节缓存 (CachedChapters)

    public func saveCachedChapter(_ chapter: NovelChapter, bookID: String) {
        guard let data = try? encoder.encode(chapter.blocks),
              let json = String(data: data, encoding: .utf8) else { return }
        let key = NovelChapter.normalizeURLKey(chapter.url) ?? chapter.url
        let sql = """
        INSERT INTO cached_chapters (url, book_id, title, book_title, blocks_json, prev_url, next_url, toc_url, stitched_pages, charset, cached_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(url) DO UPDATE SET
            book_id = excluded.book_id,
            title = excluded.title,
            book_title = excluded.book_title,
            blocks_json = excluded.blocks_json,
            prev_url = excluded.prev_url,
            next_url = excluded.next_url,
            toc_url = excluded.toc_url,
            stitched_pages = excluded.stitched_pages,
            charset = excluded.charset,
            cached_at = excluded.cached_at;
        """
        guard let stmt = prepare(sql) else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: key)
        bindText(stmt, index: 2, value: bookID)
        bindText(stmt, index: 3, value: chapter.title)
        bindText(stmt, index: 4, value: chapter.bookTitle)
        bindText(stmt, index: 5, value: json)
        bindText(stmt, index: 6, value: chapter.prevURL)
        bindText(stmt, index: 7, value: chapter.nextURL)
        bindText(stmt, index: 8, value: chapter.tocURL)
        sqlite3_bind_int(stmt, 9, Int32(max(1, chapter.stitchedPages)))
        bindText(stmt, index: 10, value: chapter.charset)
        sqlite3_bind_double(stmt, 11, Date().timeIntervalSince1970)
        sqlite3_step(stmt)
    }

    public func loadCachedChapter(url: String) -> NovelChapter? {
        let key = NovelChapter.normalizeURLKey(url) ?? url
        let sql = """
        SELECT url, title, book_title, blocks_json, prev_url, next_url, toc_url, stitched_pages, charset
        FROM cached_chapters WHERE url = ? LIMIT 1;
        """
        guard let stmt = prepare(sql) else { return nil }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: key)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        let json = columnText(stmt, index: 3)
        guard let data = json.data(using: .utf8),
              let blocks = try? decoder.decode([ContentBlock].self, from: data) else { return nil }

        var charCount = 0
        var cnCount = 0
        for blk in blocks {
            if case .text(let txt) = blk {
                charCount += txt.count
                cnCount += NovelExtractor.countChinese(txt)
            }
        }

        return NovelChapter(
            url: columnText(stmt, index: 0),
            title: columnText(stmt, index: 1),
            bookTitle: columnText(stmt, index: 2),
            blocks: blocks,
            prevURL: columnText(stmt, index: 4),
            nextURL: columnText(stmt, index: 5),
            nextPageURL: "",
            tocURL: columnText(stmt, index: 6),
            textCharCount: charCount,
            cnCount: cnCount,
            stitchedPages: Int(sqlite3_column_int(stmt, 7)),
            charset: columnText(stmt, index: 8)
        )
    }

    public func isChapterCached(url: String) -> Bool {
        let key = NovelChapter.normalizeURLKey(url) ?? url
        guard let stmt = prepare("SELECT 1 FROM cached_chapters WHERE url = ? LIMIT 1;") else { return false }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: key)
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    public func cachedURLs(forBookID bookID: String) -> Set<String> {
        guard let stmt = prepare("SELECT url FROM cached_chapters WHERE book_id = ?;") else { return [] }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: bookID)
        var set = Set<String>()
        while sqlite3_step(stmt) == SQLITE_ROW {
            set.insert(columnText(stmt, index: 0))
        }
        return set
    }

    public func cachedChapterCount(bookID: String) -> Int {
        guard let stmt = prepare("SELECT COUNT(*) FROM cached_chapters WHERE book_id = ?;") else { return 0 }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: bookID)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int(stmt, 0))
    }

    public func totalCachedChapterCount() -> Int {
        guard let stmt = prepare("SELECT COUNT(*) FROM cached_chapters;") else { return 0 }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int(stmt, 0))
    }

    public func clearCachedChapters(bookID: String) {
        guard let stmt = prepare("DELETE FROM cached_chapters WHERE book_id = ?;") else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: bookID)
        sqlite3_step(stmt)
    }

    public func clearAllCachedChapters() {
        sqlite3_exec(db, "DELETE FROM cached_chapters;", nil, nil, nil)
    }

    // MARK: - 目录缓存 (TocCache)

    public func saveToc(tocURL: String, items: [TocItem]) {
        guard let data = try? encoder.encode(items),
              let json = String(data: data, encoding: .utf8) else { return }
        let key = NovelChapter.normalizeURLKey(tocURL) ?? tocURL
        let sql = """
        INSERT INTO toc_cache (toc_url, items_json, updated_at)
        VALUES (?, ?, ?)
        ON CONFLICT(toc_url) DO UPDATE SET items_json = excluded.items_json, updated_at = excluded.updated_at;
        """
        guard let stmt = prepare(sql) else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: key)
        bindText(stmt, index: 2, value: json)
        sqlite3_bind_double(stmt, 3, Date().timeIntervalSince1970)
        sqlite3_step(stmt)
    }

    public func loadToc(tocURL: String) -> [TocItem] {
        let key = NovelChapter.normalizeURLKey(tocURL) ?? tocURL
        guard let stmt = prepare("SELECT items_json FROM toc_cache WHERE toc_url = ? LIMIT 1;") else { return [] }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: key)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return [] }
        let json = columnText(stmt, index: 0)
        guard let data = json.data(using: .utf8),
              let items = try? decoder.decode([TocItem].self, from: data) else { return [] }
        return items
    }

    // MARK: - 书签 (Bookmarks)

    public func upsertBookmark(title: String, url: String, isQuickLink: Bool = true) {
        let sql = """
        INSERT INTO bookmarks (id, title, url, is_quick_link, created_at)
        VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(url) DO UPDATE SET title = excluded.title, is_quick_link = excluded.is_quick_link;
        """
        guard let stmt = prepare(sql) else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: UUID().uuidString)
        bindText(stmt, index: 2, value: title.isEmpty ? url : title)
        bindText(stmt, index: 3, value: url)
        sqlite3_bind_int(stmt, 4, isQuickLink ? 1 : 0)
        sqlite3_bind_double(stmt, 5, Date().timeIntervalSince1970)
        sqlite3_step(stmt)
    }

    public func fetchBookmarks() -> [BookmarkItem] {
        let sql = "SELECT id, title, url, is_quick_link, created_at FROM bookmarks ORDER BY is_quick_link DESC, created_at DESC;"
        guard let stmt = prepare(sql) else { return [] }
        defer { sqlite3_finalize(stmt) }
        var items: [BookmarkItem] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            items.append(BookmarkItem(
                id: columnText(stmt, index: 0),
                title: columnText(stmt, index: 1),
                url: columnText(stmt, index: 2),
                isQuickLink: sqlite3_column_int(stmt, 3) != 0,
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4))
            ))
        }
        return items
    }

    public func isBookmarked(url: String) -> Bool {
        guard let stmt = prepare("SELECT 1 FROM bookmarks WHERE url = ? LIMIT 1;") else { return false }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: url)
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    public func removeBookmark(url: String) {
        guard let stmt = prepare("DELETE FROM bookmarks WHERE url = ?;") else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: url)
        sqlite3_step(stmt)
    }

    // MARK: - 浏览历史 (History)

    public func recordHistory(url: String, title: String) {
        guard url.hasPrefix("http://") || url.hasPrefix("https://") else { return }
        let sql = """
        INSERT INTO browsing_history (url, title, visited_at)
        VALUES (?, ?, ?)
        ON CONFLICT(url) DO UPDATE SET title = excluded.title, visited_at = excluded.visited_at;
        """
        if let stmt = prepare(sql) {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: url)
            bindText(stmt, index: 2, value: title.isEmpty ? url : title)
            sqlite3_bind_double(stmt, 3, Date().timeIntervalSince1970)
            sqlite3_step(stmt)
        }
        // 仅保留最近 300 条记录
        let trimSQL = """
        DELETE FROM browsing_history WHERE url NOT IN (
            SELECT url FROM browsing_history ORDER BY visited_at DESC LIMIT 300
        );
        """
        sqlite3_exec(db, trimSQL, nil, nil, nil)
    }

    public func fetchHistory(limit: Int = 100) -> [HistoryItem] {
        let sql = "SELECT url, title, visited_at FROM browsing_history ORDER BY visited_at DESC LIMIT ?;"
        guard let stmt = prepare(sql) else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(limit))
        var items: [HistoryItem] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            items.append(HistoryItem(
                url: columnText(stmt, index: 0),
                title: columnText(stmt, index: 1),
                visitedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2))
            ))
        }
        return items
    }

    public func removeHistory(url: String) {
        guard let stmt = prepare("DELETE FROM browsing_history WHERE url = ?;") else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: url)
        sqlite3_step(stmt)
    }

    public func clearHistory() {
        sqlite3_exec(db, "DELETE FROM browsing_history;", nil, nil, nil)
    }

    // MARK: - 记住本站自动进入小说模式

    public func isAutoEnterEnabled(host: String) -> Bool {
        let normalized = host.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return false }
        guard let stmt = prepare("SELECT enabled FROM auto_enter_hosts WHERE host = ? LIMIT 1;") else { return false }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: normalized)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return false }
        return sqlite3_column_int(stmt, 0) != 0
    }

    public func setAutoEnter(host: String, enabled: Bool) {
        let normalized = host.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return }
        if enabled {
            let sql = "INSERT INTO auto_enter_hosts (host, enabled) VALUES (?, 1) ON CONFLICT(host) DO UPDATE SET enabled = 1;"
            guard let stmt = prepare(sql) else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: normalized)
            sqlite3_step(stmt)
        } else {
            guard let stmt = prepare("DELETE FROM auto_enter_hosts WHERE host = ?;") else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: normalized)
            sqlite3_step(stmt)
        }
    }

    public func fetchAutoEnterHosts() -> [String] {
        guard let stmt = prepare("SELECT host FROM auto_enter_hosts WHERE enabled = 1 ORDER BY host ASC;") else { return [] }
        defer { sqlite3_finalize(stmt) }
        var hosts: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            hosts.append(columnText(stmt, index: 0))
        }
        return hosts
    }
}
