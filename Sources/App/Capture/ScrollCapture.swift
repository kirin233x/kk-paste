import AppKit
import ApplicationServices
import KKCore

/// 手动采样无需辅助功能权限。自动采样仅向用户选择的前台窗口投递滚轮事件。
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
    private var autoTask: Task<Void, Never>?
    private lazy var autoButton = NSButton(title: "自动滚动", target: self, action: #selector(toggleAuto))
    private var target: WindowSnapshot?
    private var targetPoint = CGPoint.zero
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
        let frame = NSScreen.screens.first { $0.displayID == result.display.id }?.visibleFrame ?? result.display.frame
        let rect = NSRect(x: frame.midX - 220, y: frame.minY + 24, width: 440, height: 86)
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
        message.stringValue = (axis == .down ? "向下" : "向右") + "滚动半屏，停稳后点「接下一屏」或再次按快捷键"
        view.addSubview(message)
        let buttons = NSStackView(views: [
            NSButton(title: "取消", target: self, action: #selector(cancel)),
            autoButton,
            NSButton(title: "接下一屏", target: self, action: #selector(append)),
            NSButton(title: "完成并复制", target: self, action: #selector(finish))
        ])
        buttons.spacing = 12
        buttons.setFrameSize(buttons.fittingSize)
        buttons.setFrameOrigin(NSPoint(x: (rect.width - buttons.frame.width) / 2, y: 12))
        view.addSubview(buttons)
        p.contentView = view
        panel = p
        p.orderFrontRegardless()
    }

    private func stopAuto() {
        autoTask?.cancel()
        autoTask = nil
        autoButton.title = "自动滚动"
    }

    @objc private func toggleAuto() {
        if autoTask != nil { stopAuto(); return }
        guard !busy, let display, let target else { message.stringValue = "请手动滚动并接下一屏"; return }
        guard AXIsProcessTrusted() else { message.stringValue = "自动滚动需要辅助功能权限，仍可手动接图"; return }
        autoButton.title = "停止滚动"
        let vertical = stitcher.axis == .down
        let extent = vertical ? region.height : region.width
        let step = -Int32(max(12, extent / display.scale * 0.42))
        autoTask = Task { @MainActor in
            defer { if !Task.isCancelled { stopAuto() } }
            while !Task.isCancelled && active {
                guard let hit = WindowList.window(at: targetPoint, in: WindowList.onScreenWindows()),
                      hit.windowID == target.windowID, hit.pid == target.pid, hit.frame == target.frame,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid,
                      NSScreen.screens.contains(where: { $0.displayInfo == display }),
                      let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                          wheel1: vertical ? step : 0, wheel2: vertical ? 0 : step, wheel3: 0) else {
                    message.stringValue = "目标窗口已变化，自动滚动停止"
                    return
                }
                event.location = targetPoint
                event.flags = []
                event.postToPid(target.pid)
                try? await Task.sleep(nanoseconds: 620_000_000)
                guard !Task.isCancelled, NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid else { return }
                let count = stitcher.count
                await sample()
                guard count < stitcher.count else { return }
                try? await Task.sleep(nanoseconds: 180_000_000)
            }
        }
    }

    @objc func append() {
        guard autoTask == nil, !busy else { return }
        Task { @MainActor in await sample() }
    }

    private func sample() async {
        guard let panel, let display, !busy else { return }
        guard NSScreen.screens.contains(where: { $0.displayInfo == display }) else {
            message.stringValue = "显示器已变化，请完成或取消"
            return
        }
        busy = true
        message.stringValue = "正在匹配…"
        let current = stitcher
        defer { if self.panel === panel { busy = false } }
        do {
            let full = try await capturer.capture(display: display, showsCursor: false, excludingOwnWindows: true)
            guard self.panel === panel else { return }
            guard let crop = full.cropping(to: region) else { throw ScrollStitcher.Failure.size }
            let next = try await Task.detached(priority: .userInitiated) {
                var next = current
                try next.append(crop)
                return next
            }.value
            guard self.panel === panel, !Task.isCancelled else { return }
            stitcher = next
            message.stringValue = "已拼接 \(next.count) 屏 · \(next.length) px，可继续滚动"
        } catch {
            if self.panel === panel { message.stringValue = error.localizedDescription }
        }
    }

    @objc private func cancel() {
        stopAuto()
        panel?.orderOut(nil)
        panel = nil
        busy = false
        stitcher = ScrollStitcher(axis: .down)
    }

    @objc private func finish() {
        stopAuto()
        guard let panel, let display, !busy else { return }
        busy = true
        message.stringValue = "正在生成长图…"
        let current = stitcher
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
