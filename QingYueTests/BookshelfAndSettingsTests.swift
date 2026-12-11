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
        XCTAssertEqual(decoded.pageTurnStyle, .slide)
        XCTAssertEqual(decoded.tapZoneLayout, .standard)
        XCTAssertTrue(decoded.hapticFeedback)
        XCTAssertFalse(decoded.fontBold)
        XCTAssertEqual(decoded.letterSpacing, 0.4, accuracy: 0.001)
        XCTAssertEqual(decoded.aiProvider, .gemini)
        XCTAssertFalse(decoded.aiAutoFixOnDetect)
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

    func testVerificationGateDetectionAndFalsePositiveGuard() {
        let cfHTML = """
        <!DOCTYPE html><html><head><title>Just a moment...</title></head>
        <body><div class="cf-turnstile"></div><p>Enable JavaScript and cookies to continue</p></body></html>
        """
        XCTAssertTrue(WebPageFetcher.isVerificationGate(html: cfHTML, statusCode: 403, finalURL: "https://novel.example.com/1.html"))

        let cnCaptchaHTML = """
        <!DOCTYPE html><html><head><title>安全验证</title></head>
        <body><div>访问过于频繁，请完成人机验证后继续阅读</div></body></html>
        """
        XCTAssertTrue(WebPageFetcher.isVerificationGate(html: cnCaptchaHTML, statusCode: 200, finalURL: "https://novel.example.com/2.html"))

        // 正常小说正文即便在剧情对话中提到“人机验证”，也不应误判为验证拦截页
        let paragraphs = (1...8).map { idx in
            "<p>第\(idx)段：夜风拂过长街，林渊一边翻看古籍，一边笑着对同伴说刚才那个机关简直像现代网站的人机验证一样麻烦，但只要按部就班解开符阵便能顺利通过。</p>"
        }.joined(separator: "\n")
        let normalNovelHTML = """
        <!DOCTYPE html><html><head><title>第十章 机关古阵 - 测试小说</title></head>
        <body><h1>第十章 机关古阵</h1><div id="content">\(paragraphs)</div></body></html>
        """
        XCTAssertFalse(WebPageFetcher.isVerificationGate(html: normalNovelHTML, statusCode: 200, finalURL: "https://novel.example.com/10.html"))
    }

    func testWebViewPreferredHostMemory() throws {
        let fetcher = WebPageFetcher()
        let url = try XCTUnwrap(URL(string: "https://guarded.example.com/book/1/2.html"))
        XCTAssertFalse(fetcher.shouldPreferWebView(for: url))
        fetcher.markHostPrefersWebView("GUARDED.EXAMPLE.COM")
        XCTAssertTrue(fetcher.shouldPreferWebView(for: url))
    }

    func testGarbledTextDetectorClassifiesCleanLocalEncodingAndFontEncryption() {
        let cleanChapter = NovelChapter(
            url: "https://ex.com/1.html",
            title: "第一章",
            bookTitle: "测试",
            blocks: [
                .text("夜风拂过竹林，少年收起长剑，缓缓吐出一口浊气。"),
                .text("远处灯火微明，青石板路泛着淡淡的雨后水光。"),
            ]
        )
        XCTAssertEqual(GarbledTextDetector.analyze(chapter: cleanChapter).kind, .clean)

        let localCorrupt = NovelChapter(
            url: "https://ex.com/2.html",
            title: "第二章",
            bookTitle: "测试",
            blocks: [
                .text("第一段完全正常，没有任何异常符号。"),
                .text("他一剑刺入xiong口，冷声道：这厮竟敢*死我！"),
                .text("话音未落，3w.badsite.com 剑气已破空而至。"),
            ]
        )
        let localReport = GarbledTextDetector.analyze(chapter: localCorrupt)
        XCTAssertEqual(localReport.kind, .localNoiseOrCorruption)
        XCTAssertEqual(localReport.anomalousParagraphs.map(\.blockIndex), [1, 2])

        let encodingBroken = NovelChapter(
            url: "https://ex.com/3.html",
            title: "第三章",
            bookTitle: "测试",
            blocks: [
                .text("锟斤拷锟斤拷锟斤拷Ã¥Â¤Â§Ã¤Â¸Â­Ã¦Â–Â‡乱码测试"),
            ]
        )
        XCTAssertEqual(GarbledTextDetector.analyze(chapter: encodingBroken).kind, .possibleEncodingError)

        let puaEncrypted = NovelChapter(
            url: "https://ex.com/4.html",
            title: "第四章",
            bookTitle: "测试",
            blocks: [
                .text(String(repeating: "\u{E001}\u{E002}\u{E003}", count: 8) + "正常文字"),
            ]
        )
        XCTAssertEqual(GarbledTextDetector.analyze(chapter: puaEncrypted).kind, .possibleFontEncryption)
    }

    func testAIProofreadFixesJSONParser() {
        let fenced = """
        ```json
        {"fixes":[{"id": 1, "text": "他一剑刺入胸口，冷声道！"}, {"id": "3", "text": "剑气破空而至。"}]}
        ```
        """
        let parsed = AIProofreadService.parseFixesJSON(fenced)
        XCTAssertEqual(parsed.count, 2)
        XCTAssertEqual(parsed[0].id, 1)
        XCTAssertEqual(parsed[0].text, "他一剑刺入胸口，冷声道！")
        XCTAssertEqual(parsed[1].id, 3)
        XCTAssertEqual(parsed[1].text, "剑气破空而至。")
    }

    func testCharsetDecoderRespectsForcedCharset() throws {
        let html = "<html><head><meta charset=\"utf-8\"></head><body>凡人修仙传正文内容</body></html>"
        let gbkData = try XCTUnwrap(html.data(using: CharsetDecoder.gb18030Encoding))
        let decoded = CharsetDecoder.decode(data: gbkData, contentType: "text/html; charset=utf-8", forcedCharset: "gb18030")
        XCTAssertEqual(decoded.charset, "gb18030")
        XCTAssertTrue(decoded.html.contains("凡人修仙传正文内容"))
    }
}
