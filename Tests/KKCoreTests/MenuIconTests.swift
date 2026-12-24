import AppKit
import XCTest
@testable import KKCore

final class MenuIconTests: XCTestCase {
    /// 每个菜单图标都必须是系统里存在的 SF Symbol。
    func testAllSymbolsExist() {
        for icon in MenuIcon.allCases {
            XCTAssertNotNil(NSImage(systemSymbolName: icon.rawValue, accessibilityDescription: nil),
                            "SF Symbol 不存在：\(icon.rawValue)（\(icon)）")
        }
    }

    func testFittingKeepsAspectAndCenters() {
        let box = CGSize(width: 16, height: 16)
        let wide = IconFitting.fit(CGSize(width: 40, height: 20), in: box)
        XCTAssertEqual(wide.width, 16, accuracy: 0.001)
        XCTAssertEqual(wide.height, 8, accuracy: 0.001)
        XCTAssertEqual(wide.midY, 8, accuracy: 0.001)
        let tall = IconFitting.fit(CGSize(width: 10, height: 30), in: box)
        XCTAssertEqual(tall.height, 16, accuracy: 0.001)
        XCTAssertEqual(tall.midX, 8, accuracy: 0.001)
        XCTAssertEqual(IconFitting.fit(.zero, in: box), CGRect(origin: .zero, size: box))
    }

    func testEveryIconHasATint() {
        // 每个分区至少有一个图标（防止新增图标忘了归类时编译仍通过但颜色乱）
        let tints = Set(MenuIcon.allCases.map(\.tint))
        XCTAssertEqual(tints, Set(MenuIconTint.allCases))
    }
}
