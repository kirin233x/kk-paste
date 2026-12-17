import XCTest
import CoreGraphics
import KKCore

final class ScrollStitcherTests: XCTestCase {
    private func pattern(horizontal: Bool, period: Int = 320) throws -> CGImage {
        let w = horizontal ? 320 : 96, h = horizontal ? 96 : 320
        let c = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for i in 0..<320 {
            let v = CGFloat(((i % period) * 73 + (i % period) * (i % period)) % 251) / 255
            c.setFillColor(CGColor(srgbRed: v, green: v, blue: v, alpha: 1))
            c.fill(horizontal ? CGRect(x: i, y: 0, width: 1, height: h) : CGRect(x: 0, y: i, width: w, height: 1))
        }
        return try XCTUnwrap(c.makeImage())
    }

    func testBothAxesAndRetryAfterDuplicate() throws {
        for horizontal in [true, false] {
            let original = try pattern(horizontal: horizontal)
            var s = ScrollStitcher(axis: horizontal ? .right : .down)
            for offset in [0, 67, 160] {
                let rect = horizontal ? CGRect(x: offset, y: 0, width: 160, height: 96)
                                      : CGRect(x: 0, y: offset, width: 96, height: 160)
                let image = try XCTUnwrap(original.cropping(to: rect))
                try s.append(image)
                XCTAssertThrowsError(try s.append(image))
                XCTAssertEqual(s.length, offset + 160)
            }
            let result = try s.render()
            XCTAssertEqual(s.count, 3)
            XCTAssertEqual(result.width, original.width)
            XCTAssertEqual(result.height, original.height)
            XCTAssertEqual(try XCTUnwrap(result.dataProvider?.data) as Data,
                           try XCTUnwrap(original.dataProvider?.data) as Data)
        }
    }

    func testRejectsAmbiguousAndUnrelatedFrames() throws {
        let source = try pattern(horizontal: false, period: 12)
        var s = ScrollStitcher(axis: .down)
        let rect = CGRect(x: 0, y: 0, width: 96, height: 160)
        try s.append(XCTUnwrap(source.cropping(to: rect)))
        XCTAssertThrowsError(try s.append(XCTUnwrap(source.cropping(to: rect.offsetBy(dx: 0, dy: 5)))))
        XCTAssertThrowsError(try s.append(XCTUnwrap(pattern(horizontal: false).cropping(to: rect))))
        XCTAssertEqual(s.count, 1)
    }
}
