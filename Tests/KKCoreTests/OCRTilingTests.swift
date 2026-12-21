import CoreGraphics
import XCTest
@testable import KKCore

final class OCRTilingTests: XCTestCase {
    func testShortImageIsSingleTile() {
        let t = OCRTiling.tiles(width: 1400, height: 900)
        XCTAssertEqual(t.count, 1)
        XCTAssertEqual(t[0].rect, CGRect(x: 0, y: 0, width: 1400, height: 900))
        XCTAssertTrue(t[0].owns(midY: 899))
    }

    func testLongImageTilesCoverEverythingWithOverlap() {
        let h = 20_000
        let tiles = OCRTiling.tiles(width: 1200, height: h)
        XCTAssertGreaterThan(tiles.count, 5)
        XCTAssertEqual(tiles.first?.rect.minY, 0)
        XCTAssertEqual(tiles.last?.rect.maxY, CGFloat(h))
        for (a, b) in zip(tiles, tiles.dropFirst()) {
            XCTAssertGreaterThan(a.rect.maxY - b.rect.minY, 0, "相邻块必须重叠")
        }
        for t in tiles { XCTAssertLessThanOrEqual(t.rect.height, 1800) }
    }

    /// 每个 y 恰好归属一块，且归属区间离块边缘至少有半个重叠宽度（跨边界的行能完整出现在归属块里）。
    func testEveryRowOwnedExactlyOnceAndInsideItsTile() {
        let tiles = OCRTiling.tiles(width: 1000, height: 9_000, overlap: 200)
        for y in stride(from: 0.0, to: 9_000.0, by: 7) {
            let owners = tiles.filter { $0.owns(midY: CGFloat(y)) }
            XCTAssertEqual(owners.count, 1, "y=\(y)")
            if let t = owners.first {
                XCTAssertTrue(t.rect.minY <= CGFloat(y) && CGFloat(y) < t.rect.maxY, "y=\(y)")
            }
        }
        for (i, t) in tiles.enumerated() {
            if i > 0 { XCTAssertGreaterThanOrEqual(t.ownMinY - t.rect.minY, 50) }
            if i < tiles.count - 1 { XCTAssertGreaterThanOrEqual(t.rect.maxY - t.ownMaxY, 50) }
        }
    }
}
