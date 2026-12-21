import AppKit
import ApplicationServices
import KKCore

/// 滚动截图（手动）：用户自己滚动页面，每滚一段点「接下一屏」采样并拼接，不需要辅助功能权限。
/// 自动滚动已移除：合成滚轮事件在不同应用里的滚动距离和方向不可控，实测会导致拼接失败、来回滚动。
@MainActor
final class ScrollCapture: NSObject {
    private let capturer = ScreenCapturer()
    private var panel: NSPanel?
    private let message = NSTextField(labelWithString: "")
    private var stitcher = ScrollStitcher(axis: .down)
    private var display: DisplayInfo?
    private var region = CGRect.zero
    private var appName = ""
    private var busy = false
    private var awaitingFrame = false
    private var finishAfterFrame = false
    private lazy var finishButton = NSButton(title: "完成并复制", target: self, action: #selector(finish))
    private var exportTask: Task<CGImage?, Error>?
    var fileDestination: ((Int, Int, String) -> URL?)?
    var onFile: ((URL, CGImage?, DisplayInfo, Int, Int) -> Void)?
    /// 滚动截图期间一直显示的区域边框（本 App 窗口在采样时被排除，不会拼进长图）。
    private var border: RegionBorderWindow?
    var onFinish: ((CaptureResult) -> Void)?
    var active: Bool { panel != nil }

    func begin(_ result: CaptureResult, axis: ScrollStitcher.Axis) {
        guard !active else { return }
        stitcher = ScrollStitcher(axis: axis)
        do { try stitcher.append(result.original) }
        catch { Toast.show(error.localizedDescription); return }
        display = result.display
        region = result.pixelRect
        appName = result.appName
        let info = result.display
        let primary = NSScreen.screens.first?.frame.height ?? 0
        // 区域的 AppKit 全局坐标
        let regionRect = CGRect(x: info.frame.minX + region.minX / info.scale,
                                y: info.frame.maxY - region.maxY / info.scale,
                                width: region.width / info.scale, height: region.height / info.scale)
        let b = RegionBorderWindow(rect: regionRect, color: .controlAccentColor)
        b.orderFrontRegardless()
        border = b
        let frame = NSScreen.screens.first { $0.displayID == result.display.id }?.visibleFrame ?? result.display.frame
        let rect = FloatingPanelLayout.rect(size: NSSize(width: 440, height: 86), avoiding: regionRect, in: frame)
        let p = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .floating
        p.hidesOnDeactivate = false
        p.isMovableByWindowBackground = true
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.fullScreenAuxiliary, .canJoinAllSpaces]
        let view = NSVisualEffectView(frame: NSRect(origin: .zero, size: rect.size))
        view.material = .popover
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = 14
        p.isOpaque = false
        p.backgroundColor = .clear
        message.frame = NSRect(x: 10, y: 50, width: 420, height: 22)
        message.alignment = .center
        message.font = .systemFont(ofSize: 13, weight: .medium)
        message.stringValue = (axis == .down ? "向下" : "向右") + "滚动约 1/3 屏（保留重叠部分），再点「接下一屏」"
        view.addSubview(message)
        finishButton.title = stitcher.needsFileExport ? "保存并复制 PNG" : "完成并复制"
        let buttons = NSStackView(views: [
            NSButton(title: "取消", target: self, action: #selector(cancel)),
            NSButton(title: "接下一屏", target: self, action: #selector(append)),
            finishButton
        ])
        buttons.spacing = 12
        buttons.setFrameSize(buttons.fittingSize)
        view.addSubview(buttons)
        buttons.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            buttons.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            buttons.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12)
        ])
        p.contentView = view
        panel = p
        p.orderFrontRegardless()
    }

    private func resetPending() {
        awaitingFrame = false
        finishAfterFrame = false
    }

    @objc func append() {
        guard !busy, !awaitingFrame, let panel else { return }
        awaitingFrame = true
        Task { @MainActor in
            guard self.panel === panel else { return }
            await sample()
        }
    }

    private func sample() async {
        guard let panel, let display, !busy else { return }
        busy = true
        message.stringValue = "正在匹配…"
        var matched = false
        defer {
            if self.panel === panel {
                busy = false
                awaitingFrame = false
                let requested = finishAfterFrame
                finishAfterFrame = false
                if requested && matched { finish() }
            }
        }
        // 惯性滚动、懒加载或滚动条浮现时，等待页面稳定再采一次，不重复发送滚轮事件。
        for attempt in 0...1 {
            guard self.panel === panel, !Task.isCancelled else { return }
            guard NSScreen.screens.contains(where: { $0.displayInfo == display }) else {
                message.stringValue = "显示器已变化，请完成或取消"
                return
            }
            do {
                let next = try await captureNext(display, current: stitcher)
                guard self.panel === panel, !Task.isCancelled else { return }
                stitcher = next
                matched = true
                let mode = next.needsFileExport ? "完成后保存原尺寸 PNG" : "可继续滚动"
                finishButton.title = next.needsFileExport ? "保存并复制 PNG" : "完成并复制"
                message.stringValue = "已拼接 \(next.count) 屏 · \(next.length) px，\(mode)"
                return
            } catch {
                guard self.panel === panel, !Task.isCancelled else { return }
                let failure = error as? ScrollStitcher.Failure
                if attempt == 0, failure == .mismatch || failure == .unchanged {
                    message.stringValue = "等待页面停稳后重试…"
                    try? await Task.sleep(nanoseconds: 320_000_000)
                    continue
                }
                matched = failure == .unchanged
                message.stringValue = failure == .unchanged
                    ? "画面没有变化：请先滚动一段再点「接下一屏」" : error.localizedDescription
                return
            }
        }
    }

    private func captureNext(_ display: DisplayInfo, current: ScrollStitcher) async throws -> ScrollStitcher {
        let rect = region
        let full = try await capturer.capture(display: display, showsCursor: false, excludingOwnWindows: true)
        try Task.checkCancellation()
        guard let crop = full.cropping(to: rect) else { throw ScrollStitcher.Failure.size }
        return try await Task.detached(priority: .userInitiated) {
            var next = current
            try next.append(crop)
            return next
        }.value
    }

    @objc private func cancel() {
        resetPending()
        exportTask?.cancel()
        exportTask = nil
        panel?.orderOut(nil)
        panel = nil
        border?.orderOut(nil)
        border = nil
        busy = false
        stitcher = ScrollStitcher(axis: .down)
    }

    @objc private func finish() {
        // 先等已经发出的滚轮或手动接图完成，防止丢掉最后一屏或吞掉完成按钮。
        if awaitingFrame {
            finishAfterFrame = true
            message.stringValue = "正在确认最后一屏…"
            return
        }
        resetPending()
        guard let panel, let display, !busy else { return }
        busy = true
        let current = stitcher
        if current.needsFileExport {
            let w = current.outputWidth, h = current.outputHeight
            guard let url = fileDestination?(w, h, appName) else {
                busy = false
                message.stringValue = "已保留全部 \(current.count) 屏，可继续滚动或重新保存"
                return
            }
            message.stringValue = "正在保存原尺寸 PNG · \(w) × \(h) px…"
            let job = Task.detached(priority: .userInitiated) { () throws -> CGImage? in
                try current.exportPNG(to: url)
                return try? current.render(preview: true)
            }
            exportTask = job
            Task { @MainActor in
                do {
                    let thumbnail = try await job.value
                    guard self.panel === panel else { return }
                    cancel()
                    onFile?(url, thumbnail, display, w, h)
                } catch {
                    guard self.panel === panel else { return }
                    busy = false
                    exportTask = nil
                    message.stringValue = "保存失败，已保留截图，可重新保存"
                    Alerts.show(title: "无法导出长图", message: error.localizedDescription)
                }
            }
            return
        }
        message.stringValue = "正在生成长图…"
        Task { @MainActor in
            do {
                let image = try await Task.detached(priority: .userInitiated) { try current.render() }.value
                guard self.panel === panel else { return }
                cancel()
                var result = CaptureResult(image: image, original: image, pixelRect: region, display: display)
                result.appName = appName
                onFinish?(result)
            } catch {
                if self.panel === panel { busy = false; message.stringValue = error.localizedDescription }
            }
        }
    }
}
