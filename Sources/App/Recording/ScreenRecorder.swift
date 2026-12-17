import AVFoundation
import ApplicationServices
import AppKit
import CoreMedia
import KKCore
import ScreenCaptureKit

enum RecordingError: LocalizedError {
    case failed(String)
    var errorDescription: String? {
        switch self { case .failed(let m): return m }
    }
}

/// 录制目标。
enum RecordTarget {
    /// 显示器上的区域；rect 为显示器本地坐标（point，左上原点），nil 表示整个显示器。
    case display(id: CGDirectDisplayID, rect: CGRect?)
    /// 单个窗口（窗口移动时跟随）。
    case window(id: CGWindowID)
}

/// 点击高亮：记录鼠标按下的位置与时间（CG 全局坐标）。
final class ClickTracker {
    struct Click { let point: CGPoint; let time: CFTimeInterval }
    private var monitors: [Any] = []
    private let lock = NSLock()
    private var clicks: [Click] = []
    static let duration: CFTimeInterval = 0.45

    func start() {
        let handler: (NSEvent) -> Void = { [weak self] _ in
            let loc = NSEvent.mouseLocation
            let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
            let cg = CGPoint(x: loc.x, y: primaryHeight - loc.y)
            self?.add(Click(point: cg, time: CACurrentMediaTime()))
        }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: handler) {
            monitors.append(m)
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { e in handler(e); return e }) {
            monitors.append(m)
        }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    private func add(_ c: Click) {
        lock.lock(); defer { lock.unlock() }
        clicks.append(c)
        clicks.removeAll { c.time - $0.time > Self.duration }
    }

    func active(at now: CFTimeInterval) -> [Click] {
        lock.lock(); defer { lock.unlock() }
        return clicks.filter { now - $0.time >= 0 && now - $0.time < Self.duration }
    }
}

/// ScreenCaptureKit 录屏：SCStream → AVAssetWriter。
/// 本 App 的所有窗口（控制条、选区边框、倒计时）通过 SCContentFilter 排除，不会被录进视频。
final class ScreenRecorder: NSObject, SCStreamOutput, SCStreamDelegate {
    private let queue = DispatchQueue(label: "com.kk.snappin.recorder")
    private var stream: SCStream?
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var frameAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var lastScreen: CVPixelBuffer?
    private var frameTimer: DispatchSourceTimer?
    private var lastPTS = -Double.infinity
    private var audioInput: AVAssetWriterInput?
    private var micInput: AVAssetWriterInput?
    private var clock = PauseClock()
    private var sessionStarted = false
    private var startHostTime: Double = 0
    private var sessionStartTime: Double = 0
    private var lastAudioTime: [ObjectIdentifier: Double] = [:]
    private var overlay: PresentationOverlay?
    private var clickTracker: ClickTracker?
    /// 视频帧像素 = (CG 全局点 - origin) * scale
    private var trackedWindow: CGWindowID?
    private var nextPositionCheck: Double = 0
    private var clickOrigin = CGPoint.zero
    private var clickScale: CGFloat = 1
    private(set) var timeline = StudioTimeline()
    private var lastClickTime: CFTimeInterval = 0
    private var clickOptions = RecordingSettings()
    private(set) var outputURL: URL?
    private var lastError: Error?
    /// 录制意外中止（例如显示器断开、权限被撤销）时回调（主线程）。
    var onError: ((Error) -> Void)?

    func start(target: RecordTarget, settings: RecordingSettings, to url: URL, microphone: Bool) async throws {
        if settings.showShortcuts && !AXIsProcessTrusted() {
            throw RecordingError.failed("显示组合快捷键需要辅助功能权限，请授权或关闭该选项。")
        }
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw RecordingError.failed("无法获取屏幕内容：\(error.localizedDescription)。请确认已授予屏幕录制权限。")
        }
        let ownApp = content.applications.first { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let config = SCStreamConfiguration()
        let filter: SCContentFilter
        var pixelSize: CGSize

        switch target {
        case .display(let id, let rect):
            guard let display = content.displays.first(where: { $0.displayID == id }) else {
                throw RecordingError.failed("找不到要录制的显示器")
            }
            if settings.hideDesktop {
                // 按应用排除自身，确保开录后才出现的控制条也不会进入画面。
                let hidden = content.applications.filter {
                    $0.processID == ProcessInfo.processInfo.processIdentifier ||
                    $0.bundleIdentifier == "com.apple.finder" || $0.bundleIdentifier == "com.apple.WidgetKit.WidgetHost"
                }
                let visible = content.windows.filter { $0.owningApplication?.bundleIdentifier == "com.apple.finder" && $0.windowLayer >= 0 }
                filter = SCContentFilter(display: display, excludingApplications: hidden, exceptingWindows: visible)
            } else {
                filter = SCContentFilter(display: display, excludingApplications: ownApp.map { [$0] } ?? [], exceptingWindows: [])
            }
            let scale = CGFloat(filter.pointPixelScale)
            let full = CGRect(x: 0, y: 0, width: display.width, height: display.height)
            let r = (rect ?? full).intersection(full).integral
            guard r.width >= 2, r.height >= 2 else { throw RecordingError.failed("录制区域太小") }
            if rect != nil { config.sourceRect = r }
            pixelSize = CGSize(width: r.width * scale, height: r.height * scale)
            clickOrigin = CGPoint(x: display.frame.minX + r.minX, y: display.frame.minY + r.minY)
            clickScale = scale
        case .window(let id):
            guard let window = content.windows.first(where: { $0.windowID == id }) else {
                throw RecordingError.failed("找不到要录制的窗口（可能已关闭或不在当前桌面）")
            }
            filter = SCContentFilter(desktopIndependentWindow: window)
            let scale = CGFloat(filter.pointPixelScale)
            pixelSize = CGSize(width: window.frame.width * scale, height: window.frame.height * scale)
            trackedWindow = id
            clickOrigin = window.frame.origin
            clickScale = scale
        }
        // H.264 / HEVC 要求偶数尺寸
        let size = settings.videoSize(pixelSize)
        let width = Int(size.width), height = Int(size.height)
        clickScale *= settings.videoScale
        clickOptions = settings
        timeline = StudioTimeline(replacesCursor: settings.studio && settings.showsCursor,
                                  showClicks: settings.studio && settings.highlightClicks)
        config.width = width
        config.height = height
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(1, settings.fps)))
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.showsCursor = settings.showsCursor && !settings.studio
        config.queueDepth = 6
        config.scalesToFit = settings.videoScale < 1
        if settings.captureSystemAudio {
            config.capturesAudio = true
            config.excludesCurrentProcessAudio = true
            config.sampleRate = 48_000
            config.channelCount = 2
        }
        var wantsMic = false
        if microphone {
            if #available(macOS 15.0, *) {
                config.captureMicrophone = true
                wantsMic = true
            }
        }

        // 写入器
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        } catch {
            throw RecordingError.failed("无法创建视频文件：\(error.localizedDescription)")
        }
        let codec: AVVideoCodecType = settings.codec == .hevc ? .hevc : .h264
        let bitrate = Double(width * height) * Double(settings.fps) * (settings.codec == .hevc ? 0.08 : 0.12)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: max(1_000_000, Int(bitrate * settings.bitrateFactor)),
                AVVideoExpectedSourceFrameRateKey: settings.fps,
                AVVideoMaxKeyFrameIntervalKey: settings.fps * 2,
            ] as [String: Any],
        ])
        video.expectsMediaDataInRealTime = true
        guard writer.canAdd(video) else { throw RecordingError.failed("编码器不支持当前视频参数（\(width)×\(height)）") }
        if settings.camera || settings.showShortcuts || settings.studio {
            frameAdaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
            ])
        }
        writer.add(video)
        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 128_000,
        ]
        if settings.captureSystemAudio {
            let a = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            a.expectsMediaDataInRealTime = true
            if writer.canAdd(a) { writer.add(a); audioInput = a }
        }
        if wantsMic {
            let m = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            m.expectsMediaDataInRealTime = true
            if writer.canAdd(m) { writer.add(m); micInput = m }
        }
        guard writer.startWriting() else {
            throw RecordingError.failed("无法开始写入视频：\(writer.error?.localizedDescription ?? "未知错误")")
        }
        self.writer = writer
        videoInput = video
        outputURL = url

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        do {
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            if settings.captureSystemAudio { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
            if wantsMic, #available(macOS 15.0, *) {
                try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue)
            }
            if settings.camera || settings.showShortcuts {
                let layer = PresentationOverlay(settings: settings)
                overlay = layer
                try await layer.startCamera()
                await layer.startShortcuts()
            }
            try await stream.startCapture()
        } catch {
            await overlay?.stop()
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            throw RecordingError.failed("无法开始录制：\(error.localizedDescription)")
        }
        self.stream = stream
        if settings.highlightClicks || settings.studio {
            let tracker = ClickTracker()
            await MainActor.run { tracker.start() }
            queue.sync { clickTracker = tracker }
        }
    }

    func pause() {
        overlay?.setPaused(true)
        queue.async { self.lastScreen = nil; self.clock.pause() }
    }
    func resume() {
        overlay?.setPaused(false)
        queue.async { self.lastClickTime = CACurrentMediaTime(); self.clock.resume() }
    }

    /// 有效录制时长（秒，不含暂停）。
    func elapsed() -> TimeInterval {
        queue.sync {
            sessionStarted ? clock.elapsed(start: startHostTime, now: CMClockGetTime(CMClockGetHostTimeClock()).seconds) : 0
        }
    }

    private func stopPresentation() async {
        await overlay?.stop()
        let tracker = queue.sync { () -> ClickTracker? in
            lastPTS = .infinity
            frameTimer?.cancel()
            frameTimer = nil
            lastScreen = nil
            defer { clickTracker = nil }
            return clickTracker
        }
        if let tracker { await MainActor.run { tracker.stop() } }
    }

    func stop() async throws -> URL {
        await stopPresentation()
        if let stream { try? await stream.stopCapture() }
        stream = nil
        guard let writer, let url = outputURL else { throw RecordingError.failed("没有正在进行的录制") }
        let started: Bool = queue.sync {
            videoInput?.markAsFinished()
            audioInput?.markAsFinished()
            micInput?.markAsFinished()
            return sessionStarted
        }
        guard started else {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            throw RecordingError.failed("没有录到任何画面（录制时间太短，或画面没有任何变化前就停止了）")
        }
        await writer.finishWriting()
        if writer.status != .completed {
            throw RecordingError.failed("视频写入失败：\(writer.error?.localizedDescription ?? lastError?.localizedDescription ?? "未知错误")")
        }
        return url
    }

    func cancel() async {
        await stopPresentation()
        if let stream { try? await stream.stopCapture() }
        stream = nil
        writer?.cancelWriting()
        if let url = outputURL { try? FileManager.default.removeItem(at: url) }
    }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sampleBuffer.isValid, let writer, writer.status == .writing else { return }
        switch type {
        case .screen:
            guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let raw = attachments.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
                  let videoInput else { return }
            let pts = sampleBuffer.presentationTimeStamp.seconds
            if !clickOptions.studio && clickOptions.highlightClicks { updateWindowPosition(at: pts) }
            guard let mapped = clock.map(pts) else { return }
            if !sessionStarted {
                writer.startSession(atSourceTime: CMTime(seconds: mapped, preferredTimescale: 1_000_000_000))
                sessionStarted = true
                startHostTime = pts
                sessionStartTime = mapped
            }
            if let frameAdaptor, let pixelBuffer = sampleBuffer.imageBuffer {
                lastScreen = pixelBuffer
                if frameTimer == nil && lastPTS == -Double.infinity { startFrameTimer() }
                appendFrame(pixelBuffer, using: frameAdaptor, at: mapped)
                return
            }
            if let pixelBuffer = sampleBuffer.imageBuffer {
                drawClicks(clickTracker?.active(at: CACurrentMediaTime()) ?? [], into: pixelBuffer)
            }
            guard videoInput.isReadyForMoreMediaData, let retimed = retime(sampleBuffer, to: mapped) else { return }
            if !videoInput.append(retimed) { lastError = writer.error }
        case .audio:
            append(sampleBuffer, to: audioInput)
        default:
            if #available(macOS 15.0, *), type == .microphone { append(sampleBuffer, to: micInput) }
        }
    }

    /// 静止桌面可能没有新的完整屏幕帧，摄像头、快捷键及演示光标仍需持续刷新。
    /// 保留一帧干净的屏幕画面，在写入器的独立缓冲区上绘制叠层，避免残影。
    private func startFrameTimer() {
        let interval = 1.0 / Double(max(1, clickOptions.fps))
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler { [weak self] in
            guard let self, let frame = self.lastScreen, let adaptor = self.frameAdaptor,
                  !self.clock.isPaused, !self.clock.awaitingResumeAnchor else { return }
            let now = CMClockGetTime(CMClockGetHostTimeClock()).seconds - self.clock.accumulatedPause
            if now - self.lastPTS >= interval * 1.3 { self.appendFrame(frame, using: adaptor, at: now) }
        }
        frameTimer = timer
        timer.resume()
    }

    private func updateWindowPosition(at time: Double) {
        guard let id = trackedWindow, time >= nextPositionCheck else { return }
        nextPositionCheck = time + 0.1
        guard let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]],
              let entry = info.first, let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: bounds), rect.width > 0 else { return }
        clickOrigin = rect.origin
    }

    private func appendFrame(_ pixelBuffer: CVPixelBuffer, using adaptor: AVAssetWriterInputPixelBufferAdaptor, at mapped: Double) {
        guard mapped > lastPTS, adaptor.assetWriterInput.isReadyForMoreMediaData else { return }
        let events = clickTracker?.active(at: CACurrentMediaTime()) ?? []
        if clickOptions.studio {
            updateWindowPosition(at: mapped + clock.accumulatedPause)
            let time = mapped - sessionStartTime
            let width = CGFloat(CVPixelBufferGetWidth(pixelBuffer))
            let height = CGFloat(CVPixelBufferGetHeight(pixelBuffer))
            func relative(_ p: CGPoint) -> CGPoint {
                CGPoint(x: (p.x - clickOrigin.x) * clickScale / width, y: (p.y - clickOrigin.y) * clickScale / height)
            }
            for event in events where event.time > lastClickTime {
                lastClickTime = event.time
                if event.time >= startHostTime && !clock.isPaused {
                    timeline.record(relative(event.point), at: time, clicked: true)
                }
            }
            if timeline.replacesCursor, let point = CGEvent(source: nil)?.location {
                timeline.record(relative(point), at: time, clicked: false)
            }
        }
        let pts = CMTime(seconds: mapped, preferredTimescale: 1_000_000_000)
        var output = pixelBuffer
        if overlay != nil {
            var copy: CVPixelBuffer?
            guard let pool = adaptor.pixelBufferPool,
                  CVPixelBufferPoolCreatePixelBuffer(nil, pool, &copy) == kCVReturnSuccess,
                  let copy, Self.copyPixels(from: pixelBuffer, into: copy) else { return }
            drawClicks(clickOptions.studio ? [] : events, into: copy)
            output = copy
        }
        if adaptor.append(output, withPresentationTime: pts) { lastPTS = mapped }
        else { lastError = writer?.error }
    }

    private static func copyPixels(from src: CVPixelBuffer, into dst: CVPixelBuffer) -> Bool {
        guard CVPixelBufferGetWidth(src) == CVPixelBufferGetWidth(dst),
              CVPixelBufferGetHeight(src) == CVPixelBufferGetHeight(dst),
              CVPixelBufferLockBaseAddress(src, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(src, .readOnly) }
        guard CVPixelBufferLockBaseAddress(dst, []) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(dst, []) }
        guard let a = CVPixelBufferGetBaseAddress(src), let b = CVPixelBufferGetBaseAddress(dst) else { return false }
        let srcStride = CVPixelBufferGetBytesPerRow(src), dstStride = CVPixelBufferGetBytesPerRow(dst)
        for y in 0..<CVPixelBufferGetHeight(src) {
            memcpy(b.advanced(by: y * dstStride), a.advanced(by: y * srcStride), CVPixelBufferGetWidth(src) * 4)
        }
        return true
    }

    private func append(_ sampleBuffer: CMSampleBuffer, to input: AVAssetWriterInput?) {
        guard sessionStarted, let input, input.isReadyForMoreMediaData,
              !clock.isPaused, !clock.awaitingResumeAnchor else { return }
        let t = sampleBuffer.presentationTimeStamp.seconds - clock.accumulatedPause
        let key = ObjectIdentifier(input)
        guard t >= sessionStartTime, t > (lastAudioTime[key] ?? -.infinity),
              let retimed = retime(sampleBuffer, to: t) else { return }
        lastAudioTime[key] = t
        input.append(retimed)
    }

    private func retime(_ buffer: CMSampleBuffer, to seconds: Double) -> CMSampleBuffer? {
        let offset = CMTimeSubtract(CMTime(seconds: seconds, preferredTimescale: 1_000_000_000), buffer.presentationTimeStamp)
        if CMTimeGetSeconds(offset) == 0 { return buffer }
        var count: CMItemCount = 0
        CMSampleBufferGetSampleTimingInfoArray(buffer, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
        var timing = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: max(1, count))
        CMSampleBufferGetSampleTimingInfoArray(buffer, entryCount: count, arrayToFill: &timing, entriesNeededOut: &count)
        for i in timing.indices {
            timing[i].presentationTimeStamp = CMTimeAdd(timing[i].presentationTimeStamp, offset)
            if timing[i].decodeTimeStamp.isValid {
                timing[i].decodeTimeStamp = CMTimeAdd(timing[i].decodeTimeStamp, offset)
            }
        }
        var out: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: buffer, sampleTimingEntryCount: count,
                                              sampleTimingArray: &timing, sampleBufferOut: &out)
        return out
    }

    private func drawClicks(_ clicks: [ClickTracker.Click], into buffer: CVPixelBuffer) {
        guard overlay != nil || !clicks.isEmpty else { return }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        guard let base = CVPixelBufferGetBaseAddress(buffer),
              let ctx = CGContext(data: base, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return }
        overlay?.draw(in: ctx, size: CGSize(width: w, height: h))
        let now = CACurrentMediaTime()
        for c in clicks {
            let progress = CGFloat((now - c.time) / ClickTracker.duration)
            let x = (c.point.x - clickOrigin.x) * clickScale
            let y = CGFloat(h) - (c.point.y - clickOrigin.y) * clickScale
            let t = min(1, max(0, progress))
            let r = CGFloat(clickOptions.clickRadius) * clickScale * (clickOptions.clickAnimated ? 0.3 + 0.7 * t : 1)
            let color = clickOptions.clickColor
            let alpha = CGFloat(color.alphaComponent) * 0.85 * (clickOptions.clickAnimated ? 1 - t : 1)
            if clickOptions.clickFilled {
                ctx.setFillColor(color.cgColor.copy(alpha: alpha * 0.4) ?? color.cgColor)
                ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            }
            ctx.setStrokeColor(color.cgColor.copy(alpha: alpha) ?? color.cgColor)
            ctx.setLineWidth(3 * clickScale)
            ctx.strokeEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        }
    }

    // MARK: SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        lastError = error
        let handler = onError
        DispatchQueue.main.async { handler?(error) }
    }
}
