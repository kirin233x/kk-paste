import XCTest
@testable import KKCore

final class ColorFormatTests: XCTestCase {
    let orange = RGBAColor(r: 255, g: 102, b: 0)

    func testFormats() {
        XCTAssertEqual(ColorFormat.hex.string(for: orange), "#FF6600")
        XCTAssertEqual(ColorFormat.rgb.string(for: orange), "rgb(255, 102, 0)")
        XCTAssertEqual(ColorFormat.hsv.string(for: orange), "hsv(24, 100%, 100%)")
        XCTAssertEqual(ColorFormat.hsl.string(for: orange), "hsl(24, 100%, 50%)")
        let translucent = RGBAColor(r: 0, g: 0, b: 255, a: 128)
        XCTAssertEqual(ColorFormat.hex.string(for: translucent), "#0000FF80")
        XCTAssertEqual(ColorFormat.rgb.string(for: translucent), "rgba(0, 0, 255, 0.5)")
    }

    func testGrayHasZeroSaturation() {
        let gray = RGBAColor(r: 128, g: 128, b: 128)
        XCTAssertEqual(gray.hsv.s, 0)
        XCTAssertEqual(gray.hsl.s, 0)
        XCTAssertEqual(ColorFormat.hsl.string(for: gray), "hsl(0, 0%, 50%)")
    }

    func testHSVHSLRoundTrip() {
        for c in [orange, RGBAColor(r: 12, g: 200, b: 99), RGBAColor(r: 250, g: 10, b: 240), RGBAColor(r: 0, g: 0, b: 0),
                  RGBAColor(r: 255, g: 255, b: 255)] {
            let v = c.hsv
            XCTAssertEqual(RGBAColor.fromHSV(h: v.h, s: v.s, v: v.v), c)
            let l = c.hsl
            XCTAssertEqual(RGBAColor.fromHSL(h: l.h, s: l.s, l: l.l), c)
        }
    }

    func testCycle() {
        XCTAssertEqual(ColorFormat.hex.next, .rgb)
        XCTAssertEqual(ColorFormat.hsl.next, .hex)
    }

    func testParse() {
        XCTAssertEqual(ColorParser.parse("#FF6600"), orange)
        XCTAssertEqual(ColorParser.parse("  #f60 "), orange)
        XCTAssertEqual(ColorParser.parse("rgb(255, 102, 0)"), orange)
        XCTAssertEqual(ColorParser.parse("rgba(255,102,0,0.5)"), RGBAColor(r: 255, g: 102, b: 0, a: 128))
        XCTAssertEqual(ColorParser.parse("hsl(24, 100%, 50%)"), orange)
        XCTAssertEqual(ColorParser.parse("hsv(24, 100%, 100%)"), orange)
        XCTAssertEqual(ColorParser.parse("#0000FF80"), RGBAColor(r: 0, g: 0, b: 255, a: 128))
        XCTAssertEqual(ColorParser.parse("0xFF6600"), orange)
        XCTAssertNil(ColorParser.parse("FF6600x"))
        XCTAssertNil(ColorParser.parse("hello world"))
        XCTAssertNil(ColorParser.parse("rgb(300, 0, 0)"))
        XCTAssertNil(ColorParser.parse("#12345"))
    }
}

final class KeymapTests: XCTestCase {
    func testOverlayDefaultsHaveNoConflicts() {
        XCTAssertTrue(ModeKeymap<OverlayCommand>.overlay().conflicts().isEmpty)
        XCTAssertTrue(ModeKeymap<PinCommand>.pin().conflicts().isEmpty)
    }

    func testLookupAndOverride() {
        var km = ModeKeymap<OverlayCommand>.overlay()
        XCTAssertEqual(km.command(for: KeyCombo(keyCode: KeyCodes.space)), .confirm)
        XCTAssertEqual(km.command(for: KeyCombo(keyCode: 123, modifiers: .shift)), .expandLeft)
        km.overrides[OverlayCommand.copyColor.rawValue] = [KeyCombo(keyCode: 9)]
        XCTAssertNil(km.command(for: KeyCombo(keyCode: 8)))
        XCTAssertEqual(km.command(for: KeyCombo(keyCode: 9)), .copyColor)
    }
}
