import CoreGraphics
import ImageIO
import XCTest
@testable import KKCore

final class GIFStreamWriterTests: XCTestCase {
    private func solid(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, w: Int = 40, h: Int = 30) -> CGImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        // 加一个不同颜色的小方块，保证调色板里不止一种颜色
        ctx.setFillColor(CGColor(srgbRed: 1 - r, green: 1 - g, blue: 1 - b, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 5, height: 5))
        return ctx.makeImage()!
    }

    private func gifData(_ image: CGImage) -> Data {
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, "com.compuserve.gif" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return data as Data
    }

    /// 解码后取 (x, y) 处的 RGB（y 自上而下）。
    private func pixel(_ image: CGImage, x: Int, y: Int) -> (Int, Int, Int) {
        let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
        let o = (y * image.width + x) * 4
        return (Int(p[o]), Int(p[o + 1]), Int(p[o + 2]))
    }

    func testAssembledGIFDecodes() throws {
        var out = Data()
        let w = GIFStreamWriter(loopCount: 0, sink: { out.append($0) })
        let colors: [(CGFloat, CGFloat, CGFloat)] = [(1, 0, 0), (0, 1, 0), (0, 0, 1)]
        for (i, c) in colors.enumerated() {
            try w.append(singleFrameGIF: gifData(solid(c.0, c.1, c.2)), delayCentiseconds: 7 + i)
        }
        try w.finish()

        let src = try XCTUnwrap(CGImageSourceCreateWithData(out as CFData, nil))
        XCTAssertEqual(CGImageSourceGetCount(src), 3)
        for (i, c) in colors.enumerated() {
            let img = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, i, nil))
            XCTAssertEqual(img.width, 40)
            XCTAssertEqual(img.height, 30)
            let (r, g, b) = pixel(img, x: 30, y: 20)
            XCTAssertEqual(r, Int(c.0 * 255), accuracy: 8, "第 \(i) 帧颜色")
            XCTAssertEqual(g, Int(c.1 * 255), accuracy: 8)
            XCTAssertEqual(b, Int(c.2 * 255), accuracy: 8)
            let props = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any]
            let gif = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double)
            XCTAssertEqual(try XCTUnwrap(delay), Double(7 + i) / 100, accuracy: 0.001)
        }
        let fileProps = CGImageSourceCopyProperties(src, nil) as? [CFString: Any]
        let loop = (fileProps?[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFLoopCount] as? Int
        XCTAssertEqual(loop, 0)
    }

    func testRejectsSizeMismatchAndGarbage() throws {
        let w = GIFStreamWriter(sink: { _ in })
        try w.append(singleFrameGIF: gifData(solid(1, 0, 0)), delayCentiseconds: 10)
        XCTAssertThrowsError(try w.append(singleFrameGIF: gifData(solid(1, 0, 0, w: 20, h: 20)), delayCentiseconds: 10)) {
            XCTAssertEqual($0 as? GIFStreamWriter.WriterError, .sizeMismatch)
        }
        XCTAssertThrowsError(try w.append(singleFrameGIF: Data("hello".utf8), delayCentiseconds: 10))
        XCTAssertThrowsError(try w.append(singleFrameGIF: Data(gifData(solid(1, 0, 0)).prefix(40)), delayCentiseconds: 10))
    }

    func testFinishWithoutFramesThrows() {
        XCTAssertThrowsError(try GIFStreamWriter(sink: { _ in }).finish())
    }
}
