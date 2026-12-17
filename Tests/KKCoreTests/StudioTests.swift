import AVFoundation
import CoreImage
import KKCore
import XCTest

final class StudioTests: XCTestCase {
    func testPointerAndZoom() {
        var track = StudioTimeline(replacesCursor: true)
        track.record(CGPoint(x: 0.1, y: 0.3), at: 0, clicked: false)
        track.record(CGPoint(x: 0.5, y: 0.3), at: 0.06, clicked: false)
        XCTAssertGreaterThan(track.pointer(at: 0.03, smooth: true)?.x ?? 0, 0.1)
        track.record(CGPoint(x: 2, y: 0), at: 0.8, clicked: true)
        XCTAssertNil(track.pointer(at: 0.9, smooth: true))
        XCTAssertTrue(track.clicks.isEmpty)
        track.record(CGPoint(x: 0.95, y: 0.02), at: 1, clicked: true)
        XCTAssertEqual(track.zoom(at: 0, factor: 2).scale, 1)
        XCTAssertEqual(track.zoom(at: 1.3, factor: 2).center, CGPoint(x: 0.75, y: 0.25))
        XCTAssertEqual(track.zoom(at: 3, factor: 2).scale, 1)
    }

    /// 实际写一段 H.264，走自定义合成器抽帧并导出成片，避免只测时间线公式。
    func testVideoComposition() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("source.mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 180])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let pool = try XCTUnwrap(adaptor.pixelBufferPool)
        let context = CIContext(options: [.useSoftwareRenderer: true])
        for n in 0..<8 {
            var buffer: CVPixelBuffer?
            XCTAssertEqual(CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer), kCVReturnSuccess)
            let frame = try XCTUnwrap(buffer)
            context.render(CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 180)), to: frame)
            for _ in 0..<200 where !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 10_000_000) }
            XCTAssertTrue(adaptor.append(frame, withPresentationTime: CMTime(value: Int64(n), timescale: 8)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        let asset = AVURLAsset(url: url)
        var o = StudioOptions()
        o.aspect = 2
        o.background = 2
        o.zoom = 1.7
        var timeline = StudioTimeline()
        timeline.record(CGPoint(x: 0.8, y: 0.5), at: 0.1, clicked: true)
        let composition = try XCTUnwrap(o.composition(for: asset, timeline: timeline))
        let g = AVAssetImageGenerator(asset: asset)
        g.videoComposition = composition
        let (image, _) = try await g.image(at: CMTime(value: 2, timescale: 8))
        XCTAssertEqual(image.width, 320)
        XCTAssertEqual(image.height, 320)
        let output = dir.appendingPathComponent("render.mp4")
        let session = try XCTUnwrap(AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality))
        session.outputFileType = .mp4
        session.outputURL = output
        session.videoComposition = composition
        await session.export()
        XCTAssertEqual(session.status, .completed, session.error?.localizedDescription ?? "")
        let tracks = try await AVURLAsset(url: output).loadTracks(withMediaType: .video)
        let size = try await XCTUnwrap(tracks.first).load(.naturalSize)
        XCTAssertEqual(size, CGSize(width: 320, height: 320))
    }
}
