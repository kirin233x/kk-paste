import AppKit
import AVFoundation
import CoreImage
import CoreText
import KKCore

/// 可选的演示叠层。仅缓存最新摄像头画面和短暂的组合键提示。
final class PresentationOverlay: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let session = AVCaptureSession()
    private let cameraQueue = DispatchQueue(label: "com.kk.snappin.camera")
    private let ci = CIContext(options: [.cacheIntermediates: false])
    private let lock = NSLock()
    private var latest: CGImage?
    private var key: (label: String, until: Double)?
    private var monitor: Any?
    private var paused = false
    private let settings: RecordingSettings

    init(settings: RecordingSettings) { self.settings = settings }

    func startCamera() async throws {
        guard settings.camera else { return }
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            throw RecordingError.failed("未获得摄像头权限。请在系统设置中授权，或关闭「摄像头画中画」。")
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            cameraQueue.async {
                do {
                    guard let device = AVCaptureDevice.default(for: .video) else {
                        throw RecordingError.failed("未连接摄像头，请关闭画中画后重试。")
                    }
                    let input = try AVCaptureDeviceInput(device: device)
                    let output = AVCaptureVideoDataOutput()
                    output.alwaysDiscardsLateVideoFrames = true
                    output.setSampleBufferDelegate(self, queue: self.cameraQueue)
                    if self.session.canSetSessionPreset(.medium) { self.session.sessionPreset = .medium }
                    guard self.session.canAddInput(input) else { throw RecordingError.failed("无法连接摄像头") }
                    self.session.addInput(input)
                    guard self.session.canAddOutput(output) else { throw RecordingError.failed("无法读取摄像头画面") }
                    self.session.addOutput(output)
                    self.session.startRunning()
                    guard self.session.isRunning else { throw RecordingError.failed("摄像头启动失败") }
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = sampleBuffer.imageBuffer else { return }
        let image = CIImage(cvPixelBuffer: buffer)
        let cg = ci.createCGImage(image, from: image.extent)
        lock.lock()
        if !paused { latest = cg }
        lock.unlock()
    }

    @MainActor func startShortcuts() {
        guard settings.showShortcuts else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in
            // 只投影操作快捷键，不读取输入字符、剪贴板或保存键盘事件。
            guard let self, !e.isARepeat, e.modifierFlags.contains(.command) || e.modifierFlags.contains(.control) else { return }
            let combo = KeyCombo(event: e)
            guard !combo.keyName.hasPrefix("Key") else { return }
            self.lock.lock()
            if !self.paused { self.key = (combo.displayString, CACurrentMediaTime() + 1.15) }
            self.lock.unlock()
        }
    }

    @MainActor func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        setPaused(true)
    }

    func setPaused(_ value: Bool) {
        lock.lock()
        paused = value
        latest = nil
        key = nil
        lock.unlock()
        if settings.camera {
            cameraQueue.async {
                if value { self.session.stopRunning() } else { self.session.startRunning() }
            }
        }
    }

    func draw(in ctx: CGContext, size: CGSize) {
        lock.lock()
        let camera = latest
        if let k = key, k.until < CACurrentMediaTime() { key = nil }
        let caption = key?.label
        lock.unlock()
        let shortSide = min(size.width, size.height)
        let margin = shortSide * 0.035
        if let camera {
            let d = shortSide * CGFloat(settings.cameraPercent) / 100
            let w = settings.cameraShape == 2 ? min(size.width - 2 * margin, d * 4 / 3) : d
            let x = settings.cameraCorner % 2 == 0 ? margin : size.width - margin - w
            let y = settings.cameraCorner < 2 ? margin : size.height - margin - d
            let r = CGRect(x: x, y: y, width: w, height: d)
            let radius = settings.cameraShape == 0 ? d / 2 : d * 0.08
            let path = CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
            let scale = max(w / CGFloat(camera.width), d / CGFloat(camera.height))
            let iw = CGFloat(camera.width) * scale, ih = CGFloat(camera.height) * scale
            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            ctx.translateBy(x: r.midX, y: r.midY)
            ctx.scaleBy(x: -1, y: 1)
            ctx.draw(camera, in: CGRect(x: -iw / 2, y: -ih / 2, width: iw, height: ih))
            ctx.restoreGState()
            ctx.addPath(path)
            ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.85))
            ctx.setLineWidth(max(1, shortSide * 0.002))
            ctx.strokePath()
        }
        if let caption {
            let height = max(14, min(88, shortSide * 0.07))
            let font = CTFontCreateWithName("Helvetica-Bold" as CFString, height * 0.56, nil)
            let attrs: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1)]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: caption, attributes: attrs))
            let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) + height
            let r = CGRect(x: (size.width - width) / 2, y: margin, width: width, height: height)
            ctx.setFillColor(CGColor(gray: 0.05, alpha: 0.82))
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: height / 4, cornerHeight: height / 4, transform: nil))
            ctx.fillPath()
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: r.minX + height / 2, y: r.minY + height * 0.29)
            CTLineDraw(line, ctx)
        }
    }
}
