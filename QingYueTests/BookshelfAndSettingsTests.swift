import Foundation
import XCTest
@testable import QingYue

final class BookshelfAndSettingsTests: XCTestCase {
    func testReaderSettingsBackwardCompatibleDecoding() throws {
        // 模拟旧版本未包含 keepScreenOn 字段的持久化配置
        let legacyJSON = """
        {
            "convertMode": "tw2sp",
            "convertQuotes": true,
            "pageMode": "paged",
            "themeID": "dark",
            "followSystemDark": false,
            "brightness": 80,
            "fontFamily": "songti",
            "fontSize": 22,
            "lineHeight": 2.0,
            "paragraphSpacing": 1.0,
            "paddingX": 24,
            "textIndent": false,
            "autoPreload": true,
            "showStatusBar": true,
            "volumeKeyPaging": true,
            "autoScrollSpeed": 50,
            "ttsRate": 1.25,
            "ttsVoiceIdentifier": "",
            "adBlockEnabled": true,
            "searchEngine": "bing",
            "autoEnterGlobal": false,
            "customFilters": ["测试广告"]
        }
        """
        let data = try XCTUnwrap(legacyJSON.data(using: .utf8))
        let decoded = try JSONDecoder().decode(ReaderSettings.self, from: data)
        XCTAssertEqual(decoded.pageMode, .paged)
        XCTAssertEqual(decoded.fontSize, 22)
        XCTAssertTrue(decoded.keepScreenOn)
        XCTAssertEqual(decoded.customFilters, ["测试广告"])
    }

    func testDatabaseRenamePreservesCustomTitleAndTracksUpdates() async throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("qingyue_test_\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let db = DatabaseManager(databaseURL: tempURL)
        let bookID = "book_test_1"

        await db.upsertBook(
            id: bookID,
            title: "原始网页抓取名_最新章节",
            originalTitle: "原始网页抓取名_最新章节",
            sourceHost: "example.com",
            tocURL: "https://example.com/book/1/",
            lastChapterURL: "https://example.com/book/1/10.html",
            lastChapterTitle: "第十章"
        )

        await db.renameBook(id: bookID, newTitle: "凡人修仙传")

        // 模拟用户继续阅读下一章，upsertBook 不应覆盖手动重命名的书名
        await db.upsertBook(
            id: bookID,
            title: "原始网页抓取名_最新章节",
            originalTitle: "原始网页抓取名_最新章节",
            sourceHost: "example.com",
            tocURL: "https://example.com/book/1/",
            lastChapterURL: "https://example.com/book/1/11.html",
            lastChapterTitle: "第十一章"
        )

        await db.updateBookTracking(
            id: bookID,
            latestChapterTitle: "第十五章 大结局",
            unreadCount: 4,
            checkedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )

        let books = await db.fetchBooks()
        let book = try XCTUnwrap(books.first(where: { $0.id == bookID }))
        XCTAssertEqual(book.title, "凡人修仙传")
        XCTAssertTrue(book.isCustomTitle)
        XCTAssertEqual(book.lastChapterTitle, "第十一章")
        XCTAssertEqual(book.latestChapterTitle, "第十五章 大结局")
        XCTAssertEqual(book.unreadChapterCount, 4)
        XCTAssertNotNil(book.lastCheckedAt)
    }
}
