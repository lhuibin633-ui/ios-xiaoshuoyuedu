import CoreGraphics
import XCTest
@testable import QingYue

final class ChapterPaginatorTests: XCTestCase {
    func testPaginateSplitsChapterAndIncreasesCountWithLargerFont() {
        let paragraphs = (1...24).map { idx in
            ContentBlock.text("第\(idx)段：風吹過竹林沙沙作響，他打開筆電檢視雲端硬碟裡的資訊檔案，準備整理今日的筆記與修行心得。")
        }
        let chapter = NovelChapter(
            url: "https://ex.com/book/1.html",
            title: "第一章 竹林夜雨",
            bookTitle: "清閱測試",
            blocks: paragraphs
        )

        var normalSettings = ReaderSettings()
        normalSettings.fontSize = 18
        var largeSettings = ReaderSettings()
        largeSettings.fontSize = 26

        let viewport = CGSize(width: 350, height: 620)
        let normalResult = ChapterPaginator.paginate(
            chapter: chapter,
            pageSize: viewport,
            settings: normalSettings,
            theme: .parchment
        )
        let largeResult = ChapterPaginator.paginate(
            chapter: chapter,
            pageSize: viewport,
            settings: largeSettings,
            theme: .parchment
        )

        XCTAssertGreaterThan(normalResult.pageCount, 1)
        XCTAssertGreaterThan(largeResult.pageCount, normalResult.pageCount)

        // 确认每个段落都能映射到有效页码，且文本已转为大陆习惯用语
        XCTAssertNotNil(normalResult.pageIndex(containingBlock: 0))
        XCTAssertNotNil(normalResult.pageIndex(containingBlock: 23))
        if case .text(let firstPageAttr, _) = normalResult.pages[0] {
            XCTAssertTrue(firstPageAttr.string.contains("笔记本电脑"))
            XCTAssertTrue(firstPageAttr.string.contains("网盘"))
        } else {
            XCTFail("首页应为文本页")
        }
    }
}
