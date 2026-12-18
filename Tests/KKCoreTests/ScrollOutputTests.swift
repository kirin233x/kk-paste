import XCTest
import AppKit
import ImageIO
@testable import KKCore

final class ScrollOutputTests: XCTestCase {
    private func destination() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: dir) }
        return dir.appendingPathComponent("长文章 1.png")
    }

    func testPNGOverBothPreviousLimits() throws {
        let url = try destination()
        let tile = try ScrollPixels(width: 1600, height: 500,
                                    bytes: Data(repeating: 255, count: 1600 * 500 * 4), spill: true)
        try ScrollPNG.write(Array(repeating: tile, count: 80), vertical: true, to: url)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let info = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        XCTAssertEqual(info[kCGImagePropertyPixelWidth] as? Int, 1600)
        XCTAssertEqual(info[kCGImagePropertyPixelHeight] as? Int, 40000)
    }

    func testBothAxesRGBAAndDiskBacking() throws {
        let first = try ScrollPixels(width: 1, height: 2, bytes: Data([128,0,0,128, 0,255,0,255]), spill: true)
        let second = try ScrollPixels(width: 1, height: 2, bytes: Data([0,0,255,255, 255,255,0,255]), spill: false)
        for vertical in [true, false] {
            let url = try destination()
            try Data([1,2,3]).write(to: url)
            try ScrollPNG.write([first, second], vertical: vertical, to: url)
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            let ctx = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            let data = Data(bytes: try XCTUnwrap(ctx.data), count: 16)
            let expected = vertical ? first.rgba + second.rgba : Data([128,0,0,128, 0,0,255,255, 0,255,0,255, 255,255,0,255])
            XCTAssertEqual(data, expected)
        }
    }

    func testInvalidExportKeepsOriginalFile() throws {
        let url = try destination()
        let original = Data([1,2,3])
        try original.write(to: url)
        XCTAssertThrowsError(try ScrollPNG.write([], vertical: true, to: url))
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    @MainActor func testDragOffersOneReadableFileAndPNG() throws {
        let dest = try destination()
        let tile = try ScrollPixels(width: 1, height: 1, bytes: Data([0,30,50,255]), spill: false)
        try ScrollPNG.write([tile], vertical: true, to: dest)
        let bytes = try Data(contentsOf: dest)
        let url = try PNGTransfer.temporaryFile(bytes)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        for file in [url, dest] {
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }
            let item = try PNGTransfer.item(for: file)
            XCTAssertTrue(pasteboard.writeObjects([item]))
            XCTAssertEqual(pasteboard.pasteboardItems?.count, 1)
            XCTAssertEqual(pasteboard.data(forType: .png), bytes)
            let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
            let received = try XCTUnwrap(urls?.first)
            XCTAssertEqual(try Data(contentsOf: received), bytes)
            XCTAssertEqual(received.pathExtension, "png")
        }
    }
}
