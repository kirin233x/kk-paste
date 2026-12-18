import AppKit
import UniformTypeIdentifiers
import KKCore

/// 应用的总协调者：持有各个子系统，并把 AppAction 注册到 ActionRouter。
@MainActor
final class AppController {
    let settings = SettingsModel()
    let hotkeyStatus = HotkeyStatusModel()
    let router = ActionRouter()
    lazy var output = OutputController(settings: settings)
    lazy var preview = QuickAccess(app: self)
    private let scroll = ScrollCapture()
    lazy var capture = CaptureCoordinator(settings: settings)
    lazy var history = HistoryController(limit: settings.settings.history.limit)
    lazy var pins = PinManager(settings: settings, output: output)
    lazy var recording = RecordingController(settings: settings)
    private var ipcServer: IPCServer?
    private lazy var cliHandler = CLICommandHandler(app: self)
    private var hotCorners: HotCornerMonitor?
    private var housekeeping: Housekeeping?
    /// 前台应用在忽略列表中时暂停全局快捷键。
    private var hotkeysIgnoredForApp = false

    private var hotkeyCenter: HotkeyCenter?
    /// 当前生效的全局快捷键（菜单打开期间由菜单栏控制器代为识别）。
    var activeHotkeyBindings: [KeyCombo: AppAction] { hotkeyCenter?.activeBindings ?? [:] }
    private var statusItem: StatusItemController?
    private var settingsWindow: SettingsWindowController?
    private var onboardingWindow: OnboardingWindowController?
    private var hotkeysSuspended = false
    private var delayTimer: Timer?
    /// 录屏中替换菜单栏菜单。
    var statusMenuOverride: (() -> [NSMenuItem])?

    func start() {
        ThemeApplier.apply(settings.settings.theme)
        configureCapture()
        configurePins()
        configureRecording()
        registerActions()
        startIPC()
        housekeeping = Housekeeping(settings: settings, history: history, pinHistory: pins.history)
        housekeeping?.start()
        hotCorners = HotCornerMonitor(settings: settings.settings.advanced) { [weak self] action in
            self?.router.perform(action)
        }
        hotCorners?.apply(settings.settings.advanced)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(frontAppChanged),
                                                          name: NSWorkspace.didActivateApplicationNotification, object: nil)

        hotkeyCenter = HotkeyCenter { [weak self] action in
            self?.router.perform(action)
        }
        applyHotkeys()

        settings.onChange = { [weak self] old, new in
            self?.settingsDidChange(from: old, to: new)
        }

        NotificationCenter.default.addObserver(self, selector: #selector(recordingDidBegin),
                                               name: .kkShortcutRecordingDidBegin, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(recordingDidEnd),
                                               name: .kkShortcutRecordingDidEnd, object: nil)

        statusItem = StatusItemController(app: self)

        if let error = settings.loadError {
            Alerts.show(title: "设置文件已损坏", message: "已恢复为默认设置。\(error)")
        }
        if !settings.settings.hasCompletedOnboarding || !Permissions.requiredPermissionsGranted {
            showOnboarding()
        }
    }

    func stop() {
        hotkeyCenter?.unregisterAll()
        housekeeping?.stop()
        stopIPC()
    }

    // MARK: - 截图

    private func configureCapture() {
        capture.beforeCapture = { [weak self] in self?.preview.hide() }
        capture.configureSession = { [weak self] session in
            guard let self else { return [] }
            let features = SessionFeatures(session: session, history: self.history, capturer: self.capture.capturer,
                                           settings: self.settings.settings.capture)
            let annotation = CaptureAnnotation(session: session, settings: self.settings)
            var outs = AnnotationToolbar.Outputs()
            outs.copy = { [weak self, weak session] in
                if NSEvent.modifierFlags.contains(.option), let result = session?.makeResult() {
                    let ok = self?.output.copy(result.image) == true
                    session?.showHint(ok ? "已复制，可继续标注" : "未能写入剪贴板")
                } else { session?.perform(.copy) }
            }
            outs.save = { [weak session] in session?.perform(.save) }
            outs.project = { [weak session] in
                guard let session, let result = session.makeResult() else { NSSound.beep(); return }
                session.cancel()
                DispatchQueue.main.async {
                    ShotProjectIO.save(result.original, document: result.annotations ?? AnnotationDocument())
                }
            }
            outs.pin = { [weak session] in session?.perform(.pin) }
            outs.cancel = { [weak session] in session?.cancel() }
            outs.ocr = { [weak session] in session?.perform(.ocr) }
            outs.share = { [weak self, weak session] view in
                guard let self, let session, let result = session.makeResult() else { NSSound.beep(); return }
                // 截图界面层级高于菜单，分享菜单会被盖住：先记下按钮位置并退出截图界面，再弹出分享菜单
                var anchor = NSEvent.mouseLocation
                if let window = view.window {
                    let r = window.convertToScreen(view.convert(view.bounds, to: nil))
                    anchor = NSPoint(x: r.midX, y: r.minY)
                }
                self.history.add(result)
                session.cancel()
                DispatchQueue.main.async { self.output.share(result.image, from: nil, at: anchor) }
            }
            let purpose = self.capture.purpose
            if purpose == .scrollDown || purpose == .scrollRight {
                // 首屏必须是未处理的原图。选择时仅显示基础操作，防止拼接时丢掉打码。
                session.toolbarFactory = { [weak session] in
                    guard let session else { return CaptureToolbar(frame: .zero) }
                    return CaptureToolbar.basic(target: session, scrolling: true)
                }
            } else {
                annotation.outputs = outs
                annotation.attach()
                if self.capture.isWhiteboard { annotation.selectTool(.pen) }
            }
            if purpose == .colorPicker {
                session.mouseInterceptor = { [weak session] kind, _, _, _ in
                    guard let session else { return false }
                    if kind == .down {
                        guard let text = session.copyColor() else { return true }
                        session.cancel()
                        if !text.isEmpty { Toast.show("已复制颜色 \(text)") }
                    }
                    return kind != .moved
                }
                DispatchQueue.main.async { [weak session] in session?.showHint("单击复制光标处颜色，Esc 退出") }
            } else if purpose == .scrollDown || purpose == .scrollRight {
                DispatchQueue.main.async { [weak session] in
                    session?.showHint("只框选滚动内容，避开固定栏，按回车开始。请在拼完后标注")
                }
            } else if purpose == .record {
                DispatchQueue.main.async { [weak session] in session?.showHint("选择录制区域后按回车开始录制") }
            } else if purpose == .ocr {
                DispatchQueue.main.async { [weak session] in session?.showHint("选择区域后按回车识别文字") }
            }
            // 自定义命令的截图模式快捷键
            let commands = self.settings.settings.output.customCommands.filter { $0.hotkey != nil }
            if !commands.isEmpty {
                let previous = session.extraKeyHandler
                session.extraKeyHandler = { [weak self, weak session] event in
                    if previous?(event) == true { return true }
                    let combo = KeyCombo(event: event)
                    guard let self, let session, let cmd = commands.first(where: { $0.hotkey == combo }) else { return false }
                    guard let result = session.makeResult() else { NSSound.beep(); return true }
                    session.cancel()
                    self.output.run(cmd, image: result.image)
                    return true
                }
            }
            session.commandHandler = { [weak session] command, isRepeat in
                if annotation.handle(command) { return true }
                if purpose == .record, command == .confirm || command == .copy {
                    guard let session, let result = session.makeResult() else { NSSound.beep(); return true }
                    session.cancel()
                    self.recording.begin(display: result.display, pixelRect: result.pixelRect)
                    return true
                }
                let wantsOCR = command == .ocr || (purpose == .ocr && (command == .confirm || command == .copy))
                if wantsOCR {
                    guard let session, let result = session.makeResult() else { NSSound.beep(); return true }
                    session.cancel()
                    RecognitionRunner.ocr(result.image)
                    return true
                }
                return features.handle(command, isRepeat: isRepeat)
            }
            return [features, annotation]
        }
        capture.onResult = { [weak self] action, result in
            guard let self else { return }
            let purpose = self.capture.purpose
            if action == .copy && (purpose == .scrollDown || purpose == .scrollRight) {
                self.scroll.begin(result, axis: purpose == .scrollDown ? .down : .right)
            } else {
                self.handleCaptureResult(action, result)
            }
        }
        scroll.fileDestination = { [weak self] width, height, name in
            self?.output.scrollDestination(width: width, height: height, appName: name)
        }
        scroll.onFile = { [weak self] url, thumbnail, display, width, height in
            let copied = PNGTransfer.copy(url)
            Toast.show(copied ? "已保存并复制完整 PNG · \(width) × \(height)" : "已保存，复制失败：\(url.path)")
            guard let self, self.settings.settings.output.showPreview, let thumbnail else { return }
            let result = CaptureResult(image: thumbnail, original: thumbnail, pixelRect: .zero, display: display)
            self.preview.show(result, file: url, dimensions: "\(width) × \(height) px")
        }
        scroll.onFinish = { [weak self] result in
            self?.handleCaptureResult(.copy, result)
        }
    }

    private func startIPC() {
        let server = IPCServer { [weak self] command, reply in
            guard let self else { reply(.failure("kkpaste 正在退出")); return }
            self.cliHandler.handle(command, reply: reply)
        }
        do {
            try server.start()
            ipcServer = server
        } catch {
            Log.app.error("IPC 启动失败：\(error.localizedDescription, privacy: .public)")
        }
    }

    func stopIPC() {
        ipcServer?.stop()
        ipcServer = nil
    }

    @objc private func frontAppChanged() {
        let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        let ignore = settings.settings.advanced.ignoredBundleIDs.contains(id)
        guard ignore != hotkeysIgnoredForApp else { return }
        hotkeysIgnoredForApp = ignore
        if ignore {
            hotkeyCenter?.unregisterAll()
            Log.hotkey.info("前台应用 \(id, privacy: .public) 在忽略列表中，暂停全局快捷键")
        } else {
            applyHotkeys()
        }
    }

    private func configureRecording() {
        recording.onStatus = { [weak self] status in
            guard let self else { return }
            if let status {
                self.statusItem?.setRecordingIcon(elapsed: status.elapsed, paused: status.paused)
                self.statusMenuOverride = { [weak self] in self?.recordingMenu() ?? [] }
            } else {
                self.statusItem?.setIdleIcon()
                self.statusMenuOverride = nil
            }
        }
        recording.onFinished = { [weak self] url, timeline in
            guard let self else { return }
            VideoPreviewWindowController.show(url: url, settings: self.settings, timeline: timeline)
        }
    }

    private func recordingMenu() -> [NSMenuItem] {
        let paused = recording.isPaused
        return [
            ClosureMenuItem("停止录制并预览") { [weak self] in self?.recording.stop() },
            ClosureMenuItem(paused ? "继续录制" : "暂停录制") { [weak self] in self?.recording.togglePause() },
            .separator(),
            ClosureMenuItem("放弃本次录制") { [weak self] in self?.recording.discard() },
        ]
    }

    private func convertVideoToGIF() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie]
        panel.allowsMultipleSelection = false
        panel.message = "选择要转换为 GIF 的视频"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        VideoPreviewWindowController.show(url: url, settings: settings)
    }

    private func configurePins() {
        pins.ocr = { image in RecognitionRunner.ocr(image) }
        pins.annotate = { [weak self] pin in
            guard let self else { return }
            let annotation = pin.annotation ?? PinAnnotation(pin: pin, settings: self.settings)
            pin.annotation = annotation
            var outs = AnnotationToolbar.Outputs()
            outs.project = { [weak pin] in
                if let pin { ShotProjectIO.save(pin: pin) }
            }
            outs.copy = { [weak self, weak pin] in
                guard let self, let img = pin?.renderedImage() else { return }
                Toast.show(self.output.copy(img) ? "已复制" : "未能写入剪贴板")
            }
            outs.save = { [weak self, weak pin] in
                guard let self, let img = pin?.renderedImage() else { return }
                self.output.saveWithPanel(img, appName: "")
            }
            outs.share = { [weak self, weak pin] view in
                guard let self, let img = pin?.renderedImage() else { return }
                self.output.share(img, from: view)
            }
            outs.cancel = { [weak annotation] in annotation?.exit() }
            annotation.outputs = outs
            annotation.toggle()
        }
    }

    @discardableResult
    func handleCaptureResult(_ action: CaptureOutputAction, _ input: CaptureResult) -> Bool {
        var result = input
        if action != .pin, settings.settings.output.applyLayout, !NSEvent.modifierFlags.contains(.shift),
           let preset = settings.settings.output.layoutPreset {
            let size = CGSize(width: input.image.width, height: input.image.height)
            if let layout = PhotoLayout([size], options: preset),
               let image = LayoutRenderer.render(layout, images: [input.image], options: preset) {
                result.image = image
            } else { Toast.show("超出画布上限，本次使用原图") }
        }
        history.add(result)
        output.autoSaveIfNeeded(result.image, appName: result.appName)
        switch action {
        case .copy:
            let copied = output.copy(result.image, appName: result.appName)
            if settings.settings.output.showPreview { preview.show(result) }
            if !copied { Toast.show("未能复制截图，请从截图历史重试") }
            return copied
        case .save: output.saveWithPanel(result.image, appName: result.appName)
        case .pin: pins.pin(result: result)
        case .cancel: return false
        }
        return true
    }

    /// ⇧F1：直接截取上一次的区域并复制。
    private func captureLastRegion() {
        guard let last = history.entries.first else {
            Toast.show("还没有截图历史，先进行一次截图")
            capture.start(.interactive)
            return
        }
        guard Permissions.ensureScreenRecording() else { return }
        Task { @MainActor in
            do {
                let result = try await capture.captureSilently(display: last.displayID, pixelRect: last.pixelRect)
                guard handleCaptureResult(.copy, result) else { return }
                Toast.show("已截取上一次的区域（\(Int(result.pixelRect.width))×\(Int(result.pixelRect.height))）")
            } catch {
                Alerts.show(title: "截屏失败", message: error.localizedDescription)
            }
        }
    }

    private func captureDelayed() {
        delayTimer?.invalidate()
        var remaining = max(1, settings.settings.capture.delaySeconds)
        Toast.show("\(remaining) 秒后截图", duration: 1.2)
        delayTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                remaining -= 1
                if remaining <= 0 {
                    timer.invalidate()
                    Toast.hide()
                    // 等提示窗口消失后再抓屏
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self?.capture.start(.interactive) }
                } else {
                    Toast.show("\(remaining)", duration: 1.2)
                }
            }
        }
    }

    private func captureIsolatedWindow() {
        guard !capture.isActive, Permissions.ensureScreenRecording() else { return }
        guard let target = WindowList.frontmostAppWindow() else { Toast.show("没有找到当前活动窗口"); return }
        Task { @MainActor in
            do {
                let result = try await capture.capturer.isolatedWindow(target)
                handleCaptureResult(.copy, result)
            } catch { Alerts.show(title: "窗口截图失败", message: error.localizedDescription) }
        }
    }

    private func captureActiveWindow() {
        guard let w = WindowList.frontmostAppWindow() else {
            Toast.show("没有找到当前活动窗口")
            return
        }
        capture.start(.globalRect(w.frame))
    }

    private func startScroll(_ purpose: CaptureCoordinator.Purpose) {
        if scroll.active { scroll.append() } else { capture.start(.interactive, purpose: purpose) }
    }

    private func captureFixedSize() {
        guard let (w, h) = SizePrompt.ask(presets: settings.settings.capture.sizePresets, addPreset: { [weak self] p in
            self?.settings.update { if !$0.capture.sizePresets.contains(p) { $0.capture.sizePresets.append(p) } }
        }) else { return }
        capture.start(.size(width: w, height: h))
    }

    // MARK: - 动作注册

    private func registerActions() {
        let r = router
        r.register(.openSettings) { [weak self] in self?.showSettings() }
        r.register(.showOnboarding) { [weak self] in self?.showOnboarding() }
        r.register(.captureScreen) { [weak self] in self?.capture.start(.interactive) }
        r.register(.captureFullScreen) { [weak self] in self?.capture.start(.fullScreen) }
        r.register(.captureLastRegion) { [weak self] in self?.captureLastRegion() }
        r.register(.captureDelayed) { [weak self] in self?.captureDelayed() }
        r.register(.captureIsolatedWindow) { [weak self] in self?.captureIsolatedWindow() }
        r.register(.captureActiveWindow) { [weak self] in self?.captureActiveWindow() }
        r.register(.scrollDown) { [weak self] in self?.startScroll(.scrollDown) }
        r.register(.scrollRight) { [weak self] in self?.startScroll(.scrollRight) }
        r.register(.captureFixedSize) { [weak self] in self?.captureFixedSize() }

        r.register(.recordToggle) { [weak self] in
            guard let self else { return }
            if self.recording.isRecording { self.recording.stop() } else { self.capture.start(.interactive, purpose: .record) }
        }
        r.register(.recordPauseResume) { [weak self] in
            guard let self else { return }
            if self.recording.isRecording { self.recording.togglePause() } else { Toast.show("当前没有正在进行的录制") }
        }
        r.register(.toggleHotCorners) { [weak self] in
            guard let self else { return }
            self.settings.update { $0.advanced.hotCornersEnabled.toggle() }
            let on = self.settings.settings.advanced.hotCornersEnabled
            Toast.show(on ? (self.settings.settings.advanced.hotCorners.isEmpty ? "触发角已启用（尚未设置任何角落，请在设置 → 高级中设置）" : "触发角已启用") : "触发角已关闭")
        }
        r.register(.convertVideoToGIF) { [weak self] in self?.convertVideoToGIF() }
        r.register(.captureAndOCR) { [weak self] in self?.capture.start(.interactive, purpose: .ocr) }
        r.register(.colorPicker) { [weak self] in self?.capture.start(.interactive, purpose: .colorPicker) }
        r.register(.ocrClipboardImage) {
            guard let image = Recognizer.clipboardImage() else {
                Alerts.show(title: "剪贴板中没有图片", message: "请先复制一张图片（或图片文件），再执行文字识别。")
                return
            }
            RecognitionRunner.ocr(image)
        }
        r.register(.decodeBarcodeInClipboard) {
            guard let image = Recognizer.clipboardImage() else {
                Alerts.show(title: "剪贴板中没有图片", message: "请先复制一张包含二维码或条形码的图片。")
                return
            }
            RecognitionRunner.barcodes(image)
        }
        r.register(.whiteboard) { [weak self] in
            self?.capture.startWhiteboard(transparent: false)
        }
        r.register(.transparentWhiteboard) { [weak self] in
            self?.capture.startWhiteboard(transparent: true)
        }
        r.register(.pinClipboard) { [weak self] in self?.pins.pinClipboard() }
        r.register(.togglePinsVisibility) { [weak self] in self?.pins.toggleAllVisibility() }
        r.register(.disablePinPassthrough) { [weak self] in self?.pins.disablePassthroughForAll() }
        r.register(.closeAllPins) { [weak self] in self?.pins.closeAll() }
        r.register(.restoreClosedPin) { [weak self] in self?.pins.restoreLastClosed() }
        r.register(.nextPinGroup) { [weak self] in self?.pins.cycleGroup(1) }
        r.register(.previousPinGroup) { [weak self] in self?.pins.cycleGroup(-1) }

        let copyActions: [AppAction] = [.copyHistory1, .copyHistory2, .copyHistory3]
        let pinActions: [AppAction] = [.pinHistory1, .pinHistory2, .pinHistory3]
        for (i, a) in copyActions.enumerated() {
            r.register(a) { [weak self] in self?.history.copy(at: i) }
        }
        for (i, a) in pinActions.enumerated() {
            r.register(a) { [weak self] in self?.pinHistory(at: i) }
        }
        r.register(.annotateLastCapture) { [weak self] in
            guard let self, let image = self.history.image(at: 0) else { Toast.show("暂无截图历史"); return }
            self.preview.hide()
            self.pins.edit(image, document: nil)
        }
        r.register(.quickSaveLastCapture) { [weak self] in
            guard let self, let img = self.history.image(at: 0) else {
                Toast.show("没有截图历史")
                return
            }
            self.output.quickSave(img)
        }
        hotkeyStatus.handled = r.handledActions
    }

    func pinHistory(at index: Int) {
        guard let entry = history.entries[safe: index], let img = history.image(at: index) else {
            Toast.show("没有第 \(index + 1) 张截图历史")
            return
        }
        let scale = entry.displayScale
        let pointSize = CGSize(width: CGFloat(img.width) / scale, height: CGFloat(img.height) / scale)
        pins.pin(.image(img, pointSize: pointSize))
    }

    // MARK: - 快捷键

    private func applyHotkeys() {
        guard let center = hotkeyCenter, !hotkeysSuspended, !hotkeysIgnoredForApp else { return }
        let handled = router.handledActions
        let bindings = settings.settings.hotkeys.resolved().filter { handled.contains($0.key) }
        let failures = center.update(bindings: bindings)
        hotkeyStatus.handled = handled
        hotkeyStatus.failures = failures
        for (action, status) in failures {
            Log.hotkey.error("注册快捷键失败 \(action.rawValue, privacy: .public): \(status)")
        }
    }

    @objc private func recordingDidBegin() {
        hotkeysSuspended = true
        hotkeyCenter?.unregisterAll()
    }

    @objc private func recordingDidEnd() {
        hotkeysSuspended = false
        applyHotkeys()
    }

    private func settingsDidChange(from old: AppSettings, to new: AppSettings) {
        if !new.output.showPreview && old.output.showPreview { preview.hide() }
        if old.theme != new.theme { ThemeApplier.apply(new.theme) }
        if old.hotkeys != new.hotkeys { applyHotkeys() }
        if old.advanced != new.advanced {
            hotCorners?.apply(new.advanced)
            statusItem?.applyClickBehavior()
            if old.advanced.ignoredBundleIDs != new.advanced.ignoredBundleIDs { frontAppChanged() }
        }
        if old.history.limit != new.history.limit { history.setLimit(new.history.limit) }
        if old.history.pinHistoryLimit != new.history.pinHistoryLimit { pins.history.setLimit(new.history.pinHistoryLimit) }
        if old.history.retentionDays != new.history.retentionDays { housekeeping?.run() }
        if old.pin.joinAllSpaces != new.pin.joinAllSpaces {
            pins.pins.forEach { $0.applyCollectionBehavior(joinAllSpaces: new.pin.joinAllSpaces) }
        }
        if old.pin.showShadow != new.pin.showShadow {
            pins.pins.forEach { $0.hasShadow = new.pin.showShadow }
        }
    }

    // MARK: - 窗口

    func showSettings() {
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(settings: settings, hotkeyStatus: hotkeyStatus)
        }
        settingsWindow?.present()
    }

    func showOnboarding() {
        if onboardingWindow == nil {
            onboardingWindow = OnboardingWindowController { [weak self] in
                self?.settings.update { $0.hasCompletedOnboarding = true }
                self?.onboardingWindow?.close()
            }
        }
        onboardingWindow?.present()
    }
}

/// 指定尺寸输入（px / pt）。
@MainActor
enum SizePrompt {
    static func ask(presets: [String], addPreset: (String) -> Void) -> (CGFloat, CGFloat)? {
        let field = NSComboBox(frame: NSRect(x: 0, y: 28, width: 200, height: 24))
        field.addItems(withObjectValues: presets)
        field.stringValue = presets.first ?? "800x600"
        let unit = NSSegmentedControl(labels: ["px", "pt"], trackingMode: .selectOne, target: nil, action: nil)
        unit.frame = NSRect(x: 0, y: 0, width: 100, height: 24)
        unit.selectedSegment = 0
        let save = NSButton(checkboxWithTitle: "加入预设", target: nil, action: nil)
        save.frame = NSRect(x: 110, y: 0, width: 100, height: 24)
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 56))
        container.addSubview(field)
        container.addSubview(unit)
        container.addSubview(save)
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "指定尺寸截图"
        alert.informativeText = "输入宽 × 高，例如 1280x720。选区会以鼠标位置为中心，之后仍可调整。"
        alert.accessoryView = container
        alert.addButton(withTitle: "开始")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let text = field.stringValue.lowercased().replacingOccurrences(of: " ", with: "")
        let parts = text.split(whereSeparator: { $0 == "x" || $0 == "×" || $0 == "*" })
        guard parts.count == 2, let w = Double(parts[0]), let h = Double(parts[1]), w >= 1, h >= 1 else {
            Toast.show("无法识别的尺寸：\(field.stringValue)")
            return nil
        }
        if save.state == .on { addPreset("\(Int(w))x\(Int(h))") }
        let scale = unit.selectedSegment == 1
            ? (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?.backingScaleFactor ?? 2
            : 1
        return (CGFloat(w) * scale, CGFloat(h) * scale)
    }
}
