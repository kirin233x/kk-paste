import XCTest
import CoreGraphics
import ImageIO
import KKCore

final class ScrollStitcherTests: XCTestCase {
    // Core Graphics 自动分配的行尾可能有对齐填充，只比较实际 RGBA 像素。
    private func assertPixels(_ result: CGImage, equalTo expected: CGImage) throws {
        guard result.width == expected.width, result.height == expected.height,
              result.bitsPerPixel == 32, expected.bitsPerPixel == 32 else {
            return XCTFail("图像尺寸或像素格式不一致")
        }
        let actual = try XCTUnwrap(result.dataProvider?.data) as Data
        let reference = try XCTUnwrap(expected.dataProvider?.data) as Data
        let bytes = expected.width * 4
        for y in 0..<expected.height {
            let a = y * result.bytesPerRow, b = y * expected.bytesPerRow
            if actual[a..<(a + bytes)] != reference[b..<(b + bytes)] {
                return XCTFail("第 \(y) 行像素不一致")
            }
        }
    }

    private func pattern(horizontal: Bool, period: Int = 320) throws -> CGImage {
        let w = horizontal ? 320 : 96, h = horizontal ? 96 : 320
        let c = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for i in 0..<320 {
            let k = i % period
            let v = CGFloat((k * 73 + k * k) % 251) / 255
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
            try assertPixels(result, equalTo: original)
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

    // 用定宽文字行、固定工具栏和底栏模拟一整页。横向时转置所有像素。
    // 每次根据原始文档坐标绘制，预期长图独立生成，不依赖拼接结果。
    private func page(_ offset: Int, length: Int = 640, horizontal: Bool = false,
                      sidebar: Bool = false, hover: Bool = false) throws -> CGImage {
        let w = horizontal ? length : 960, h = horizontal ? 960 : length
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        func fill(_ x: Int, _ y: Int, _ width: Int, _ height: Int, _ value: CGFloat) {
            ctx.setFillColor(CGColor(srgbRed: value, green: value, blue: value, alpha: 1))
            let rect = horizontal ? CGRect(x: y, y: h - x - width, width: height, height: width)
                                  : CGRect(x: x, y: h - y - height, width: width, height: height)
            ctx.fill(rect)
        }
        fill(0, 0, 960, length, 1)
        for i in 0..<120 {
            let y = i * 27 - offset
            for word in 0..<(3 + (i * 7 % 5)) {
                let size = 24 + ((i + 5) * (word + 17) % 59)
                fill(235 + word * 93, y, size, 12, 0.14)
                fill(235 + word * 93, y + 4, size / 2, 2, 0.73)
            }
        }
        if sidebar {
            fill(0, 0, 220, length, 0.24)
            for i in 0..<24 { fill(24, i * 31, 100 + i, 12, 0.91) }
        }
        fill(0, 0, 960, 88, 0.09)
        fill(0, length - 57, 960, 57, 0.36)
        if hover { fill(351, 238, 123, 16, 0.44) }
        return try XCTUnwrap(ctx.makeImage())
    }

    func testPinnedBarsAppearOnlyOnceAndNoRowsAreLost() throws {
        for horizontal in [false, true] {
            var s = ScrollStitcher(axis: horizontal ? .right : .down)
            for offset in [0, 274, 283, 616, 797, 812] {
                try s.append(page(offset, horizontal: horizontal))
                XCTAssertEqual(s.length, 640 + offset)
            }
            let result = try s.render()
            let expected = try page(0, length: 1452, horizontal: horizontal)
            try assertPixels(result, equalTo: expected)
        }
    }

    func testStitchedFileMatchesRenderedPixelsIncludingSeams() throws {
        for horizontal in [true, false] {
            var stitcher = ScrollStitcher(axis: horizontal ? .right : .down)
            for offset in [0, 274, 283, 616] { try stitcher.append(page(offset, horizontal: horizontal)) }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
            defer { try? FileManager.default.removeItem(at: file) }
            try stitcher.exportPNG(to: file)
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil))
            let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            let reference = try page(0, length: 1256, horizontal: horizontal)
            XCTAssertEqual(decoded.width, reference.width)
            XCTAssertEqual(decoded.height, reference.height)
            let ctx = try XCTUnwrap(CGContext(data: nil, width: decoded.width, height: decoded.height,
                bitsPerComponent: 8, bytesPerRow: decoded.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(decoded, in: CGRect(x: 0, y: 0, width: decoded.width, height: decoded.height))
            try assertPixels(XCTUnwrap(ctx.makeImage()), equalTo: reference)
        }
    }

    func testSidebarHoverAndRecoveryFromOverscroll() throws {
        var s = ScrollStitcher(axis: .down)
        try s.append(page(0, sidebar: true))
        XCTAssertThrowsError(try s.append(page(800, sidebar: true)))
        XCTAssertEqual(s.count, 1)
        try s.append(page(218, sidebar: true, hover: true))
        try s.append(page(442, sidebar: true))
        XCTAssertEqual(s.count, 3)
        XCTAssertEqual(try s.render().height, 1082)
    }
}
