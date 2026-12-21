import AVFoundation
import AppKit
import KKCore
import ScreenCaptureKit

/// 录屏流程：选择目标 → 倒计时 → 录制（控制条、菜单栏计时）→ 停止后打开预览。
@MainActor
final class RecordingController {
    private let settings: SettingsModel
    private var recorder: ScreenRecorder?
    private var countdown: CountdownWindow?
    private var border: RegionBorderWindow?
    private var controlBar: RecordingControlBar?
    private var timer: Timer?
    private(set) var isPaused = false
    private var starting = false
    /// 菜单栏状态更新：nil 表示恢复普通图标。
    var onStatus: ((elapsed: TimeInterval, paused: Bool)?) -> Void = { _ in }
    var onFinished: ((URL, StudioTimeline) -> Void)?

    init(settings: SettingsModel) {
        self.settings = settings
    }

    var isRecording: Bool { recorder != nil || starting }

    // MARK: 开始

    /// 录制显示器的一块区域（像素选区，来自截图 overlay 的选择）。
    func begin(display: DisplayInfo, pixelRect: CGRect) {
        let rect = CGRect(x: pixelRect.minX / display.scale, y: pixelRect.minY / display.scale,
                          width: pixelRect.width / display.scale, height: pixelRect.height / display.scale)
        let full = rect.size == display.frame.size
        // 边框窗口使用 AppKit 坐标
        let appKitRect = CGRect(x: display.frame.minX + rect.minX, y: display.frame.maxY - rect.maxY,
                                width: rect.width, height: rect.height)
        begin(target: .display(id: display.id, rect: full ? nil : rect), highlight: full ? nil : appKitRect,
              screenFrame: display.frame)
    }

    /// 录制鼠标所在的整个显示器。
    func beginFullScreen() {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        begin(target: .display(id: screen.displayID, rect: nil), highlight: nil, screenFrame: screen.frame)
    }

    /// 录制当前最前面的窗口（本 App 之外）。
    func beginFrontWindow() {
        guard Permissions.ensureScreenRecording() else { return }
        let front = NSWorkspace.shared.frontmostApplication
        let pid = (front?.processIdentifier == ProcessInfo.processInfo.processIdentifier) ? nil : front?.processIdentifier
        Task { @MainActor in
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
                let candidates = content.windows.filter {
                    $0.isOnScreen && $0.windowLayer == 0 && $0.frame.width > 40 && $0.frame.height > 40
                        && $0.owningApplication?.processID != ProcessInfo.processInfo.processIdentifier
                }
                // SCShareableContent 的窗口按前后顺序排列
                guard let window = candidates.first(where: { pid == nil || $0.owningApplication?.processID == pid }) ?? candidates.first else {
                    Alerts.show(title: "没有可录制的窗口", message: "没有找到当前桌面上的普通窗口。")
                    return
                }
                let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
                let f = window.frame
                let appKit = CGRect(x: f.minX, y: primaryHeight - f.maxY, width: f.width, height: f.height)
                let screen = NSScreen.screens.first { $0.frame.intersects(appKit) } ?? NSScreen.main
                begin(target: .window(id: window.windowID), highlight: appKit, screenFrame: screen?.frame ?? appKit)
            } catch {
                Alerts.show(title: "无法开始录制", message: error.localizedDescription)
            }
        }
    }

    private func begin(target: RecordTarget, highlight: CGRect?, screenFrame: CGRect) {
        guard !isRecording else { return }
        guard Permissions.ensureScreenRecording() else { return }
        starting = true
        let rs = settings.settings.recording
        Task { @MainActor in
            var mic = rs.captureMicrophone
            if mic {
                if #unavailable(macOS 15.0) {
                    Alerts.show(title: "无法录制麦克风", message: "录制麦克风需要 macOS 15 或更高版本，本次录制不包含麦克风声音。")
                    mic = false
                } else if !(await Self.requestMicrophone()) {
                    Alerts.show(title: "没有麦克风权限",
                                message: "请在「系统设置 → 隐私与安全性 → 麦克风」中允许 kkpaste。本次录制不包含麦克风声音。")
                    mic = false
                }
            }
            if let highlight {
                let b = RegionBorderWindow(rect: highlight)
                b.orderFrontRegardless()
                border = b
            }
            if rs.countdownSeconds > 0 {
                let ok = await runCountdown(seconds: rs.countdownSeconds, on: highlight ?? screenFrame)
                guard ok else { finishUI(); starting = false; return }
            }
            let recorder = ScreenRecorder()
            recorder.onError = { [weak self] error in self?.abort(error) }
            do {
                let url = try nextVideoURL(rs)
                try await recorder.start(target: target, settings: rs, to: url, microphone: mic)
            } catch {
                starting = false
                finishUI()
                Alerts.show(title: "录屏失败", message: error.localizedDescription)
                return
            }
            self.recorder = recorder
            starting = false
            isPaused = false
            showControlBar(near: highlight ?? screenFrame, screenFrame: screenFrame)
            timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            tick()
        }
    }

    private static func requestMicrophone() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    private func nextVideoURL(_ rs: RecordingSettings) throws -> URL {
        let dir = rs.resolvedSaveDirectory
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            throw RecordingError.failed("无法创建保存目录 \(dir.path)：\(error.localizedDescription)")
        }
        let template = FileNameTemplate("kkpaste 录屏 {yyyy}-{MM}-{dd} {HH}.{mm}.{ss}")
        return template.uniqueURL(in: dir, ext: "mp4", context: .init())
    }

    private func runCountdown(seconds: Int, on rect: CGRect) async -> Bool {
        let w = CountdownWindow(center: CGPoint(x: rect.midX, y: rect.midY))
        countdown = w
        w.orderFrontRegardless()
        for n in stride(from: seconds, through: 1, by: -1) {
            guard countdown != nil else { return false }
            w.show(n)
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        guard countdown != nil else { return false }
        w.orderOut(nil)
        countdown = nil
        return true
    }

    // MARK: 控制

    func togglePause() {
        guard let recorder else { return }
        isPaused.toggle()
        isPaused ? recorder.pause() : recorder.resume()
        controlBar?.setPaused(isPaused)
        tick()
    }

    /// 开始 / 停止切换（F2）。
    func stop() {
        if countdown != nil {
            countdown?.orderOut(nil)
            countdown = nil
            return
        }
        guard let recorder else { return }
        self.recorder = nil
        finishUI()
        Task { @MainActor in
            do {
                let url = try await recorder.stop()
                onFinished?(url, recorder.timeline)
            } catch {
                Alerts.show(title: "录屏失败", message: error.localizedDescription)
            }
        }
    }

    func discard() {
        guard let recorder else { stop(); return }
        self.recorder = nil
        finishUI()
        Task { await recorder.cancel() }
        Toast.show("已放弃本次录制")
    }

    private func abort(_ error: Error) {
        guard let recorder else { return }
        self.recorder = nil
        finishUI()
        Task { @MainActor in
            // 尽量保存已录制的部分
            if let url = try? await recorder.stop() {
                Alerts.show(title: "录制意外中止", message: "\(error.localizedDescription)\n已保存中止前录制的内容。")
                onFinished?(url, recorder.timeline)
            } else {
                Alerts.show(title: "录制意外中止", message: error.localizedDescription)
            }
        }
    }

    private func tick() {
        guard let recorder else { return }
        let e = recorder.elapsed()
        onStatus((e, isPaused))
        controlBar?.setElapsed(e)
    }

    private func finishUI() {
        timer?.invalidate()
        timer = nil
        countdown?.orderOut(nil)
        countdown = nil
        border?.orderOut(nil)
        border = nil
        controlBar?.orderOut(nil)
        controlBar = nil
        onStatus(nil)
    }

    private func showControlBar(near rect: CGRect, screenFrame: CGRect) {
        let bar = RecordingControlBar(controller: self)
        let size = bar.frame.size
        var origin = CGPoint(x: rect.midX - size.width / 2, y: rect.minY - size.height - 8)
        if origin.y < screenFrame.minY + 4 { origin.y = rect.minY + 8 }
        origin.x = min(max(origin.x, screenFrame.minX + 4), screenFrame.maxX - size.width - 4)
        bar.setFrameOrigin(origin)
        bar.orderFrontRegardless()
        controlBar = bar
    }
}

// MARK: - 窗口（全部属于本 App，录制时被 SCContentFilter 排除）

final class CountdownWindow: NSPanel {
    private let label = NSTextField(labelWithString: "")

    init(center: CGPoint) {
        let size: CGFloat = 160
        super.init(contentRect: NSRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        level = .screenSaver
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let bg = NSView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        bg.wantsLayer = true
        bg.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.6).cgColor
        bg.layer?.cornerRadius = size / 2
        label.font = .monospacedDigitSystemFont(ofSize: 88, weight: .bold)
        label.textColor = .white
        label.alignment = .center
        label.frame = NSRect(x: 0, y: (size - 110) / 2, width: size, height: 110)
        bg.addSubview(label)
        contentView = bg
    }

    func show(_ n: Int) { label.stringValue = "\(n)" }
}

final class RegionBorderWindow: NSPanel {
    /// rect 为 AppKit 全局坐标（point）。边框画在区域外侧，不遮挡区域内容。
    init(rect: CGRect, color: NSColor = .systemRed) {
        let inset: CGFloat = 3
        super.init(contentRect: rect.insetBy(dx: -inset, dy: -inset),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let v = NSView(frame: NSRect(origin: .zero, size: frame.size))
        v.wantsLayer = true
        v.layer?.borderColor = color.cgColor
        v.layer?.borderWidth = 2
        v.layer?.cornerRadius = 2
        contentView = v
    }
}

final class RecordingControlBar: NSPanel {
    private weak var controller: RecordingController?
    private let timeLabel = NSTextField(labelWithString: "00:00")
    private var pauseButton: NSButton!

    init(controller: RecordingController) {
        self.controller = controller
        super.init(contentRect: NSRect(x: 0, y: 0, width: 230, height: 40),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .statusBar
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let effect = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 230, height: 40))
        effect.material = .hudWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 10
        effect.layer?.masksToBounds = true

        let dot = NSImageView(image: NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: nil)!)
        dot.contentTintColor = .systemRed
        timeLabel.font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
        pauseButton = Self.button("pause.fill", "暂停 / 继续（⇧F2）", self, #selector(pauseTapped))
        let stop = Self.button("stop.fill", "停止并预览（F2）", self, #selector(stopTapped))
        let discard = Self.button("trash", "放弃本次录制", self, #selector(discardTapped))
        let stack = NSStackView(views: [dot, timeLabel, NSView(), pauseButton, stop, discard])
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 12, bottom: 6, right: 10)
        stack.frame = effect.bounds
        stack.autoresizingMask = [.width, .height]
        effect.addSubview(stack)
        contentView = effect
    }

    private static func button(_ symbol: String, _ tip: String, _ target: AnyObject, _ action: Selector) -> NSButton {
        let b = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tip)!, target: target, action: action)
        b.bezelStyle = .texturedRounded
        b.isBordered = false
        b.toolTip = tip
        return b
    }

    override var canBecomeKey: Bool { false }

    func setElapsed(_ t: TimeInterval) {
        let s = Int(t)
        timeLabel.stringValue = String(format: "%02d:%02d", s / 60, s % 60)
    }

    func setPaused(_ paused: Bool) {
        pauseButton.image = NSImage(systemSymbolName: paused ? "play.fill" : "pause.fill", accessibilityDescription: nil)
    }

    @objc private func pauseTapped() { MainActor.assumeIsolated { controller?.togglePause() } }
    @objc private func stopTapped() { MainActor.assumeIsolated { controller?.stop() } }
    @objc private func discardTapped() { MainActor.assumeIsolated { controller?.discard() } }
}
