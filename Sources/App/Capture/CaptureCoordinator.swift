import AppKit
import KKCore

/// 负责启动截图会话并处理输出。
@MainActor
final class CaptureCoordinator {
    private let settings: SettingsModel
    let capturer = ScreenCapturer()
    private(set) var session: CaptureSession?
    private var starting = false
    private var previousApp: NSRunningApplication?

    /// 会话完成后的输出处理（M2 历史、M3 贴图等通过它接入）。
    var onResult: ((CaptureOutputAction, CaptureResult) -> Void)?
    /// 会话创建后、显示前的配置钩子（检测器、标注、历史回溯等），返回需要随会话存活的对象。
    var configureSession: ((CaptureSession) -> [AnyObject])?
    private var attachments: [AnyObject] = []

    init(settings: SettingsModel) {
        self.settings = settings
    }

    var isActive: Bool { session != nil || starting }

    enum StartMode {
        case interactive
        case fullScreen
        case region(display: UInt32, pixelRect: CGRect)
        /// CG 全局坐标（point）中的矩形，例如窗口 frame。
        case globalRect(CGRect)
        /// 以鼠标为中心的指定像素尺寸。
        case size(width: CGFloat, height: CGFloat)
    }

    func start(_ mode: StartMode = .interactive) {
        guard !isActive else { return }
        guard Permissions.ensureScreenRecording() else { return }
        starting = true
        previousApp = NSWorkspace.shared.frontmostApplication
        let t0 = CFAbsoluteTimeGetCurrent()
        let captureSettings = settings.settings.capture
        Task { @MainActor in
            defer { starting = false }
            do {
                let displays = try await capturer.captureAllDisplays(showsCursor: captureSettings.showsCursor)
                let t1 = CFAbsoluteTimeGetCurrent()
                let session = CaptureSession(displays: displays, settings: captureSettings)
                session.onFinish = { [weak self] action, result in self?.finish(action, result) }
                session.onColorFormatChange = { [weak self] f in self?.settings.update { $0.capture.colorFormat = f } }
                attachments = configureSession?(session) ?? []
                self.session = session
                var initial: (display: Int, pixelRect: CGRect)?
                switch mode {
                case .interactive:
                    break
                case .fullScreen:
                    let mouse = NSEvent.mouseLocation
                    if let i = displays.firstIndex(where: { $0.info.frame.contains(mouse) }) ?? displays.indices.first {
                        initial = (i, CGRect(origin: .zero, size: displays[i].info.pixelSize))
                    }
                case .region(let id, let rect):
                    if let i = displays.firstIndex(where: { $0.info.id == id }) {
                        initial = (i, rect)
                    }
                case .globalRect(let cg):
                    let space = session.space
                    let center = space.appKitPoint(fromCG: CGPoint(x: cg.midX, y: cg.midY))
                    if let i = displays.firstIndex(where: { $0.info.frame.contains(center) }) {
                        let info = displays[i].info
                        let local = space.localRect(fromCG: cg, in: info).intersection(CGRect(origin: .zero, size: info.frame.size))
                        initial = (i, PixelMath.pixelRect(fromLocal: local, scale: info.scale))
                    }
                case .size(let w, let h):
                    let mouse = NSEvent.mouseLocation
                    if let i = displays.firstIndex(where: { $0.info.frame.contains(mouse) }) ?? displays.indices.first {
                        let info = displays[i].info
                        let local = session.space.localPoint(fromAppKit: mouse, in: info)
                        let px = PixelMath.pixel(fromLocal: local, scale: info.scale, pixelSize: info.pixelSize)
                        var ed = SelectionEditor(bounds: CGRect(origin: .zero, size: info.pixelSize),
                                                 rect: CGRect(x: px.x - w / 2, y: px.y - h / 2, width: 1, height: 1))
                        ed.setSize(width: w, height: h)
                        if let r = ed.rect { initial = (i, r) }
                    }
                }
                session.show(initialSelection: initial)
                let t2 = CFAbsoluteTimeGetCurrent()
                Log.app.info("截图耗时：抓屏 \(Int((t1 - t0) * 1000))ms，显示 overlay \(Int((t2 - t1) * 1000))ms，合计 \(Int((t2 - t0) * 1000))ms")
            } catch {
                Log.app.error("截屏失败：\(error.localizedDescription, privacy: .public)")
                Alerts.show(title: "截屏失败", message: error.localizedDescription)
            }
        }
    }

    /// 直接抓取并返回结果（不显示 overlay），用于 CLI / 重复上次区域静默截图等。
    func captureSilently(display id: UInt32?, pixelRect: CGRect?) async throws -> CaptureResult {
        let displays = try await capturer.captureAllDisplays(showsCursor: settings.settings.capture.showsCursor)
        let frozen = displays.first { $0.info.id == id } ?? displays.first { $0.screen == NSScreen.main } ?? displays[0]
        let bounds = CGRect(origin: .zero, size: frozen.info.pixelSize)
        let rect = PixelMath.integral(pixelRect ?? bounds, clampedTo: bounds)
        guard rect.width >= 1, rect.height >= 1, let image = frozen.image.cropping(to: rect) else {
            throw CaptureError.failed("区域无效")
        }
        var result = CaptureResult(image: image, original: image, pixelRect: rect, display: frozen.info)
        result.appName = NSWorkspace.shared.frontmostApplication?.localizedName ?? ""
        return result
    }

    func cancel() {
        session?.cancel()
    }

    private func finish(_ action: CaptureOutputAction, _ result: CaptureResult?) {
        session?.close()
        session = nil
        attachments = []
        let appName = previousApp?.localizedName ?? ""
        if action != .save {
            previousApp?.activate()
        }
        previousApp = nil
        guard var result else { return }
        result.appName = appName
        if let onResult {
            onResult(action, result)
        } else {
            switch action {
            case .copy: ImageOutput.copy(result.image)
            case .save: ImageOutput.saveWithPanel(result.image)
            case .pin, .cancel: break
            }
        }
    }
}
