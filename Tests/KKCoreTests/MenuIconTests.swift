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
}
