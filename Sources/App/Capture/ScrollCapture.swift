import AppKit
import ApplicationServices
import KKCore

/// 滚动截图。手动采样无需辅助功能权限；自动滚动需要辅助功能权限：把光标移到区域中心并发出滚轮事件，
/// 只在区域下仍是开始时那个窗口时继续。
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
    private var autoTask: Task<Void, Never>?
    private lazy var autoButton = NSButton(title: "自动滚动", target: self, action: #selector(toggleAuto))
    private lazy var finishButton = NSButton(title: "完成并复制", target: self, action: #selector(finish))
    private var exportTask: Task<CGImage?, Error>?
    var fileDestination: ((Int, Int, String) -> URL?)?
    var onFile: ((URL, CGImage?, DisplayInfo, Int, Int) -> Void)?
    private var target: WindowSnapshot?
    /// 区域中心，CG 全局坐标（左上原点，point）。自动滚动时光标放在这里。
    private var targetPoint = CGPoint.zero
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
        targetPoint = CGPoint(x: info.frame.minX + region.midX / info.scale,
                              y: primary - info.frame.maxY + region.midY / info.scale)
        target = WindowList.window(at: targetPoint, in: WindowList.onScreenWindows())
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
        message.stringValue = (axis == .down ? "向下" : "向右") + "滚动约 1/3 屏，再点「接下一屏」，或直接点「自动滚动」"
        view.addSubview(message)
        finishButton.title = stitcher.needsFileExport ? "保存并复制 PNG" : "完成并复制"
        let buttons = NSStackView(views: [
            NSButton(title: "取消", target: self, action: #selector(cancel)),
            autoButton,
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

    /// 把光标移到区域中心，再从系统输入层发出滚轮事件，由窗口服务器派发给光标下的窗口，
    /// 与真实滚轮完全一致（不要求目标 App 在前台，Chrome 等浏览器也能收到）。
    private func postScroll(vertical: Bool, points: Int32, lineUnits: Bool) -> Bool {
        CGWarpMouseCursorPosition(targetPoint)
        CGAssociateMouseAndMouseCursorPosition(1)
        let amount: Int32 = lineUnits ? -max(1, points / 40) : -points
        guard let event = CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .hidSystemState),
                                  units: lineUnits ? .line : .pixel, wheelCount: 2,
                                  wheel1: vertical ? amount : 0, wheel2: vertical ? 0 : amount, wheel3: 0) else { return false }
        event.location = targetPoint
        event.flags = []
        if !lineUnits { event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1) }
        event.post(tap: .cghidEventTap)
        return true
    }

    private func targetStillUnderRegion() -> Bool {
        guard let target, let hit = WindowList.window(at: targetPoint, in: WindowList.onScreenWindows()) else { return false }
        return hit.windowID == target.windowID && hit.pid == target.pid
    }

    private func stopAuto() {
        autoTask?.cancel()
        autoTask = nil
        awaitingFrame = false
        finishAfterFrame = false
        autoButton.title = "自动滚动"
    }

    @objc private func toggleAuto() {
        if autoTask != nil {
            stopAuto()
            message.stringValue = "已停止自动滚动，保留 \(stitcher.count) 屏，可手动接图"
            return
        }
        guard !busy, !awaitingFrame, let display, target != nil else { message.stringValue = "请手动滚动并接下一屏"; return }
        guard AXIsProcessTrusted() else { message.stringValue = "自动滚动需要辅助功能权限，仍可手动接图"; return }
        autoButton.title = "停止滚动"
        let vertical = stitcher.axis == .down
        let extent = vertical ? region.height : region.width
        let points = Int32(max(12, extent / display.scale * 0.32))
        autoTask = Task { @MainActor in
            defer { if !Task.isCancelled { stopAuto() } }
            // 先用像素滚动；第一步画面不动时换成按行滚动再试一次（个别应用只认按行的滚轮）
            var lineUnits = false
            var firstStep = true
            while !Task.isCancelled && active {
                guard targetStillUnderRegion(), NSScreen.screens.contains(where: { $0.displayInfo == display }) else {
                    message.stringValue = "区域下的窗口已变化，自动滚动停止"
                    return
                }
                guard postScroll(vertical: vertical, points: points, lineUnits: lineUnits) else {
                    message.stringValue = "无法生成滚轮事件，请手动滚动后接下一屏"
                    return
                }
                awaitingFrame = true
                try? await Task.sleep(nanoseconds: 620_000_000)
                guard !Task.isCancelled else { return }
                let count = stitcher.count
                await sample(automatic: true)
                if count < stitcher.count {
                    firstStep = false
                    try? await Task.sleep(nanoseconds: 180_000_000)
                    continue
                }
                if firstStep && !lineUnits && !Task.isCancelled {
                    lineUnits = true
                    message.stringValue = "画面没动，换一种滚动方式重试…"
                    continue
                }
                return
            }
        }
    }

    @objc func append() {
        guard autoTask == nil, !busy, !awaitingFrame, let panel else { return }
        awaitingFrame = true
        Task { @MainActor in
            guard self.panel === panel else { return }
            await sample()
        }
    }

    private func sample(automatic: Bool = false) async {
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
            if automatic, !targetStillUnderRegion() {
                message.stringValue = "区域下的窗口已变化，自动滚动停止"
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
                message.stringValue = automatic && failure == .unchanged
                    ? "画面未变化，可能已到底或窗口不响应自动滚动" : error.localizedDescription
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
        stopAuto()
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
        stopAuto()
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
