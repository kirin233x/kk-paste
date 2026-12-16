import XCTest
@testable import KKCore

final class GeometryTests: XCTestCase {
    // 主屏 1440×900 @2x；副屏 1920×1080 @1x 放在主屏右侧、底部对齐；第三块 1280×800 @2x 在主屏上方。
    let primary = DisplayInfo(id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 2)
    let right = DisplayInfo(id: 2, frame: CGRect(x: 1440, y: 0, width: 1920, height: 1080), scale: 1)
    let above = DisplayInfo(id: 3, frame: CGRect(x: 100, y: 900, width: 1280, height: 800), scale: 2)
    var space: CoordinateSpace { CoordinateSpace(displays: [right, primary, above]) }

    func testPrimaryHeightComesFromPrimaryDisplay() {
        XCTAssertEqual(space.primaryHeight, 900)
    }

    func testAppKitCGRoundTrip() {
        let r = CGRect(x: 1500, y: 20, width: 300, height: 200)
        let cg = space.cgRect(fromAppKit: r)
        XCTAssertEqual(cg, CGRect(x: 1500, y: 900 - 220, width: 300, height: 200))
        XCTAssertEqual(space.appKitRect(fromCG: cg), r)
        let p = CGPoint(x: 10, y: 890)
        XCTAssertEqual(space.cgPoint(fromAppKit: p), CGPoint(x: 10, y: 10))
        XCTAssertEqual(space.appKitPoint(fromCG: space.cgPoint(fromAppKit: p)), p)
    }

    func testDisplayAboveHasNegativeCGY() {
        // 主屏上方的显示器在 CG 坐标中 y 为负
        let cg = space.cgRect(fromAppKit: above.frame)
        XCTAssertEqual(cg.minY, -800)
    }

    func testLocalConversion() {
        // 副屏左上角
        let topLeft = CGPoint(x: 1440, y: 1080)
        XCTAssertEqual(space.localPoint(fromAppKit: topLeft, in: right), .zero)
        let r = CGRect(x: 1540, y: 980, width: 50, height: 50)
        let local = space.localRect(fromAppKit: r, in: right)
        XCTAssertEqual(local, CGRect(x: 100, y: 50, width: 50, height: 50))
        XCTAssertEqual(space.appKitRect(fromLocal: local, in: right), r)
        // CG ↔ 本地
        let cg = space.cgRect(fromAppKit: r)
        XCTAssertEqual(space.localRect(fromCG: cg, in: right), local)
        XCTAssertEqual(space.cgRect(fromLocal: local, in: right), cg)
    }

    func testDisplayLookupIncludesEdges() {
        XCTAssertEqual(space.display(containingAppKit: CGPoint(x: 1439.5, y: 10), in: [primary, right])?.id, 1)
        XCTAssertEqual(space.display(containingAppKit: CGPoint(x: 1440, y: 10), in: [primary, right])?.id, 2)
        XCTAssertEqual(space.display(containingAppKit: CGPoint(x: 3360, y: 1080), in: [primary, right])?.id, 2)
        XCTAssertNil(space.display(containingAppKit: CGPoint(x: -5, y: 10), in: [primary, right]))
    }

    func testPixelMathRetina() {
        XCTAssertEqual(primary.pixelSize, CGSize(width: 2880, height: 1800))
        let px = PixelMath.pixel(fromLocal: CGPoint(x: 10.3, y: 20.8), scale: 2, pixelSize: primary.pixelSize)
        XCTAssertEqual(px, CGPoint(x: 20, y: 41))
        // 越界被限制
        let clamped = PixelMath.pixel(fromLocal: CGPoint(x: 5000, y: -3), scale: 2, pixelSize: primary.pixelSize)
        XCTAssertEqual(clamped, CGPoint(x: 2879, y: 0))
        let grid = PixelMath.gridPoint(fromLocal: CGPoint(x: 1440, y: 900), scale: 2, pixelSize: primary.pixelSize)
        XCTAssertEqual(grid, CGPoint(x: 2880, y: 1800))
    }

    func testPixelRectRoundTrip() {
        let px = CGRect(x: 101, y: 33, width: 257, height: 99)
        let local = PixelMath.localRect(fromPixel: px, scale: 2)
        XCTAssertEqual(local, CGRect(x: 50.5, y: 16.5, width: 128.5, height: 49.5))
        XCTAssertEqual(PixelMath.pixelRect(fromLocal: local, scale: 2), px)
        // 非整数缩放（例如 1.5）
        let local15 = PixelMath.localRect(fromPixel: px, scale: 1.5)
        XCTAssertEqual(PixelMath.pixelRect(fromLocal: local15, scale: 1.5), px)
    }

    func testIntegralClamp() {
        let b = CGRect(x: 0, y: 0, width: 100, height: 100)
        XCTAssertEqual(PixelMath.integral(CGRect(x: -5.4, y: 10.6, width: 200, height: 20), clampedTo: b),
                       CGRect(x: 0, y: 11, width: 100, height: 20))
    }

    func testPointPixelUnits() {
        XCTAssertEqual(PixelMath.pixels(fromPoints: 100, scale: 2), 200)
        XCTAssertEqual(PixelMath.points(fromPixels: 300, scale: 2), 150)
    }
}

final class SelectionEditorTests: XCTestCase {
    let bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)

    func testCreateNormalizes() {
        var e = SelectionEditor(bounds: bounds)
        e.create(from: CGPoint(x: 300, y: 300), to: CGPoint(x: 100, y: 200))
        XCTAssertEqual(e.rect, CGRect(x: 100, y: 200, width: 200, height: 100))
    }

    func testCreateSquareAndAspect() {
        var e = SelectionEditor(bounds: bounds)
        e.create(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 300, y: 150), square: true)
        XCTAssertEqual(e.rect, CGRect(x: 100, y: 100, width: 200, height: 200))
        e.aspectRatio = 16.0 / 9.0
        e.create(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 320, y: 10))
        XCTAssertEqual(e.rect, CGRect(x: 0, y: 0, width: 320, height: 180))
    }

    func testCreateClampsToBounds() {
        var e = SelectionEditor(bounds: bounds)
        e.create(from: CGPoint(x: 900, y: 700), to: CGPoint(x: 1200, y: 900))
        XCTAssertEqual(e.rect, CGRect(x: 900, y: 700, width: 100, height: 100))
    }

    func testHitTest() {
        let r = CGRect(x: 100, y: 100, width: 200, height: 100)
        XCTAssertEqual(SelectionEditor.hitTest(rect: r, point: CGPoint(x: 101, y: 99), tolerance: 4), .topLeft)
        XCTAssertEqual(SelectionEditor.hitTest(rect: r, point: CGPoint(x: 300, y: 200), tolerance: 4), .bottomRight)
        XCTAssertEqual(SelectionEditor.hitTest(rect: r, point: CGPoint(x: 200, y: 102), tolerance: 4), .top)
        XCTAssertEqual(SelectionEditor.hitTest(rect: r, point: CGPoint(x: 298, y: 150), tolerance: 4), .right)
        XCTAssertEqual(SelectionEditor.hitTest(rect: r, point: CGPoint(x: 200, y: 150), tolerance: 4), .move)
        XCTAssertNil(SelectionEditor.hitTest(rect: r, point: CGPoint(x: 50, y: 50), tolerance: 4))
    }

    func testResizeAndFlip() {
        var e = SelectionEditor(bounds: bounds, rect: CGRect(x: 100, y: 100, width: 200, height: 100))
        let original = e.rect!
        e.resize(original: original, handle: .bottomRight, delta: CGVector(dx: 50, dy: 20))
        XCTAssertEqual(e.rect, CGRect(x: 100, y: 100, width: 250, height: 120))
        // 拖过对边时翻转
        e.resize(original: original, handle: .right, delta: CGVector(dx: -250, dy: 0))
        XCTAssertEqual(e.rect, CGRect(x: 50, y: 100, width: 50, height: 100))
    }

    func testMoveClamped() {
        var e = SelectionEditor(bounds: bounds, rect: CGRect(x: 100, y: 100, width: 200, height: 100))
        e.move(original: e.rect!, delta: CGVector(dx: 2000, dy: -500))
        XCTAssertEqual(e.rect, CGRect(x: 800, y: 0, width: 200, height: 100))
    }

    func testExtend() {
        var e = SelectionEditor(bounds: bounds, rect: CGRect(x: 100, y: 100, width: 100, height: 100))
        e.extend(toInclude: CGPoint(x: 400, y: 50))
        XCTAssertEqual(e.rect, CGRect(x: 100, y: 50, width: 300, height: 150))
    }

    func testKeyboardNudges() {
        var e = SelectionEditor(bounds: bounds, rect: CGRect(x: 100, y: 100, width: 10, height: 10))
        e.expand(.left)
        XCTAssertEqual(e.rect, CGRect(x: 99, y: 100, width: 11, height: 10))
        e.expand(.down)
        XCTAssertEqual(e.rect, CGRect(x: 99, y: 100, width: 11, height: 11))
        e.shrink(.right)
        XCTAssertEqual(e.rect, CGRect(x: 99, y: 100, width: 10, height: 11))
        e.shrink(.up)
        XCTAssertEqual(e.rect, CGRect(x: 99, y: 101, width: 10, height: 10))
        e.nudge(.right)
        XCTAssertEqual(e.rect, CGRect(x: 100, y: 101, width: 10, height: 10))
        var tiny = SelectionEditor(bounds: bounds, rect: CGRect(x: 0, y: 0, width: 1, height: 1))
        tiny.shrink(.left)
        XCTAssertEqual(tiny.rect?.width, 1, "不能收缩到 0")
        tiny.nudge(.left)
        XCTAssertEqual(tiny.rect?.minX, 0, "不能移出边界")
    }

    func testSetSize() {
        var e = SelectionEditor(bounds: bounds, rect: CGRect(x: 900, y: 10, width: 10, height: 10))
        e.setSize(width: 300, height: 200)
        XCTAssertEqual(e.rect, CGRect(x: 700, y: 10, width: 300, height: 200))
    }
}

final class ToolbarLayoutTests: XCTestCase {
    let bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)
    let size = CGSize(width: 200, height: 30)

    func testBelowRightAligned() {
        let f = ToolbarLayout.frame(for: size, selection: CGRect(x: 300, y: 100, width: 400, height: 300), bounds: bounds)
        XCTAssertEqual(f.maxX, 700)
        XCTAssertEqual(f.minY, 406)
    }

    func testFlipsAboveWhenNoRoomBelow() {
        let f = ToolbarLayout.frame(for: size, selection: CGRect(x: 300, y: 500, width: 400, height: 290), bounds: bounds)
        XCTAssertEqual(f.maxY, 494)
    }

    func testInsideWhenFullScreen() {
        let f = ToolbarLayout.frame(for: size, selection: bounds, bounds: bounds)
        XCTAssertTrue(bounds.contains(f))
        XCTAssertEqual(f.maxY, 794)
    }

    func testClampsHorizontally() {
        let f = ToolbarLayout.frame(for: size, selection: CGRect(x: 0, y: 100, width: 50, height: 50), bounds: bounds)
        XCTAssertGreaterThanOrEqual(f.minX, 0)
    }

    func testCursorAccessoryFlips() {
        let f = ToolbarLayout.cursorAccessoryFrame(for: CGSize(width: 100, height: 100), cursor: CGPoint(x: 990, y: 790), bounds: bounds)
        XCTAssertTrue(bounds.contains(f))
        XCTAssertLessThan(f.maxX, 990)
    }
}
