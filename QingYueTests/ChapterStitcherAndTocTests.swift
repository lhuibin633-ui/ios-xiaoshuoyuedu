import XCTest
@testable import QingYue

final class ChapterStitcherAndTocTests: XCTestCase {
    func testIsContinuationPageURLPatterns() {
        XCTAssertTrue(ChapterStitcher.isContinuationPageURL(
            currentURL: "https://ex.com/book/123.html",
            candidateURL: "https://ex.com/book/123_2.html",
            linkText: "下一页"
        ))
        XCTAssertTrue(ChapterStitcher.isContinuationPageURL(
            currentURL: "https://ex.com/book/123_2.html",
            candidateURL: "https://ex.com/book/123_3.html",
            linkText: "下一章"
        ))
        XCTAssertTrue(ChapterStitcher.isContinuationPageURL(
            currentURL: "https://ex.com/book/123.html",
            candidateURL: "https://ex.com/book/123-2.html",
            linkText: "下一页"
        ))
        XCTAssertTrue(ChapterStitcher.isContinuationPageURL(
            currentURL: "https://ex.com/book/read?id=10&page=1",
            candidateURL: "https://ex.com/book/read?id=10&page=2",
            linkText: "下一页"
        ))
        // 不同章节编号不应误判为同章分页
        XCTAssertFalse(ChapterStitcher.isContinuationPageURL(
            currentURL: "https://ex.com/book/123.html",
            candidateURL: "https://ex.com/book/124.html",
            linkText: "下一页"
        ))
        // 跨域链接拒绝拼接
        XCTAssertFalse(ChapterStitcher.isContinuationPageURL(
            currentURL: "https://ex.com/book/123.html",
            candidateURL: "https://other.com/book/123_2.html",
            linkText: "下一页"
        ))
    }

    func testStitchSubpagesMergesAndDeduplicatesBoundaryParagraph() async {
        let initial = NovelChapter(
            url: "https://ex.com/book/10.html",
            title: "第十章 破局",
            bookTitle: "長夜行",
            blocks: [
                .text("第一頁第一段正文內容。"),
                .text("邊界重複段落，確認拼接時只保留一次。"),
            ],
            prevURL: "https://ex.com/book/9.html",
            nextURL: "",
            nextPageURL: "https://ex.com/book/10_2.html",
            tocURL: "https://ex.com/book/"
        )

        let filler = String(repeating: "第二頁接續描寫密室之中的機關運轉，齒輪咬合發出低沉轟鳴。", count: 4)
        let page2HTML = """
        <html><body>
          <h1>第十章 破局 (2/2)</h1>
          <div id="content">
            <p>邊界重複段落，確認拼接時只保留一次。</p>
            <p>\(filler)</p>
          </div>
          <a href="/book/11.html">下一章</a>
        </body></html>
        """

        let stitched = await ChapterStitcher.stitchSubpages(initialChapter: initial) { url in
            XCTAssertEqual(url, "https://ex.com/book/10_2.html")
            return (html: page2HTML, finalURL: url, charset: "utf-8")
        }

        XCTAssertEqual(stitched.stitchedPages, 2)
        XCTAssertEqual(stitched.nextPageURL, "")
        XCTAssertEqual(stitched.nextURL, "https://ex.com/book/11.html")
        XCTAssertEqual(stitched.blocks.compactMap(\.textValue), [
            "第一頁第一段正文內容。",
            "邊界重複段落，確認拼接時只保留一次。",
            filler,
        ])
    }

    func testStitchSubpagesFallsBackToNextURLOnFailure() async {
        let initial = NovelChapter(
            url: "https://ex.com/book/10.html",
            title: "第十章",
            bookTitle: "測試",
            blocks: [.text("第一頁正文。")],
            nextPageURL: "https://ex.com/book/10_2.html"
        )

        let stitched = await ChapterStitcher.stitchSubpages(initialChapter: initial) { _ in
            throw WebFetchError.timeout
        }

        XCTAssertEqual(stitched.stitchedPages, 1)
        XCTAssertEqual(stitched.nextURL, "https://ex.com/book/10_2.html")
    }

    func testTocExtractorKeepsLastOccurrenceSkippingLatestPreview() {
        let html = """
        <html><body>
          <div id="list">
            <dl>
              <dt>最新章節</dt>
              <dd><a href="/book/1/6.html">第6章 結局</a></dd>
              <dd><a href="/book/1/5.html">第5章 高潮</a></dd>
              <dt>正文目錄</dt>
              <dd><a href="/book/1/1.html">第1章 開端</a></dd>
              <dd><a href="/book/1/2.html">第2章 相遇</a></dd>
              <dd><a href="/book/1/3.html">第3章 歷練</a></dd>
              <dd><a href="/book/1/4.html">第4章 危機</a></dd>
              <dd><a href="/book/1/5.html">第5章 高潮</a></dd>
              <dd><a href="/book/1/6.html">第6章 結局</a></dd>
            </dl>
          </div>
        </body></html>
        """
        let items = TocExtractor.extractToc(fromHTML: html, baseURL: "https://ex.com/book/1/")
        XCTAssertEqual(items.map(\.title), [
            "第1章 開端",
            "第2章 相遇",
            "第3章 歷練",
            "第4章 危機",
            "第5章 高潮",
            "第6章 結局",
        ])
    }
}
