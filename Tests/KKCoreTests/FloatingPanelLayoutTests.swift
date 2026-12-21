import CoreGraphics
import XCTest
@testable import KKCore

final class FloatingPanelLayoutTests: XCTestCase {
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)
    let size = CGSize(width: 440, height: 86)

    func testDefaultsToBottomWhenRegionIsHigh() {
        let r = FloatingPanelLayout.rect(size: size, avoiding: CGRect(x: 300, y: 400, width: 600, height: 400), in: screen)
        XCTAssertEqual(r.minY, 24)
        XCTAssertEqual(r.midX, screen.midX)
    }

    func testMovesBelowOrAboveRegion() {
        // 区域贴近底部：放到区域上方
        let region = CGRect(x: 200, y: 10, width: 600, height: 500)
        let r = FloatingPanelLayout.rect(size: size, avoiding: region, in: screen)
        XCTAssertFalse(r.intersects(region))
        XCTAssertTrue(screen.contains(r))
        XCTAssertGreaterThan(r.minY, region.maxY)
    }

    func testNeverCoversRegionWhenThereIsRoom() {
        for y in stride(from: 0.0, through: 600.0, by: 50) {
            let region = CGRect(x: 100, y: y, width: 900, height: 250)
            let r = FloatingPanelLayout.rect(size: size, avoiding: region, in: screen)
            XCTAssertFalse(r.intersects(region), "y=\(y)")
            XCTAssertTrue(screen.contains(r), "y=\(y)")
        }
    }

    func testFullScreenRegionFallsBackToTop() {
        let r = FloatingPanelLayout.rect(size: size, avoiding: screen, in: screen)
        XCTAssertEqual(r.maxY, screen.maxY - 8)
    }
}
