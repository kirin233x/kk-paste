import XCTest
@testable import KKCore

final class PauseClockTests: XCTestCase {
    func testPauseRemovesGap() {
        var c = PauseClock()
        XCTAssertEqual(c.map(10), 10)
        XCTAssertEqual(c.map(11), 11)
        c.pause()
        XCTAssertNil(c.map(12))
        XCTAssertNil(c.map(14))
        c.resume()
        XCTAssertEqual(c.map(15)!, 12, accuracy: 1e-9) // 暂停 12→15，扣除 3 秒
        XCTAssertEqual(c.map(16)!, 13, accuracy: 1e-9)
    }

    func testMonotonic() {
        var c = PauseClock()
        XCTAssertEqual(c.map(5), 5)
        XCTAssertNil(c.map(4.9))
        XCTAssertEqual(c.map(5.1), 5.1)
    }

    func testElapsed() {
        var c = PauseClock()
        _ = c.map(0)
        c.pause()
        _ = c.map(5)
        XCTAssertEqual(c.elapsed(start: 0, now: 8), 5, accuracy: 1e-9)
        c.resume()
        _ = c.map(10)
        XCTAssertEqual(c.elapsed(start: 0, now: 12), 7, accuracy: 1e-9)
    }
}

final class GIFPlannerTests: XCTestCase {
    func testDelaysSumToDuration() {
        let d = GIFPlanner.frameDelays(fps: 15, frameCount: 30)
        XCTAssertEqual(d.count, 30)
        XCTAssertEqual(d.reduce(0, +), 2.0, accuracy: 0.011)
        XCTAssertTrue(d.allSatisfy { $0 == 0.06 || $0 == 0.07 })
    }

    func testMinimumDelay() {
        XCTAssertTrue(GIFPlanner.frameDelays(fps: 60, frameCount: 10).allSatisfy { $0 >= 0.02 })
    }

    func testSampleTimes() {
        XCTAssertEqual(GIFPlanner.sampleTimes(start: 1, end: 2, fps: 4), [1, 1.25, 1.5, 1.75])
        XCTAssertEqual(GIFPlanner.sampleTimes(start: 0, end: 0.1, fps: 4).count, 1)
        XCTAssertEqual(GIFPlanner.sampleTimes(start: 2, end: 1, fps: 4), [])
    }

    func testOutputSize() {
        let s = GIFPlanner.outputSize(source: CGSizeLike(w: 1600, h: 900), maxWidth: 800)
        XCTAssertEqual(s.width, 800)
        XCTAssertEqual(s.height, 450)
        let small = GIFPlanner.outputSize(source: CGSizeLike(w: 400, h: 300), maxWidth: 800)
        XCTAssertEqual(small.width, 400)
    }

    func testScaledSize() {
        let s = GIFPlanner.scaledSize(source: CGSizeLike(w: 2880, h: 1800), scale: 0.5)
        XCTAssertEqual(s.width, 1440)
        XCTAssertEqual(s.height, 900)
        XCTAssertEqual(GIFPlanner.scaledSize(source: CGSizeLike(w: 3, h: 3), scale: 0.1).width, 2)
    }

    func testEstimate() {
        XCTAssertEqual(GIFPlanner.estimateBytes(sampleBytes: [10_000, 2_000, 4_000], totalFrames: 11), 10_000 + 30_000 + 800)
        XCTAssertEqual(GIFPlanner.estimateBytes(sampleBytes: [], totalFrames: 5), 0)
        XCTAssertEqual(GIFPlanner.formatBytes(2 * 1024 * 1024), "2.0 MB")
    }

    func testSettingsClamp() throws {
        let json = #"{"fps": 500, "countdownSeconds": -2, "codec": "bogus"}"#.data(using: .utf8)!
        let s = try JSONDecoder().decode(RecordingSettings.self, from: json)
        XCTAssertEqual(s.fps, 60)
        XCTAssertEqual(s.countdownSeconds, 0)
        XCTAssertEqual(s.codec, .h264)
    }
}
