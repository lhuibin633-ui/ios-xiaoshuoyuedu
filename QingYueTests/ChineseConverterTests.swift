import XCTest
@testable import QingYue

final class ChineseConverterTests: XCTestCase {
    private var converter: ChineseConverter!

    override func setUp() {
        super.setUp()
        converter = ChineseConverter.shared
        XCTAssertTrue(converter.isDictionaryLoaded, "App Bundle 内的 opencc_dicts.json 必须成功加载")
    }

    func testMainlandRegionalIdiomsTW2SP() {
        let cases: [(String, String)] = [
            ("軟體", "软件"),
            ("資訊", "信息"),
            ("螢幕", "屏幕"),
            ("滑鼠", "鼠标"),
            ("行動電源", "充电宝"),
            ("筆電", "笔记本电脑"),
            ("計程車", "出租车"),
            ("雲端硬碟", "网盘"),
            ("螢幕截圖", "截屏"),
            ("高畫質影片", "高清视频"),
            ("他拿著行動電源和筆電搭計程車回家。", "他拿着充电宝和笔记本电脑搭出租车回家。"),
        ]
        for (input, expected) in cases {
            XCTAssertEqual(converter.convert(input, mode: .tw2sp), expected, "转换失败: \(input)")
        }
    }

    func testHongKongRegionalIdioms() {
        XCTAssertEqual(converter.convert("私隱權", mode: .tw2sp), "隐私权")
        XCTAssertEqual(converter.convert("機會率", mode: .tw2sp), "概率")
        XCTAssertEqual(converter.convert("資料庫與資料夾", mode: .tw2sp), "数据库与文件夹")
    }

    func testOneSimplifiedToManyTraditionalDisambiguation() {
        XCTAssertEqual(converter.convert("頭髮與發現", mode: .tw2sp), "头发与发现")
        XCTAssertEqual(converter.convert("皇后與以後", mode: .tw2sp), "皇后与以后")
        XCTAssertEqual(converter.convert("扭轉乾坤，打掃得乾乾淨淨", mode: .tw2sp), "扭转乾坤，打扫得干干净净")
        XCTAssertEqual(converter.convert("乾隆皇帝住在乾清宮", mode: .tw2sp), "乾隆皇帝住在乾清宫")
        XCTAssertEqual(converter.convert("鍾愛與時鐘", mode: .tw2sp), "钟爱与时钟")
        XCTAssertEqual(converter.convert("錢鍾書與鍾馗", mode: .tw2sp), "钱锺书与锺馗")
        XCTAssertEqual(converter.convert("情有獨鍾", mode: .tw2sp), "情有独钟")
        XCTAssertEqual(converter.convert("餘額與剩餘", mode: .tw2sp), "余额与剩余")
        XCTAssertEqual(converter.convert("反覆思考並回覆信件", mode: .tw2sp), "反复思考并回复信件")
        XCTAssertEqual(converter.convert("沈默寡言", mode: .tw2sp), "沉默寡言")
    }

    func testPureT2SPreservesRegionalWords() {
        let sample = "這套軟體能檢視雲端硬碟的資訊。"
        let pure = converter.convert(sample, mode: .t2s)
        XCTAssertTrue(pure.contains("软体"))
        XCTAssertTrue(pure.contains("资讯"))
        XCTAssertTrue(pure.contains("云端硬碟"))
    }

    func testOffModePreservesOriginalTextAndQuotes() {
        let sample = "「軟體資訊」『測試』"
        XCTAssertEqual(converter.convert(sample, mode: .off, convertQuotes: true), sample)
    }

    func testQuoteConversionToggle() {
        let sample = "他說：「這就是『螢幕』嗎？」"
        XCTAssertEqual(
            converter.convert(sample, mode: .tw2sp, convertQuotes: true),
            "他说：“这就是‘屏幕’吗？”"
        )
        XCTAssertEqual(
            converter.convert(sample, mode: .tw2sp, convertQuotes: false),
            "他说：「这就是『屏幕』吗？」"
        )
    }

    func testVerticalQuotesAndSupplementaryCJK() {
        XCTAssertEqual(ChineseConverter.convertQuotesToMainland("﹁引文﹃嵌套﹄﹂"), "“引文‘嵌套’”")
        // 非 BMP 兼容表意文字与扩展字不应引发索引越界
        let result = converter.convert("你的𰻞麵", mode: .tw2sp)
        XCTAssertEqual(result, "你的𰻝面")
    }

    func testDetectTraditionalStats() {
        let tradText = "風起雲湧之際，少年手持長劍望著遠方的城樓，心中思緒萬千，決定啟程前往傳說中的秘境尋找師父留下的書籍與資訊。"
        let simpText = "风起云涌之际，少年手持长剑望着远方的城楼，心中思绪万千，决定启程前往传说中的秘境寻找师父留下的书籍与信息。"
        let tradStats = converter.detectTraditionalStats(tradText)
        let simpStats = converter.detectTraditionalStats(simpText)

        XCTAssertTrue(tradStats.looksTraditional, "应识别为繁体文本: \(tradStats)")
        XCTAssertFalse(simpStats.looksTraditional, "简体文本不应误判为繁体: \(simpStats)")
    }
}
