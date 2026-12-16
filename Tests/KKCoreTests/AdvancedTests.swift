import XCTest
@testable import KKCore

final class HotCornerTests: XCTestCase {
    let main = CGRect(x: 0, y: 0, width: 1440, height: 900)

    func testCorners() {
        XCTAssertEqual(HotCornerDetector.corner(at: CGPoint(x: 0, y: 899), screens: [main]), .topLeft)
        XCTAssertEqual(HotCornerDetector.corner(at: CGPoint(x: 1439, y: 899), screens: [main]), .topRight)
        XCTAssertEqual(HotCornerDetector.corner(at: CGPoint(x: 0, y: 0), screens: [main]), .bottomLeft)
        XCTAssertEqual(HotCornerDetector.corner(at: CGPoint(x: 1439, y: 0), screens: [main]), .bottomRight)
        XCTAssertNil(HotCornerDetector.corner(at: CGPoint(x: 700, y: 450), screens: [main]))
        XCTAssertNil(HotCornerDetector.corner(at: CGPoint(x: 0, y: 450), screens: [main]))
    }

    func testSeamBetweenScreensIgnored() {
        let right = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        XCTAssertNil(HotCornerDetector.corner(at: CGPoint(x: 1439, y: 0), screens: [main, right]))
        XCTAssertNil(HotCornerDetector.corner(at: CGPoint(x: 1440, y: 0), screens: [main, right]))
        XCTAssertEqual(HotCornerDetector.corner(at: CGPoint(x: 3359, y: 1079), screens: [main, right]), .topRight)
        XCTAssertEqual(HotCornerDetector.corner(at: CGPoint(x: 0, y: 0), screens: [main, right]), .bottomLeft)
    }

    func testAdvancedSettingsDecoding() throws {
        let json = #"{"hotCorners": {"topLeft": "captureScreen", "bogus": "x"}, "hotCornerDelay": 99}"#.data(using: .utf8)!
        let s = try JSONDecoder().decode(AdvancedSettings.self, from: json)
        XCTAssertEqual(s.action(for: .topLeft), .captureScreen)
        XCTAssertNil(s.action(for: .topRight))
        XCTAssertEqual(s.hotCornerDelay, 3)
        XCTAssertNil(s.leftClickAction)
    }
}

final class CLIParserTests: XCTestCase {
    func parse(_ s: String) throws -> CLICommand {
        try CLIParser.parse(s.split(separator: " ").map(String.init), cwd: "/Users/me/work")
    }

    func testSnipDefaultsToClipboard() throws {
        guard case .snip(let o) = try parse("snip") else { return XCTFail() }
        XCTAssertEqual(o.mode, .interactive)
        XCTAssertTrue(o.clipboard)
    }

    func testSnipRegionOutput() throws {
        guard case .snip(let o) = try parse("snip --region 10,20,300,200 --display 2 -o shots/a.png --delay 1.5") else {
            return XCTFail()
        }
        XCTAssertEqual(o.mode, .region(x: 10, y: 20, width: 300, height: 200))
        XCTAssertEqual(o.display, 2)
        XCTAssertEqual(o.output, "/Users/me/work/shots/a.png")
        XCTAssertEqual(o.delay, 1.5)
        XCTAssertFalse(o.clipboard)
    }

    func testSources() throws {
        XCTAssertEqual(try parse("pin --clipboard"), .pin(.clipboard))
        XCTAssertEqual(try parse("ocr ../x.png"), .ocr(.file("/Users/me/x.png")))
        XCTAssertEqual(try parse("barcode-decode /tmp/q.png"), .barcode(.file("/tmp/q.png")))
        XCTAssertThrowsError(try parse("ocr"))
    }

    func testRecord() throws {
        XCTAssertEqual(try parse("record start --full"), .record(.start, fullScreen: true))
        XCTAssertEqual(try parse("record stop"), .record(.stop, fullScreen: false))
        XCTAssertThrowsError(try parse("record jump"))
    }

    func testErrors() {
        XCTAssertThrowsError(try parse("snip --region 1,2,3"))
        XCTAssertThrowsError(try parse("snip --display 0"))
        XCTAssertThrowsError(try parse("snip --what"))
        XCTAssertThrowsError(try parse("frobnicate"))
        XCTAssertThrowsError(try CLIParser.parse([], cwd: "/"))
    }

    func testCodableRoundTrip() throws {
        let cmds: [CLICommand] = [.ping, .snip(SnipOptions()), .record(.toggle, fullScreen: false), .ocr(.file("/a b.png"))]
        for c in cmds {
            let data = try JSONEncoder().encode(c)
            XCTAssertEqual(try JSONDecoder().decode(CLICommand.self, from: data), c)
        }
    }
}

final class AspectRatioPresetTests: XCTestCase {
    func testParse() {
        XCTAssertEqual(AspectRatioPreset.parse("16:9")!, 16.0 / 9.0, accuracy: 1e-9)
        XCTAssertEqual(AspectRatioPreset.parse(" 4 / 3 ")!, 4.0 / 3.0, accuracy: 1e-9)
        XCTAssertEqual(AspectRatioPreset.parse("1.5"), 1.5)
        XCTAssertNil(AspectRatioPreset.parse("0:1"))
        XCTAssertNil(AspectRatioPreset.parse("abc"))
    }

    func testCycle() {
        XCTAssertEqual(AspectRatioPreset.next(after: nil, count: 2), 0)
        XCTAssertEqual(AspectRatioPreset.next(after: 0, count: 2), 1)
        XCTAssertNil(AspectRatioPreset.next(after: 1, count: 2))
        XCTAssertNil(AspectRatioPreset.next(after: nil, count: 0))
    }
}
