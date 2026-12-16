import AppKit
import KKCore

/// 为截图会话接入 M2 功能：窗口 / 元素检测、历史回溯（, .）、刷新（F5，长按持续刷新）。
@MainActor
final class SessionFeatures {
    private weak var session: CaptureSession?
    private let history: HistoryController
    private let capturer: ScreenCapturer
    private let showsCursor: Bool
    private var detection: DetectionController?

    /// 历史回溯位置：-1 为当前实时画面，0 为最新一条历史。
    private var historyIndex = -1
    /// 进入回溯前的实时画面，用于回到 -1。
    private var liveImages: [Int: CGImage] = [:]
    private var liveSelection: (display: Int, rect: CGRect)?
    private var refreshing = false

    init(session: CaptureSession, history: HistoryController, capturer: ScreenCapturer, settings: CaptureSettings) {
        self.session = session
        self.history = history
        self.capturer = capturer
        showsCursor = settings.showsCursor
        let detection = DetectionController(session: session, mode: settings.defaultDetectionMode)
        detection.attach()
        self.detection = detection
    }

    /// 返回 true 表示命令已处理。
    func handle(_ command: OverlayCommand, isRepeat: Bool) -> Bool {
        switch command {
        case .cycleDetectionMode:
            detection?.cycleMode()
            return true
        case .previousHistory:
            navigateHistory(by: 1)
            return true
        case .nextHistory:
            navigateHistory(by: -1)
            return true
        case .refresh:
            refresh()
            return true
        default:
            return false
        }
    }

    // MARK: 历史回溯

    private func navigateHistory(by delta: Int) {
        guard let session else { return }
        let target = historyIndex + delta
        guard target >= -1, target < history.entries.count else {
            NSSound.beep()
            session.showHint(target < -1 ? "已是当前画面" : "没有更早的截图历史")
            return
        }
        if historyIndex == -1 {
            liveImages = Dictionary(uniqueKeysWithValues: session.displays.enumerated().map { ($0.offset, $0.element.image) })
            if let d = session.activeDisplay, let r = session.editor?.rect { liveSelection = (d, r) } else { liveSelection = nil }
        }
        // 先恢复所有屏幕的实时画面
        for (i, img) in liveImages { session.replaceImage(img, display: i) }
        historyIndex = target
        if target == -1 {
            if let sel = liveSelection {
                session.select(display: sel.display, pixelRect: sel.rect)
            } else {
                session.perform(.escape)
            }
            session.showHint("当前画面")
            return
        }
        guard let entry = history.entries[safe: target], let original = history.image(at: target, original: true) else { return }
        let displayIndex = session.displays.firstIndex { $0.info.id == entry.displayID }
            ?? session.displays.firstIndex { $0.info.frame.size == entry.displayFrame.size }
            ?? session.cursorLocation?.display ?? 0
        guard let base = liveImages[displayIndex] else { return }
        let bounds = CGRect(x: 0, y: 0, width: base.width, height: base.height)
        let rect = PixelMath.integral(CGRect(origin: entry.pixelRect.origin,
                                             size: CGSize(width: original.width, height: original.height)), clampedTo: bounds)
        guard let composed = Self.compose(base: base, overlay: original, at: rect) else { return }
        session.restore(image: composed, display: displayIndex, pixelRect: rect)
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        session.showHint("历史 \(target + 1)/\(history.entries.count) · \(f.string(from: entry.date))")
    }

    /// 把 overlay 画到 base 的像素矩形（左上原点）上。
    static func compose(base: CGImage, overlay: CGImage, at rect: CGRect) -> CGImage? {
        guard let ctx = ImageEffects.makeContext(width: base.width, height: base.height) else { return nil }
        let h = CGFloat(base.height)
        ctx.draw(base, in: CGRect(x: 0, y: 0, width: base.width, height: base.height))
        ctx.draw(overlay, in: CGRect(x: rect.minX, y: h - rect.maxY, width: rect.width, height: rect.height))
        return ctx.makeImage()
    }

    // MARK: 刷新

    /// 重新抓取屏幕（排除本 App 的 overlay），保留选区与标注。长按 F5 时按键重复事件会持续触发。
    private func refresh() {
        guard let session, !refreshing else { return }
        refreshing = true
        let infos = session.displays.map(\.info)
        let cursor = showsCursor
        Task { @MainActor in
            defer { refreshing = false }
            for (i, info) in infos.enumerated() {
                do {
                    let image = try await capturer.capture(display: info, showsCursor: cursor, excludingOwnWindows: true)
                    session.replaceImage(image, display: i)
                } catch {
                    session.showHint("刷新失败：\(error.localizedDescription)")
                    return
                }
            }
            historyIndex = -1
            liveImages = [:]
        }
    }
}
