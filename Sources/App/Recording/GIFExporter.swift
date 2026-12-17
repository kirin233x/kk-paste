import AVFoundation
import AppKit
import ImageIO
import KKCore
import UniformTypeIdentifiers

/// 视频 → GIF。默认用 ImageIO 编码；本机已安装 gifski 时可选用（只检查本地路径，不联网）。
enum GIFExporter {
    static let gifskiCandidates = ["/opt/homebrew/bin/gifski", "/usr/local/bin/gifski"]

    static var gifskiPath: String? {
        gifskiCandidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    struct Options {
        var fps: Int
        /// 相对视频分辨率的比例，1 为原始分辨率。
        var scale: Double
        var range: CMTimeRange
        var useGifski: Bool
        var composition: AVVideoComposition? = nil
    }

    /// 视频的显示尺寸（像素，已应用旋转）。
    static func videoSize(for asset: AVAsset) async throws -> CGSizeLike {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw RecordingError.failed("文件中没有视频轨道")
        }
        let (natural, transform) = try await track.load(.naturalSize, .preferredTransform)
        let r = CGRect(origin: .zero, size: natural).applying(transform)
        return CGSizeLike(w: abs(r.width), h: abs(r.height))
    }

    static func outputSize(for asset: AVAsset, options: Options) async throws -> (width: Int, height: Int) {
        if let size = options.composition?.renderSize {
            return GIFPlanner.scaledSize(source: CGSizeLike(w: size.width, h: size.height), scale: options.scale)
        }
        return GIFPlanner.scaledSize(source: try await videoSize(for: asset), scale: options.scale)
    }

    private static func generator(for asset: AVAsset, size: (width: Int, height: Int), fps: Int) -> AVAssetImageGenerator {
        let g = AVAssetImageGenerator(asset: asset)
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: size.width, height: size.height)
        g.apertureMode = .cleanAperture
        let tol = CMTime(value: 1, timescale: CMTimeScale(max(2, fps * 2)))
        g.requestedTimeToleranceBefore = tol
        g.requestedTimeToleranceAfter = tol
        return g
    }

    /// 编码少量采样帧估算体积（单帧 GIF 的大小 × 帧数，ImageIO 不做帧间差分，因此误差较小）。
    static func estimate(asset: AVAsset, options: Options) async throws -> Int {
        let size = try await outputSize(for: asset, options: options)
        let times = GIFPlanner.sampleTimes(start: options.range.start.seconds, end: options.range.end.seconds, fps: options.fps)
        guard !times.isEmpty else { return 0 }
        let g = generator(for: asset, size: size, fps: options.fps)
        g.videoComposition = options.composition
        let picks = [0, times.count / 4, times.count / 2, times.count * 3 / 4, times.count - 1]
        var seen = Set<Int>()
        var bytes: [Int] = []
        for i in picks where seen.insert(i).inserted {
            let (image, _) = try await g.image(at: CMTime(seconds: times[i], preferredTimescale: 600))
            bytes.append(encodedSize(image))
        }
        var est = GIFPlanner.estimateBytes(sampleBytes: bytes, totalFrames: times.count)
        if options.useGifski { est = Int(Double(est) * 0.6) } // gifski 有帧间优化，通常更小，仅作粗略参考
        return est
    }

    private static func encodedSize(_ image: CGImage) -> Int {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, 1, nil) else { return 0 }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
        return data.length
    }

    /// 导出 GIF。progress 在主线程回调（0...1）；通过 Task 取消。
    static func export(asset: AVAsset, options: Options, to url: URL,
                       progress: @escaping @MainActor (Double) -> Void) async throws {
        let size = try await outputSize(for: asset, options: options)
        let times = GIFPlanner.sampleTimes(start: options.range.start.seconds, end: options.range.end.seconds, fps: options.fps)
        guard !times.isEmpty else { throw RecordingError.failed("选取的时间范围太短") }
        let g = generator(for: asset, size: size, fps: options.fps)
        g.videoComposition = options.composition

        if options.useGifski {
            guard let gifski = gifskiPath else { throw RecordingError.failed("未找到 gifski（请先执行 brew install gifski）") }
            let dir = Paths.tempDirectory.appendingPathComponent("gif-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            var frames: [String] = []
            for (i, t) in times.enumerated() {
                try Task.checkCancellation()
                let (image, _) = try await g.image(at: CMTime(seconds: t, preferredTimescale: 600))
                let f = dir.appendingPathComponent(String(format: "f%06d.png", i))
                guard let dest = CGImageDestinationCreateWithURL(f as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                    throw RecordingError.failed("无法写入临时帧")
                }
                CGImageDestinationAddImage(dest, image, nil)
                guard CGImageDestinationFinalize(dest) else { throw RecordingError.failed("无法写入临时帧") }
                frames.append(f.path)
                await progress(Double(i + 1) / Double(times.count) * 0.5)
            }
            try await runGifski(gifski, frames: frames, fps: options.fps, width: size.width, output: url)
            await progress(1)
            return
        }

        // 每帧单独编码成单帧 GIF（各自的调色板），立即写入文件：内存只占一帧，长录屏也不会涨到几 GB
        let writer: GIFStreamWriter
        do {
            writer = try GIFStreamWriter(url: url)
        } catch {
            throw RecordingError.failed("无法创建 GIF 文件：\(url.path)（\(error.localizedDescription)）")
        }
        let delays = GIFPlanner.frameDelays(fps: options.fps, frameCount: times.count)
        do {
            for (i, t) in times.enumerated() {
                try Task.checkCancellation()
                let (image, _) = try await g.image(at: CMTime(seconds: t, preferredTimescale: 600))
                let data: Data? = autoreleasepool { Self.singleFrameGIF(image) }
                guard let data else { throw RecordingError.failed("第 \(i + 1) 帧 GIF 编码失败") }
                try writer.append(singleFrameGIF: data, delayCentiseconds: Int((delays[i] * 100).rounded()))
                await progress(Double(i + 1) / Double(times.count) * 0.98)
            }
            try writer.finish()
        } catch {
            try? writer.finish()
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        await progress(1)
    }

    /// 把一帧编码成只含这一帧的 GIF 数据（ImageIO 为它单独生成调色板）。
    private static func singleFrameGIF(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    private static func runGifski(_ path: String, frames: [String], fps: Int, width: Int, output: URL) async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["--fps", "\(fps)", "--width", "\(width)", "--quiet", "-o", output.path] + frames
        let errPipe = Pipe()
        process.standardError = errPipe
        process.standardOutput = FileHandle.nullDevice
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                process.terminationHandler = { p in
                    if p.terminationStatus == 0 {
                        cont.resume()
                    } else {
                        let msg = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                        cont.resume(throwing: RecordingError.failed("gifski 执行失败（退出码 \(p.terminationStatus)）：\(msg)"))
                    }
                }
                do {
                    try process.run()
                } catch {
                    cont.resume(throwing: RecordingError.failed("无法运行 gifski：\(error.localizedDescription)"))
                }
            }
        } onCancel: {
            process.terminate()
        }
    }
}
