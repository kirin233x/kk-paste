import XCTest
@testable import KKCore

final class TextLayoutTests: XCTestCase {
    func f(_ t: String, _ x: CGFloat, _ y: CGFloat, w: CGFloat = 50, h: CGFloat = 20) -> TextFragment {
        TextFragment(text: t, box: CGRect(x: x, y: y, width: w, height: h))
    }

    func testOrdersLinesAndWords() {
        let frags = [f("world", 60, 2), f("second", 0, 30), f("Hello", 0, 0)]
        XCTAssertEqual(TextLayout.text(frags), "Hello world\nsecond")
    }

    func testCJKNoSpace() {
        XCTAssertEqual(TextLayout.text([f("你好", 0, 0), f("世界", 60, 0)]), "你好世界")
        XCTAssertEqual(TextLayout.text([f("价格", 0, 0), f("100", 60, 0)]), "价格100")
    }

    func testParagraphGap() {
        let frags = [f("a", 0, 0), f("b", 0, 25), f("c", 0, 100)]
        XCTAssertEqual(TextLayout.text(frags), "a\nb\n\nc")
    }

    func testUnwrap() {
        XCTAssertEqual(TextLayout.unwrap("hello\nworld\n\n中文\n段落"), "hello world\n\n中文段落")
    }

    func testEmpty() {
        XCTAssertEqual(TextLayout.text([]), "")
    }

    func testBarcodeURL() {
        XCTAssertEqual(BarcodePayload.url(from: " https://example.com/a?b=1 ")?.absoluteString, "https://example.com/a?b=1")
        XCTAssertNil(BarcodePayload.url(from: "WIFI:S:x;T:WPA;P:y;;"))
        XCTAssertNil(BarcodePayload.url(from: "javascript:alert(1)"))
        XCTAssertNil(BarcodePayload.url(from: "hello"))
    }
}
