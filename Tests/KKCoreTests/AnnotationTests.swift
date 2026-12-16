import XCTest
@testable import KKCore

final class AnnotationGeometryTests: XCTestCase {
    func rect(_ a: CGPoint, _ b: CGPoint, tool: AnnotationTool = .rect) -> Annotation {
        Annotation(tool: tool, style: AnnotationStyle(), points: [a, b])
    }

    func testSnap45() {
        let p = AnnotationGeometry.snap45(from: .zero, to: CGPoint(x: 100, y: 10))
        XCTAssertEqual(p.y, 0, accuracy: 0.001)
        let d = AnnotationGeometry.snap45(from: .zero, to: CGPoint(x: 100, y: 90))
        XCTAssertEqual(d.x, d.y, accuracy: 0.001)
        let v = AnnotationGeometry.snap45(from: .zero, to: CGPoint(x: 5, y: -100))
        XCTAssertEqual(v.x, 0, accuracy: 0.001)
    }

    func testConstrainedRect() {
        let (a, b) = AnnotationGeometry.constrainedRect(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 60, y: 30), square: true, fromCenter: false)
        XCTAssertEqual(a, CGPoint(x: 10, y: 10))
        XCTAssertEqual(b, CGPoint(x: 60, y: 60))
        let (c, d) = AnnotationGeometry.constrainedRect(from: CGPoint(x: 50, y: 50), to: CGPoint(x: 70, y: 60), square: false, fromCenter: true)
        XCTAssertEqual(c, CGPoint(x: 30, y: 40))
        XCTAssertEqual(d, CGPoint(x: 70, y: 60))
    }

    func testRectHitTestOutlineVsFill() {
        var a = rect(CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 100))
        XCTAssertTrue(AnnotationGeometry.hitTest(a, point: CGPoint(x: 1, y: 50), tolerance: 3))
        XCTAssertFalse(AnnotationGeometry.hitTest(a, point: CGPoint(x: 50, y: 50), tolerance: 3))
        a.style.fill = RGBAColor(r: 0, g: 0, b: 0)
        XCTAssertTrue(AnnotationGeometry.hitTest(a, point: CGPoint(x: 50, y: 50), tolerance: 3))
    }

    func testEllipseHit() {
        let a = rect(CGPoint(x: 0, y: 0), CGPoint(x: 200, y: 100), tool: .ellipse)
        XCTAssertTrue(AnnotationGeometry.hitTest(a, point: CGPoint(x: 100, y: 1), tolerance: 3))
        XCTAssertFalse(AnnotationGeometry.hitTest(a, point: CGPoint(x: 100, y: 50), tolerance: 3))
        XCTAssertFalse(AnnotationGeometry.hitTest(a, point: CGPoint(x: 2, y: 2), tolerance: 3), "椭圆外的角落不命中")
    }

    func testLineHit() {
        let a = rect(CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), tool: .line)
        XCTAssertTrue(AnnotationGeometry.hitTest(a, point: CGPoint(x: 50, y: 3), tolerance: 2))
        XCTAssertFalse(AnnotationGeometry.hitTest(a, point: CGPoint(x: 50, y: 10), tolerance: 2))
        XCTAssertFalse(AnnotationGeometry.hitTest(a, point: CGPoint(x: 120, y: 0), tolerance: 2))
    }

    func testRotatedHitTest() {
        var a = rect(CGPoint(x: 0, y: 40), CGPoint(x: 100, y: 60))
        a.style.fill = RGBAColor(r: 0, g: 0, b: 0)
        XCTAssertFalse(AnnotationGeometry.hitTest(a, point: CGPoint(x: 50, y: 5), tolerance: 1))
        a.rotation = .pi / 2
        XCTAssertTrue(AnnotationGeometry.hitTest(a, point: CGPoint(x: 50, y: 5), tolerance: 1))
        XCTAssertFalse(AnnotationGeometry.hitTest(a, point: CGPoint(x: 5, y: 50), tolerance: 1))
    }

    func testCornerDragAndRotationHandle() {
        let a = rect(CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 50))
        let b = AnnotationGeometry.drag(.corner(2), of: a, to: CGPoint(x: 150, y: 80))
        XCTAssertEqual(b.twoPointRect, CGRect(x: 0, y: 0, width: 150, height: 80))
        let c = AnnotationGeometry.drag(.corner(2), of: a, to: CGPoint(x: 150, y: 80), fromCenter: true)
        XCTAssertEqual(c.twoPointRect, CGRect(x: -50, y: -30, width: 200, height: 110))
        // 把旋转控制点拖到正右方 = 顺时针 90°
        let r = AnnotationGeometry.drag(.rotation, of: a, to: CGPoint(x: 500, y: 25))
        XCTAssertEqual(r.rotation, .pi / 2, accuracy: 0.0001)
    }

    func testLineHandlesAndNoRotation() {
        let a = rect(.zero, CGPoint(x: 10, y: 10), tool: .arrow)
        XCTAssertFalse(a.supportsRotation)
        XCTAssertEqual(AnnotationGeometry.handles(a).count, 2)
    }

    func testMoveAndTranslateDocument() {
        let a = rect(.zero, CGPoint(x: 10, y: 10))
        XCTAssertEqual(AnnotationGeometry.move(a, by: CGVector(dx: 5, dy: -5)).points, [CGPoint(x: 5, y: -5), CGPoint(x: 15, y: 5)])
        var doc = AnnotationDocument()
        doc.items = [a]
        XCTAssertEqual(doc.translated(by: CGVector(dx: -1, dy: -1)).items[0].points[0], CGPoint(x: -1, y: -1))
    }

    func testDocumentCodable() throws {
        var doc = AnnotationDocument()
        doc.items = [Annotation(tool: .text, style: AnnotationStyle(), points: [CGPoint(x: 1, y: 2)], text: "你好")]
        doc.nextCounter = 4
        let back = try JSONDecoder().decode(AnnotationDocument.self, from: JSONEncoder().encode(doc))
        XCTAssertEqual(back, doc)
    }
}

final class UndoStackTests: XCTestCase {
    func testUndoRedo() {
        var s = UndoStack<Int>()
        var value = 0
        s.record(value); value = 1
        s.record(value); value = 2
        XCTAssertTrue(s.canUndo)
        value = s.undo(current: value)!
        XCTAssertEqual(value, 1)
        value = s.undo(current: value)!
        XCTAssertEqual(value, 0)
        XCTAssertNil(s.undo(current: value))
        value = s.redo(current: value)!
        XCTAssertEqual(value, 1)
        // 新的修改清空重做栈
        s.record(value); value = 5
        XCTAssertFalse(s.canRedo)
    }

    func testDuplicateRecordIgnoredAndLimit() {
        var s = UndoStack<Int>(limit: 3)
        s.record(1); s.record(1)
        XCTAssertEqual(s.undoStates, [1])
        s.record(2); s.record(3); s.record(4)
        XCTAssertEqual(s.undoStates, [2, 3, 4])
    }
}

final class PaletteFileTests: XCTestCase {
    func testRoundTrip() {
        let colors = [RGBAColor(r: 255, g: 0, b: 0), RGBAColor(r: 0, g: 0, b: 255, a: 128)]
        let text = PaletteFile.export(colors)
        XCTAssertEqual(PaletteFile.parse(text), colors)
    }

    func testIgnoresCommentsAndGarbage() {
        XCTAssertEqual(PaletteFile.parse("# my colors\n\n#00FF00\nnot a color\n// x\n"), [RGBAColor(r: 0, g: 255, b: 0)])
    }
}
