import XCTest
@testable import QingYue

final class CharsetDecoderTests: XCTestCase {
    func testNormalizeCharsetAliases() {
        XCTAssertEqual(CharsetDecoder.normalizeCharset("GBK"), "gb18030")
        XCTAssertEqual(CharsetDecoder.normalizeCharset("gb2312"), "gb18030")
        XCTAssertEqual(CharsetDecoder.normalizeCharset("GB_2312-80"), "gb18030")
        XCTAssertEqual(CharsetDecoder.normalizeCharset("Big5-HKSCS"), "big5")
        XCTAssertEqual(CharsetDecoder.normalizeCharset("utf8"), "utf-8")
        XCTAssertEqual(CharsetDecoder.normalizeCharset("\"UTF-8\""), "utf-8")
    }

    func testDecodeUTF8WithBOM() {
        let body = "<html><body>第一章 启程</body></html>"
        var data = Data([0xEF, 0xBB, 0xBF])
        data.append(contentsOf: body.utf8)
        let decoded = CharsetDecoder.decode(data: data)
        XCTAssertEqual(decoded.charset, "utf-8")
        XCTAssertTrue(decoded.html.contains("第一章 启程"))
    }

    func testDecodeGBKFromMetaTag() throws {
        let html = "<html><head><meta charset=\"gbk\"></head><body><h1>第一章 风起云涌</h1><p>这是一段中文测试内容。</p></body></html>"
        let data = try XCTUnwrap(html.data(using: CharsetDecoder.gb18030Encoding))
        let decoded = CharsetDecoder.decode(data: data)
        XCTAssertEqual(decoded.charset, "gb18030")
        XCTAssertTrue(decoded.html.contains("第一章 风起云涌"))
        XCTAssertTrue(decoded.html.contains("这是一段中文测试内容。"))
    }

    func testDecodeGBKFallbackWithoutDeclaration() throws {
        let html = "<html><body><p>没有声明编码的笔趣阁正文，包含中文标点符号与常见汉字。</p></body></html>"
        let data = try XCTUnwrap(html.data(using: CharsetDecoder.gb18030Encoding))
        let decoded = CharsetDecoder.decode(data: data, contentType: "text/html")
        XCTAssertEqual(decoded.charset, "gb18030")
        XCTAssertTrue(decoded.html.contains("没有声明编码的笔趣阁正文"))
    }

    func testDecodeBig5FromMetaAndHeader() throws {
        let html = "<html><head><meta http-equiv=\"Content-Type\" content=\"text/html; charset=big5\"></head><body><p>繁體中文小說測試內容，包含螢幕與軟體。</p></body></html>"
        let data = try XCTUnwrap(html.data(using: CharsetDecoder.big5Encoding))

        let fromMeta = CharsetDecoder.decode(data: data)
        XCTAssertEqual(fromMeta.charset, "big5")
        XCTAssertTrue(fromMeta.html.contains("繁體中文小說測試內容"))

        let plain = "<html><body><p>透過標頭識別的大五碼章節內容。</p></body></html>"
        let plainData = try XCTUnwrap(plain.data(using: CharsetDecoder.big5Encoding))
        let fromHeader = CharsetDecoder.decode(data: plainData, contentType: "text/html; charset=Big5-HKSCS")
        XCTAssertEqual(fromHeader.charset, "big5")
        XCTAssertTrue(fromHeader.html.contains("透過標頭識別"))
    }
}
