import XCTest
@testable import QingYue

final class NovelExtractorTests: XCTestCase {
    private let sampleURL = "https://novel.example.com/book/42/1001.html"

    func testExtractKnownSelectorCleansAdsHiddenNodesAndDuplicates() throws {
        let longDialogue = "「" + String(repeating: "我們在筆趣閣的舊書攤旁聊了許久，討論著劍法與心法的精微變化，絲毫不覺天色已晚。", count: 4) + "」"
        let html = """
        <html>
        <head>
          <title>第一章 初入江湖 - 劍道長歌 - 某小說網</title>
          <meta property="og:novel:book_name" content="劍道長歌">
        </head>
        <body>
          <div class="bookname"><h1>第一章 初入江湖 (1/2)</h1></div>
          <div id="chaptercontent">
            <p>第一章 初入江湖</p>
            <p>天才一秒記住本站地址：https://spam.example.com</p>
            <p>清晨的薄霧籠罩著青石板路，少年背負木劍踏出山門。<span style="display:none">隱藏反爬亂碼</span></p>
            <p style="font-size:0px">零字號混淆句子</p>
            <p data-qy-hidden="1">計算樣式隱藏文本</p>
            <p aria-hidden="true">輔助隱藏文本</p>
            <p>清晨的薄霧籠罩著青石板路，少年背負木劍踏出山門。</p>
            <p>山風拂過樹梢，遠處傳來悠揚的鐘聲，他深吸一口氣，邁步向山下的小鎮走去，心中想著師父臨別時的叮囑。</p>
            <p>\(longDialogue)</p>
            <p>（求推薦票、求月票！）</p>
            <p>自定義推廣水印句子</p>
            <p>PS：作者明天加更三章哦</p>
            <img data-original="/images/scene1.jpg" alt="山門插圖" src="data:image/gif;base64,R0lGODlhAQABAAAAACw=" />
            <div class="ads">廣告條幅內容</div>
          </div>
          <div class="bottem">
            <a href="/book/42/1000.html">上一章</a>
            <a href="/book/42/">返回目錄</a>
            <a href="/book/42/1001_2.html">下一頁</a>
          </div>
        </body>
        </html>
        """

        let chapter = try XCTUnwrap(NovelExtractor.extractChapter(
            fromHTML: html,
            url: sampleURL,
            customFilters: ["自定義推廣水印", "/^PS：作者明天/"]
        ))

        XCTAssertEqual(chapter.title, "第一章 初入江湖")
        XCTAssertEqual(chapter.bookTitle, "劍道長歌")
        XCTAssertEqual(chapter.prevURL, "https://novel.example.com/book/42/1000.html")
        XCTAssertEqual(chapter.tocURL, "https://novel.example.com/book/42/")
        XCTAssertEqual(chapter.nextPageURL, "https://novel.example.com/book/42/1001_2.html")

        let texts = chapter.blocks.compactMap(\.textValue)
        // 重复标题、硬广告、短推广、相邻重复段、隐藏反爬、自定义词与正则均已过滤
        XCTAssertEqual(texts.count, 3)
        XCTAssertEqual(texts[0], "清晨的薄霧籠罩著青石板路，少年背負木劍踏出山門。")
        XCTAssertFalse(texts.joined().contains("隱藏反爬亂碼"))
        XCTAssertFalse(texts.joined().contains("零字號混淆句子"))
        XCTAssertFalse(texts.joined().contains("計算樣式隱藏文本"))
        XCTAssertFalse(texts.joined().contains("自定義推廣水印"))
        XCTAssertFalse(texts.joined().contains("作者明天加更"))
        // 超过 130 字的剧情长对话即使出现“筆趣閣”也不得误杀
        XCTAssertEqual(texts[2], longDialogue)

        // 插图优先提取 data-original 并解析绝对 URL
        XCTAssertTrue(chapter.blocks.contains(.image(src: "https://novel.example.com/images/scene1.jpg", alt: "山門插圖")))
    }

    func testExtractNavLinksFromScriptVariablesAndAvoidsTocCollision() throws {
        let prose = String(repeating: "夜色如墨，長街寂靜無聲，只有簷角懸掛的銅鈴隨風輕輕晃動，發出清脆的聲響。", count: 5)
        let html = """
        <html>
        <head><title>第十章 暗流</title></head>
        <body>
          <div class="read-content"><p>\(prose)</p></div>
          <a href="/book/9/">章节目录</a>
          <script>
            var preview_page = "/book/9/";
            var next_page = "/book/9/11.html";
            var index_page = "/book/9/";
          </script>
        </body>
        </html>
        """
        let chapter = try XCTUnwrap(NovelExtractor.extractChapter(fromHTML: html, url: "https://novel.example.com/book/9/10.html"))
        XCTAssertEqual(chapter.tocURL, "https://novel.example.com/book/9/")
        XCTAssertEqual(chapter.prevURL, "", "上一章链接与目录相同时应置空")
        XCTAssertEqual(chapter.nextURL, "https://novel.example.com/book/9/11.html")
    }

    func testDetectPageKindChapterVsToc() {
        let prose = String(repeating: "秋風瑟瑟，落葉紛飛，少年獨自立於斷崖之上俯瞰蒼茫雲海，衣袂獵獵作響，心境愈發澄明。", count: 8)
        let chapterHTML = """
        <html><body>
          <h1>第三章 雲海問道</h1>
          <div id="content"><p>\(prose)</p></div>
          <a href="/book/1/4.html">下一章</a>
        </body></html>
        """
        let chapterResult = NovelExtractor.detectPageKind(html: chapterHTML, url: "https://novel.example.com/book/1/3.html")
        XCTAssertEqual(chapterResult.kind, .chapter)
        XCTAssertGreaterThanOrEqual(chapterResult.confidence, 0.9)

        let links = (1...15).map { "<dd><a href=\"/book/1/\($0).html\">第\($0)章 測試標題</a></dd>" }.joined()
        let tocHTML = "<html><body><div id=\"list\"><dl>\(links)</dl></div></body></html>"
        let tocResult = NovelExtractor.detectPageKind(html: tocHTML, url: "https://novel.example.com/book/1/")
        XCTAssertEqual(tocResult.kind, .toc)
        XCTAssertEqual(tocResult.tocLinksCount, 15)
    }
}
