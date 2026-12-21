import AppKit
import KKCore

/// 一次截图会话的结果。
struct CaptureResult {
    /// 最终输出图（含标注、圆角等）。
    var image: CGImage
    /// 选区内的原始图（不含标注）。
    var original: CGImage
    /// 选区（所在显示器的像素坐标）。
    var pixelRect: CGRect
    var display: DisplayInfo
    var date = Date()
    /// 截图时的前台应用名（文件名模板 {app}）。
    var appName = ""
    var annotations: AnnotationDocument?
}

enum CaptureOutputAction {
    case copy
    case save
    case pin
    case cancel
}

/// 截图会话：冻结画面 → 选区交互 → 输出。
/// 每块屏幕一个 OverlayWindow；选区只能位于一块屏幕内（保证像素准确，不跨缩放比）。
@MainActor
final class CaptureSession: NSObject, OverlayKeyHandling {
    enum Phase: Equatable {
        case choosing
        case creating(anchor: CGPoint, moved: Bool)
        case adjusting(handle: SelectionHandle, original: CGRect, start: CGPoint)
        case selected
    }

    private(set) var displays: [FrozenDisplay]
    private var windows: [OverlayWindow] = []
    private var views: [OverlayView] = []
    private let settings: CaptureSettings
    private let keymap: ModeKeymap<OverlayCommand>
    let space: CoordinateSpace

    private(set) var phase: Phase = .choosing
    private(set) var activeDisplay: Int?
    private(set) var editor: SelectionEditor?
    /// 比例锁定：settings.aspectPresets 中的序号，nil 为不锁定。
    private var aspectIndex: Int?
    private var aspectLock: CGFloat? {
        aspectIndex.flatMap { settings.aspectPresets.indices.contains($0) ? AspectRatioPreset.parse(settings.aspectPresets[$0]) : nil }
    }
    private var cursor: (display: Int, point: CGPoint)?
    private var colorFormat: ColorFormat
    private var shiftTapCandidate = false
    private var hint: String?
    private var hintTimer: Timer?

    /// 会话结束回调（输出动作、结果）。结果为 nil 表示取消。
    var onFinish: ((CaptureOutputAction, CaptureResult?) -> Void)?
    /// 颜色格式变化时保存到设置。
    var onColorFormatChange: ((ColorFormat) -> Void)?

    /// 检测器（M2）：给出光标下的候选矩形（显示器本地 point）。
    var detector: ((Int, CGPoint) -> CGRect?)?
    private var detectedRect: CGRect?

    private var toolbar: CaptureToolbar?

    init(displays: [FrozenDisplay], settings: CaptureSettings) {
        self.displays = displays
        self.settings = settings
        keymap = settings.overlayKeymap
        colorFormat = settings.colorFormat
        space = CoordinateSpace(displays: displays.map(\.info))
        super.init()
    }

    // MARK: - 生命周期

    func show(initialSelection: (display: Int, pixelRect: CGRect)? = nil) {
        for (index, frozen) in displays.enumerated() {
            let window = OverlayWindow(screen: frozen.screen)
            let view = OverlayView(frame: NSRect(origin: .zero, size: frozen.info.frame.size),
                                   displayIndex: index, scale: frozen.info.scale)
            view.session = self
            view.setImage(frozen.image)
            window.contentView = view
            window.keyHandler = self
            windows.append(window)
            views.append(view)
        }
        let mouse = NSEvent.mouseLocation
        let mouseDisplay = displays.firstIndex { $0.info.frame.contains(mouse) } ?? 0
        for (i, w) in windows.enumerated() where i != mouseDisplay { w.orderFrontRegardless() }
        NSApp.activate()
        windows[mouseDisplay].makeKeyAndOrderFront(nil)
        windows[mouseDisplay].makeFirstResponder(views[mouseDisplay])

        let local = space.localPoint(fromAppKit: mouse, in: displays[mouseDisplay].info)
        cursor = (mouseDisplay, local)

        if let initial = initialSelection, displays.indices.contains(initial.display) {
            select(display: initial.display, pixelRect: initial.pixelRect)
        } else {
            updateDetection()
        }
        NSCursor.crosshair.set()
        refreshAll()
    }

    /// 重新把键盘焦点交给鼠标所在屏幕的截图窗口（例如从菜单栏菜单里触发截图、菜单关闭之后）。
    func refocus() {
        guard !windows.isEmpty else { return }
        let mouse = NSEvent.mouseLocation
        let i = activeDisplay ?? windows.firstIndex { $0.frame.contains(mouse) } ?? 0
        NSApp.activate()
        windows[i].makeKeyAndOrderFront(nil)
        windows[i].makeFirstResponder(views[i])
    }

    func close() {
        hintTimer?.invalidate()
        for w in windows {
            w.keyHandler = nil
            w.orderOut(nil)
            w.contentView = nil
            w.close()
        }
        windows.removeAll()
        views.removeAll()
        toolbar = nil
        // 释放冻结画面占用的内存
        displays.removeAll()
        NSCursor.arrow.set()
    }

    private func finish(_ action: CaptureOutputAction) {
        let result = action == .cancel ? nil : makeResult()
        if action != .cancel && result == nil {
            NSSound.beep()
            return
        }
        onFinish?(action, result)
    }

    func cancel() { finish(.cancel) }

    func makeResult() -> CaptureResult? {
        guard let index = activeDisplay, let rect = editor?.rect, rect.width >= 1, rect.height >= 1 else { return nil }
        let frozen = displays[index]
        guard let original = frozen.image.cropping(to: rect) else { return nil }
        var image = resultRenderer?(index, rect) ?? original
        if settings.cornerRadius > 0, let rounded = ImageEffects.roundCorners(image, radius: settings.cornerRadius) {
            image = rounded
        }
        return CaptureResult(image: image, original: original, pixelRect: rect, display: frozen.info,
                             annotations: resultDocument?(index, rect))
    }

    // MARK: - 选区

    func select(display index: Int, pixelRect: CGRect) {
        let frozen = displays[index]
        var ed = SelectionEditor(bounds: CGRect(origin: .zero, size: frozen.info.pixelSize))
        ed.set(pixelRect)
        guard ed.hasSelection else { return }
        activeDisplay = index
        editor = ed
        phase = .selected
        refreshAll()
    }

    /// 选区被清除（右键重新选择）时通知标注层。
    var onSelectionCleared: (() -> Void)?

    private func clearSelection() {
        toolbarUserOrigin = nil
        onSelectionCleared?()
        editor = nil
        activeDisplay = nil
        phase = .choosing
        updateDetection()
        refreshAll()
    }

    private func pixelGrid(_ p: CGPoint, display: Int) -> CGPoint {
        let info = displays[display].info
        return PixelMath.gridPoint(fromLocal: p, scale: info.scale, pixelSize: info.pixelSize)
    }

    private func pixel(_ p: CGPoint, display: Int) -> CGPoint {
        let info = displays[display].info
        return PixelMath.pixel(fromLocal: p, scale: info.scale, pixelSize: info.pixelSize)
    }

    // MARK: - 鼠标

    enum MouseKind { case down, dragged, up, moved }
    /// 鼠标拦截（标注层优先处理），返回 true 表示已处理。
    var mouseInterceptor: ((MouseKind, CGPoint, Int, NSEvent) -> Bool)?
    /// 输出图渲染（含标注），参数为显示器索引与像素选区。
    var resultDocument: ((Int, CGRect) -> AnnotationDocument?)?
    var resultRenderer: ((Int, CGRect) -> CGImage?)?
    /// 冻结画面被替换（F5 刷新、历史回溯）。
    var onImageReplaced: ((Int, CGImage) -> Void)?

    func mouseMoved(_ p: CGPoint, display: Int, event: NSEvent) {
        if mouseInterceptor?(.moved, p, display, event) == true {
            cursor = (display, p)
            refresh(display)
            return
        }
        cursor = (display, p)
        if phase == .choosing {
            updateDetection()
        }
        updateCursorShape(p, display: display)
        refresh(display)
    }

    func mouseDown(_ p: CGPoint, display: Int, event: NSEvent) {
        shiftTapCandidate = false
        // 先记录光标位置：拦截器（取色、标注）可能依赖它
        cursor = (display, p)
        if mouseInterceptor?(.down, p, display, event) == true { return }
        let grid = pixelGrid(p, display: display)
        switch phase {
        case .choosing:
            let info = displays[display].info
            var ed = SelectionEditor(bounds: CGRect(origin: .zero, size: info.pixelSize))
            ed.aspectRatio = aspectLock
            editor = ed
            activeDisplay = display
            phase = .creating(anchor: grid, moved: false)
        case .selected:
            guard display == activeDisplay, var ed = editor, let rect = ed.rect else { return }
            if event.clickCount == 2, rect.contains(pixel(p, display: display)) {
                perform(.confirm)
                return
            }
            let tolerance = 6 * displays[display].info.scale
            if let handle = SelectionEditor.hitTest(rect: rect, point: grid, tolerance: tolerance) {
                phase = .adjusting(handle: handle, original: rect, start: grid)
                if handle == .move { NSCursor.closedHand.set() }
            } else {
                // 选区外点击：快速扩展到该点，之后继续拖动即调整对应边
                ed.extend(toInclude: grid)
                editor = ed
                if let newRect = ed.rect,
                   let handle = SelectionEditor.hitTest(rect: newRect, point: grid, tolerance: tolerance), handle != .move {
                    phase = .adjusting(handle: handle, original: newRect, start: grid)
                }
            }
        case .creating, .adjusting:
            break
        }
        refreshAll()
    }

    func mouseDragged(_ p: CGPoint, display: Int, event: NSEvent) {
        if mouseInterceptor?(.dragged, p, display, event) == true { return }
        guard display == activeDisplay || activeDisplay == nil else {
            // 拖出当前屏幕：按当前屏幕坐标继续（会被限制在边界内）
            dragOutside(p, from: display, event: event)
            return
        }
        cursor = (display, p)
        let grid = pixelGrid(p, display: display)
        let square = event.modifierFlags.contains(.shift)
        switch phase {
        case .creating(let anchor, let moved):
            let dist = hypot(grid.x - anchor.x, grid.y - anchor.y)
            if moved || dist >= 3 * displays[display].info.scale {
                editor?.create(from: anchor, to: grid, square: square)
                phase = .creating(anchor: anchor, moved: true)
            }
        case .adjusting(let handle, let original, let start):
            editor?.resize(original: original, handle: handle,
                           delta: CGVector(dx: grid.x - start.x, dy: grid.y - start.y))
        default:
            break
        }
        refresh(display)
    }

    private func dragOutside(_ p: CGPoint, from display: Int, event: NSEvent) {
        guard let active = activeDisplay else { return }
        let global = space.appKitPoint(fromLocal: p, in: displays[display].info)
        let local = space.localPoint(fromAppKit: global, in: displays[active].info)
        mouseDragged(local, display: active, event: event)
    }

    func mouseUp(_ p: CGPoint, display: Int, event: NSEvent) {
        if mouseInterceptor?(.up, p, display, event) == true { return }
        switch phase {
        case .creating(_, let moved):
            if moved, editor?.hasSelection == true {
                phase = .selected
            } else {
                // 单击：选中检测到的窗口 / 元素；没有检测结果时选中整块屏幕
                let info = displays[display].info
                let rectPx: CGRect
                if let detected = detectedRect {
                    rectPx = PixelMath.pixelRect(fromLocal: detected, scale: info.scale)
                } else {
                    rectPx = CGRect(origin: .zero, size: info.pixelSize)
                }
                select(display: display, pixelRect: rectPx)
            }
        case .adjusting:
            phase = .selected
        default:
            break
        }
        updateCursorShape(p, display: display)
        refreshAll()
    }

    /// 右键：有选区时回到重新选择，没有选区时退出。
    func rightMouseDown(_ p: CGPoint, display: Int, event: NSEvent) {
        if phase == .selected || editor != nil {
            clearSelection()
        } else {
            finish(.cancel)
        }
    }

    func scrollWheel(_ p: CGPoint, display: Int, event: NSEvent) {
        scrollHandler?(event)
    }

    /// 滚轮处理（M2 父子元素切换）。
    var scrollHandler: ((NSEvent) -> Void)?

    /// 返回自定义光标（标注工具激活时为十字）。
    var cursorOverride: ((CGPoint, Int) -> NSCursor?)?

    private func updateCursorShape(_ p: CGPoint, display: Int) {
        if let c = cursorOverride?(p, display) {
            c.set()
            return
        }
        guard phase == .selected, display == activeDisplay, let rect = editor?.rect else {
            if case .adjusting(.move, _, _) = phase { return }
            NSCursor.crosshair.set()
            return
        }
        let tolerance = 6 * displays[display].info.scale
        switch SelectionEditor.hitTest(rect: rect, point: pixelGrid(p, display: display), tolerance: tolerance) {
        case .left, .right: NSCursor.resizeLeftRight.set()
        case .top, .bottom: NSCursor.resizeUpDown.set()
        case .move: NSCursor.openHand.set()
        default: NSCursor.crosshair.set()
        }
    }

    // MARK: - 检测

    func updateDetection() {
        guard phase == .choosing, let cursor, let detector else {
            detectedRect = nil
            return
        }
        detectedRect = detector(cursor.display, cursor.point)
    }

    func setDetectedRect(_ rect: CGRect?) {
        detectedRect = rect
        refreshAll()
    }

    // MARK: - 键盘

    func overlayKeyDown(_ event: NSEvent) -> Bool {
        shiftTapCandidate = false
        let combo = KeyCombo(event: event)
        if let extra = extraKeyHandler, extra(event) { return true }
        if combo.modifiers == .shift, let command = keymap.command(for: KeyCombo(keyCode: combo.keyCode)),
           command == .confirm, keymap.command(for: combo) == nil {
            perform(.confirm, isRepeat: event.isARepeat)
            return true
        }
        guard let command = keymap.command(for: combo) else { return false }
        perform(command, isRepeat: event.isARepeat)
        return true
    }

    func overlayKeyUp(_ event: NSEvent) {
        keyUpHandler?(event)
    }

    /// 额外的按键处理（标注模式文本输入等），返回 true 表示已处理。
    var extraKeyHandler: ((NSEvent) -> Bool)?
    var keyUpHandler: ((NSEvent) -> Void)?
    /// 未在本类中实现的命令（历史、刷新、贴图等）交给外部。
    var commandHandler: ((OverlayCommand, Bool) -> Bool)?

    func overlayFlagsChanged(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .shift {
            shiftTapCandidate = true
        } else if flags.isEmpty, shiftTapCandidate {
            shiftTapCandidate = false
            if magnifierVisible {
                colorFormat = colorFormat.next
                onColorFormatChange?(colorFormat)
                refreshAll()
            }
        } else {
            shiftTapCandidate = false
        }
    }

    func perform(_ command: OverlayCommand, isRepeat: Bool = false) {
        if let handler = commandHandler, handler(command, isRepeat) { return }
        switch command {
        case .moveCursorLeft: moveCursor(.left)
        case .moveCursorRight: moveCursor(.right)
        case .moveCursorUp: moveCursor(.up)
        case .moveCursorDown: moveCursor(.down)
        case .expandLeft: editSelection { $0.expand(.left) }
        case .expandRight: editSelection { $0.expand(.right) }
        case .expandUp: editSelection { $0.expand(.up) }
        case .expandDown: editSelection { $0.expand(.down) }
        case .shrinkLeft: editSelection { $0.shrink(.left) }
        case .shrinkRight: editSelection { $0.shrink(.right) }
        case .shrinkUp: editSelection { $0.shrink(.up) }
        case .shrinkDown: editSelection { $0.shrink(.down) }
        case .moveLeft: editSelection { $0.nudge(.left) }
        case .moveRight: editSelection { $0.nudge(.right) }
        case .moveUp: editSelection { $0.nudge(.up) }
        case .moveDown: editSelection { $0.nudge(.down) }
        case .copyColor: copyColor()
        case .cycleAspectRatio: cycleAspectRatio()
        case .confirm, .copy: finish(.copy)
        case .save: finish(.save)
        case .pin: finish(.pin)
        case .escape:
            // 一次 Esc 直接退出截图（有选区时也一样）
            finish(.cancel)
        case .cycleDetectionMode, .previousHistory, .nextHistory, .refresh, .undo, .redo, .ocr:
            NSSound.beep()
        }
    }

    private func cycleAspectRatio() {
        let presets = settings.aspectPresets
        aspectIndex = AspectRatioPreset.next(after: aspectIndex, count: presets.count)
        let ratio = aspectLock
        if var ed = editor {
            ed.aspectRatio = ratio
            if phase == .selected, let ratio, let r = ed.rect {
                ed.setSize(width: r.width, height: (r.width / ratio).rounded())
            }
            editor = ed
        }
        showHint(ratio == nil ? "比例：不锁定" : "比例锁定：\(presets[aspectIndex!])")
    }

    private func editSelection(_ body: (inout SelectionEditor) -> Void) {
        guard phase == .selected, var ed = editor else { return }
        body(&ed)
        editor = ed
        refreshAll()
    }

    private func moveCursor(_ dir: Direction) {
        guard let cursor else { return }
        let info = displays[cursor.display].info
        let step = 1 / info.scale
        var p = cursor.point
        p.x += dir.vector.dx * step
        p.y += dir.vector.dy * step
        p.x = min(max(p.x, 0), info.frame.width - step)
        p.y = min(max(p.y, 0), info.frame.height - step)
        let global = space.appKitPoint(fromLocal: p, in: info)
        CGWarpMouseCursorPosition(space.cgPoint(fromAppKit: global))
        CGAssociateMouseAndMouseCursorPosition(1)
        self.cursor = (cursor.display, p)
        if phase == .choosing { updateDetection() }
        refreshAll()
    }

    @discardableResult
    func copyColor() -> String? {
        guard let cursor, let color = PixelSampler.color(in: displays[cursor.display].image,
                                                         at: pixel(cursor.point, display: cursor.display)) else { return nil }
        let text = colorFormat.string(for: color)
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(text, forType: .string) else {
            showHint("未能写入剪贴板")
            return nil
        }
        showHint("已复制 \(text)")
        return text
    }

    func showHint(_ text: String) {
        hint = text
        hintTimer?.invalidate()
        hintTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.hint = nil
                self?.refreshAll()
            }
        }
        refreshAll()
    }

    // MARK: - 绘制

    private var magnifierVisible: Bool {
        guard settings.magnifier.enabled, cursor != nil else { return false }
        switch phase {
        case .choosing, .creating: return true
        case .adjusting(let handle, _, _): return handle != .move
        case .selected: return false
        }
    }

    func refreshAll() {
        for i in views.indices { refresh(i) }
    }

    func refresh(_ index: Int) {
        guard views.indices.contains(index) else { return }
        let info = displays[index].info
        var model = ChromeView.Model()
        model.dimOpacity = settings.dimOpacity
        model.hint = (cursor?.display == index) ? hint : nil
        if index == activeDisplay, let rect = editor?.rect, rect.width > 0, rect.height > 0 {
            let local = PixelMath.localRect(fromPixel: rect, scale: info.scale)
            model.selection = local
            model.cornerRadius = settings.cornerRadius / info.scale
            model.showHandles = phase == .selected || { if case .adjusting = phase { return true }; return false }()
            model.sizeLabel = "\(Int(rect.width)) × \(Int(rect.height))  (\(Int(rect.minX)), \(Int(rect.minY)))"
        } else if activeDisplay != nil {
            model.dimWhenNoSelection = true
        } else if phase == .choosing, cursor?.display == index, let d = detectedRect {
            model.highlight = d
            let px = PixelMath.pixelRect(fromLocal: d, scale: info.scale)
            model.sizeLabel = "\(Int(px.width)) × \(Int(px.height))"
        }
        if magnifierVisible, let cursor, cursor.display == index {
            let px = pixel(cursor.point, display: index)
            model.magnifier = MagnifierModel(cursor: cursor.point, pixel: px, image: displays[index].image,
                                             settings: settings.magnifier,
                                             color: PixelSampler.color(in: displays[index].image, at: px),
                                             colorFormat: colorFormat, pixelSize: info.pixelSize)
        }
        views[index].chrome.model = model
        updateToolbar()
        chromeDidRefresh?(index)
    }

    /// 刷新后回调（标注层同步用）。
    var chromeDidRefresh: ((Int) -> Void)?

    func layoutToolbar() { updateToolbar() }

    private func updateToolbar() {
        guard phase == .selected, let index = activeDisplay, let rect = editor?.rect else {
            toolbar?.removeFromSuperview()
            toolbar = nil
            return
        }
        let view = views[index]
        if toolbar == nil || toolbar?.superview !== view {
            toolbar?.removeFromSuperview()
            let bar = toolbarFactory?() ?? CaptureToolbar.basic(target: self)
            bar.onUserMove = { [weak self] origin in self?.toolbarUserOrigin = origin }
            view.addSubview(bar)
            toolbar = bar
        }
        guard let bar = toolbar else { return }
        let size = bar.fittingSize
        if let o = toolbarUserOrigin {
            // 用户拖动过：保持在拖到的位置（限制在屏幕内）
            let b = view.bounds
            bar.frame = NSRect(x: min(max(o.x, b.minX), b.maxX - size.width),
                               y: min(max(o.y, b.minY), b.maxY - size.height),
                               width: size.width, height: size.height)
            return
        }
        let local = PixelMath.localRect(fromPixel: rect, scale: displays[index].info.scale)
        bar.frame = ToolbarLayout.frame(for: size, selection: local, bounds: view.bounds)
    }

    /// 用户拖动工具栏后的位置（overlay 视图坐标）；重新选区时清除，回到自动摆放。
    private var toolbarUserOrigin: CGPoint?

    /// 自定义工具栏（M4 完整标注工具栏）。
    var toolbarFactory: (() -> CaptureToolbar)?

    func reloadToolbar() {
        toolbar?.removeFromSuperview()
        toolbar = nil
        updateToolbar()
    }

    // MARK: - 供扩展使用

    func view(at index: Int) -> OverlayView? { views.indices.contains(index) ? views[index] : nil }
    var cursorLocation: (display: Int, point: CGPoint)? { cursor }

    /// 替换某块屏幕的冻结画面（F5 刷新）。
    func replaceImage(_ image: CGImage, display index: Int) {
        guard displays.indices.contains(index) else { return }
        displays[index].image = image
        views[index].setImage(image)
        onImageReplaced?(index, image)
        refresh(index)
    }

    /// 历史回溯：把某块屏幕的画面替换为历史图并恢复选区。
    func restore(image: CGImage, display index: Int, pixelRect: CGRect) {
        replaceImage(image, display: index)
        select(display: index, pixelRect: pixelRect)
    }

    var overlayWindowNumbers: [Int] { windows.map(\.windowNumber) }
}
