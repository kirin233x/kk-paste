import XCTest
@testable import KKCore

final class PinGeometryTests: XCTestCase {
    func testRotatedBoundingSize() {
        let s = CGSize(width: 200, height: 100)
        XCTAssertEqual(PinGeometry.rotatedBoundingSize(s, degrees: 0), s)
        XCTAssertEqual(PinGeometry.rotatedBoundingSize(s, degrees: 90), CGSize(width: 100, height: 200))
        XCTAssertEqual(PinGeometry.rotatedBoundingSize(s, degrees: 180), s)
        let d45 = PinGeometry.rotatedBoundingSize(CGSize(width: 100, height: 100), degrees: 45)
        XCTAssertEqual(d45.width, 141.421, accuracy: 0.001)
    }

    func testZoomKeepsAnchorFixed() {
        let frame = CGRect(x: 100, y: 100, width: 200, height: 100)
        let anchor = CGPoint(x: 150, y: 125) // 左 1/4、下 1/4
        let z = PinGeometry.zoom(frame: frame, to: CGSize(width: 400, height: 200), anchor: anchor)
        XCTAssertEqual(z, CGRect(x: 50, y: 75, width: 400, height: 200))
    }

    func testNextZoomSteps() {
        XCTAssertEqual(PinGeometry.nextZoom(1, zoomIn: true), 1.25)
        XCTAssertEqual(PinGeometry.nextZoom(1, zoomIn: false), 0.9)
        XCTAssertEqual(PinGeometry.nextZoom(0.5, zoomIn: true), 0.6)
        XCTAssertEqual(PinGeometry.nextZoom(0.05, zoomIn: false), 0.05)
        XCTAssertEqual(PinGeometry.nextZoom(10, zoomIn: true), 10)
    }

    func testNormalize() {
        XCTAssertEqual(PinGeometry.normalize(degrees: -90), 270)
        XCTAssertEqual(PinGeometry.normalize(degrees: 450), 90)
    }
}
