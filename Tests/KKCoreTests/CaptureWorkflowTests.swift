import XCTest
import KKCore

final class CaptureWorkflowTests: XCTestCase {
    func testHighlighterPrefersNearestLineAndRejectsNoise() {
        var rows = Array(repeating: 0, count: 60)
        for i in 4..<15 { rows[i] = 7 }
        for i in 24..<42 { rows[i] = 5 }
        rows[29] = 0
        XCTAssertEqual(Highlighter.line(in: rows, near: 28, tolerance: 12), 24..<42)
        XCTAssertNil(Highlighter.line(in: Array(repeating: 4, count: 60), near: 28, tolerance: 12))
        XCTAssertEqual(ImageFormat(fileExtension: "WEBP"), .webp)
    }

    func testCurvedArrowTracksItsVisiblePath() {
        var style = AnnotationStyle()
        style.bend = 0.5
        let a = Annotation(tool: .arrow, style: style, points: [.zero, CGPoint(x: 100, y: 0)])
        XCTAssertEqual(AnnotationGeometry.arrowControl(a), CGPoint(x: 50, y: 50))
        XCTAssertTrue(AnnotationGeometry.hitTest(a, point: CGPoint(x: 50, y: 25), tolerance: 1))
        XCTAssertFalse(AnnotationGeometry.hitTest(a, point: CGPoint(x: 50, y: 0), tolerance: 1))
    }

    func testCameraAndShortcutDefaults() throws {
        let defaults = try JSONDecoder().decode(RecordingSettings.self, from: Data("{}".utf8))
        XCTAssertFalse(defaults.camera)
        XCTAssertFalse(defaults.showShortcuts)
        XCTAssertFalse(defaults.studio)
        let bad = try JSONDecoder().decode(RecordingSettings.self, from: Data(#"{"cameraCorner":9,"cameraPercent":-5}"#.utf8))
        XCTAssertEqual(bad.cameraCorner, 3)
        XCTAssertEqual(bad.cameraPercent, 10)
    }

    func testLayoutRetainsPixelsAndExactRatio() throws {
        let sizes = [CGSize(width: 102, height: 57), CGSize(width: 84, height: 98)]
        for horizontal in [true, false] {
            var o = PhotoLayout.Options()
            o.horizontal = horizontal
            o.aspect = 1
            o.padding = 13
            o.gap = 17
            let output = try XCTUnwrap(PhotoLayout(sizes, options: o))
            XCTAssertEqual(output.size.width * 9, output.size.height * 16)
            XCTAssertEqual(output.frames.map(\.size), sizes)
            let bounds = CGRect(origin: .zero, size: output.size).insetBy(dx: 13, dy: 13)
            XCTAssertTrue(output.frames.allSatisfy { bounds.contains($0) })
            let a = output.frames[0], b = output.frames[1]
            XCTAssertEqual(horizontal ? b.minX - a.maxX : b.minY - a.maxY, 17)
        }
    }

    func testLayoutLimitsAndAlignment() throws {
        var o = PhotoLayout.Options()
        o.padding = 0
        o.alignment = 2
        let sizes = [CGSize(width: 200, height: 80), CGSize(width: 40, height: 80)]
        let output = try XCTUnwrap(PhotoLayout(sizes, options: o))
        XCTAssertEqual(output.frames.last?.minX, 160)
        XCTAssertNil(PhotoLayout([], options: o))
        XCTAssertNil(PhotoLayout([CGSize(width: 3000, height: 20000)], options: o))
        o.aspect = 999
        XCTAssertNil(PhotoLayout(sizes, options: o))
    }

    func testProjectRoundTripAndValidation() throws {
        var doc = AnnotationDocument()
        doc.nextCounter = 5
        doc.items = [Annotation(tool: .spotlight, style: .defaults(for: .spotlight),
                                points: [CGPoint(x: 20, y: 30), CGPoint(x: 100, y: 120)])]
        let translated = doc.translated(by: CGVector(dx: -20, dy: -30))
        let file = ShotProject(png: Data([1, 2, 3]), document: translated, rotation: 90, flipV: true)
        let restored = try ShotProject.read(file.encode())
        XCTAssertEqual(restored.document, translated)
        XCTAssertEqual(restored.document.items.first?.points.first, CGPoint.zero)
        XCTAssertTrue(restored.flipV)
        XCTAssertEqual(restored.rotation, 90)
        doc.items[0].points = []
        XCTAssertThrowsError(try ShotProject.read(ShotProject(png: file.png, document: doc).encode()))
        XCTAssertThrowsError(try ShotProject.read(Data()))
    }

    func testRecordingScaleUsesEvenDimensions() throws {
        let json = Data(#"{"videoScale":0.75,"clickRadius":999,"bitrateFactor":1.6}"#.utf8)
        let options = try JSONDecoder().decode(RecordingSettings.self, from: json)
        XCTAssertEqual(options.clickRadius, 80)
        XCTAssertEqual(options.bitrateFactor, 1.6)
        XCTAssertEqual(options.videoSize(CGSize(width: 1921, height: 1082)), CGSize(width: 1440, height: 810))
        XCTAssertEqual(options.videoSize(CGSize(width: 2, height: 2)), CGSize(width: 2, height: 2))
    }

    func testOldSettingsAndPreset() throws {
        var old = try JSONDecoder().decode(OutputSettings.self, from: Data(#"{"previewSeconds":500,"quality":78}"#.utf8))
        XCTAssertTrue(old.showPreview)
        XCTAssertEqual(old.previewSeconds, 60)
        XCTAssertEqual(old.quality, 78)
        old.layoutPreset = PhotoLayout.Options()
        XCTAssertEqual(try JSONDecoder().decode(OutputSettings.self, from: JSONEncoder().encode(old)), old)
    }
}
