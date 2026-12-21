import AppKit
import KKCore

/// 贴图的标注：Space 进入标注模式，工具栏贴在贴图下方。
@MainActor
final class PinAnnotation: AnnotationHost {
    private unowned let pin: PinWindow
    let controller: AnnotationController
    private let settings: SettingsModel
    private var toolbarPanel: NSPanel?
    private(set) var isActive = false
    private var mouseCaptured = false
    /// 拖动模式下按住空白处拖动：起点（屏幕坐标）与当时贴图的位置。
    private var panStart: (mouse: NSPoint, origin: NSPoint)?
    /// 用户拖动过工具栏：工具栏相对贴图左下角的偏移。
    private var toolbarOffset: NSPoint?
    var outputs = AnnotationToolbar.Outputs()

    init(pin: PinWindow, settings: SettingsModel) {
        self.pin = pin
        self.settings = settings
        controller = AnnotationController(baseImage: pin.currentImage, settings: settings)
        controller.host = self
        pin.annotationRenderer = { [weak self, weak pin] base in
            guard let self, let pin else { return nil }
            self.controller.commitText()
            guard !self.controller.isEmpty else { return nil }
            self.controller.renderer.baseImage = pin.content.staticImage
            return self.controller.renderer.render(rect: CGRect(x: 0, y: 0, width: base.width, height: base.height),
                                                   document: self.controller.doc, background: base)
        }
        pin.annotationDrawer = { [weak self] ctx in self?.draw(in: ctx) }
    }

    // MARK: 模式

    func enter() {
        guard !isActive else { return }
        if pin.state.thumbnail { pin.toggleThumbnail() }
        isActive = true
        pin.state.showAnnotations = true
        controller.renderer.baseImage = pin.content.staticImage
        // 默认是「拖动」模式（不选工具）：拖空白处移动图片，拖标注移动标注，选了工具再画
        pin.mouseInterceptor = { [weak self] kind, p, event in self?.handleMouse(kind, p, event) ?? false }
        pin.keyInterceptor = { [weak self] event in self?.handleKey(event) ?? false }
        showToolbar()
        pin.pinView.needsDisplay = true
    }

    func exit() {
        guard isActive else { return }
        controller.commitText()
        isActive = false
        pin.mouseInterceptor = nil
        pin.keyInterceptor = nil
        if let panel = toolbarPanel {
            pin.removeChildWindow(panel)
            panel.orderOut(nil)
        }
        toolbarPanel = nil
        pin.pinView.needsDisplay = true
    }

    func toggle() { isActive ? exit() : enter() }

    private func showToolbar() {
        var outs = outputs
        outs.done = { [weak self] in self?.exit() }
        let bar = AnnotationToolbar(controller: controller, settings: settings, outputs: outs)
        bar.movesWindow = true
        bar.onUserMove = { [weak self] origin in
            guard let self else { return }
            self.toolbarOffset = NSPoint(x: origin.x - self.pin.frame.minX, y: origin.y - self.pin.frame.minY)
        }
        bar.layoutSubtreeIfNeeded()
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: bar.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = pin.level
        panel.collectionBehavior = pin.collectionBehavior
        panel.contentView = bar
        panel.isReleasedWhenClosed = false
        toolbarPanel = panel
        bar.onLayoutChange = { [weak self] in self?.positionToolbar() }
        positionToolbar()
        pin.addChildWindow(panel, ordered: .above)
        panel.orderFront(nil)
    }

    func positionToolbar() {
        guard let panel = toolbarPanel, let bar = panel.contentView else { return }
        bar.layoutSubtreeIfNeeded()
        let size = bar.fittingSize
        let screen = pin.screen ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let vf = screen?.visibleFrame ?? .zero
        var origin: NSPoint
        if let offset = toolbarOffset {
            origin = NSPoint(x: pin.frame.minX + offset.x, y: pin.frame.minY + offset.y)
        } else {
            // 贴图下方 → 上方 → 都放不下（例如长图比屏幕还高）时贴在屏幕底部
            origin = NSPoint(x: pin.frame.maxX - size.width, y: pin.frame.minY - size.height - 6)
            if origin.y < vf.minY { origin.y = pin.frame.maxY + 6 }
            if origin.y + size.height > vf.maxY { origin.y = vf.minY + 8 }
        }
        origin.x = min(max(origin.x, vf.minX + 4), vf.maxX - size.width - 4)
        origin.y = min(max(origin.y, vf.minY + 4), vf.maxY - size.height - 4)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    // MARK: 拖动图片

    /// 滚轮 / 触控板滚动：移动图片（长图可以上下滚着看、着标注）。
    func pan(with event: NSEvent) {
        let k: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
        let o = pin.frame.origin
        pin.setFrameOrigin(NSPoint(x: o.x + event.scrollingDeltaX * k, y: o.y - event.scrollingDeltaY * k))
        positionToolbar()
    }

    private func beginPan() {
        panStart = (NSEvent.mouseLocation, pin.frame.origin)
        NSCursor.closedHand.push()
    }

    private func continuePan() {
        guard let start = panStart else { return }
        let p = NSEvent.mouseLocation
        pin.setFrameOrigin(NSPoint(x: start.origin.x + p.x - start.mouse.x, y: start.origin.y + p.y - start.mouse.y))
        positionToolbar()
    }

    private func endPan() {
        guard panStart != nil else { return }
        panStart = nil
        NSCursor.pop()
    }

    // MARK: 事件

    private func handleMouse(_ kind: PinWindow.MouseKind, _ p: NSPoint, _ event: NSEvent) -> Bool {
        let px = pixelPoint(fromView: p)
        switch kind {
        case .down:
            // 拖动模式：按在空白处拖动图片；按在标注上仍是选中 / 移动标注
            if controller.tool == nil, !controller.isEditingText, !controller.hitsAnnotation(at: px) {
                controller.clearSelection()
                beginPan()
                return true
            }
            mouseCaptured = true
            controller.mouseDown(px, event: event)
        case .dragged:
            if panStart != nil { continuePan(); return true }
            guard mouseCaptured else { return true }
            controller.mouseDragged(px, event: event)
        case .up:
            if panStart != nil { endPan(); return true }
            guard mouseCaptured else { return true }
            mouseCaptured = false
            controller.mouseUp(px, event: event)
        case .moved:
            controller.mouseMoved(px)
        }
        return true
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        if controller.keyDown(event) { return true }
        let combo = KeyCombo(event: event)
        if combo == KeyCombo(keyCode: KeyCodes.space) || combo == KeyCombo(keyCode: KeyCodes.escape) {
            exit()
            return true
        }
        // H：切回拖动模式
        if combo == KeyCombo(keyCode: 4), !controller.isEditingText {
            controller.commitText()
            controller.tool = nil
            return true
        }
        if combo == KeyCombo(keyCode: 6, modifiers: .command) { controller.performUndo(); return true }
        if combo == KeyCombo(keyCode: 6, modifiers: [.shift, .command]) { controller.performRedo(); return true }
        return false
    }

    // MARK: 坐标

    /// 内容像素（y 向下）→ 视图坐标（y 向上）的变换。
    private var transform: CGAffineTransform {
        let v = pin.pinView.bounds
        let iw = CGFloat(pin.currentImage?.width ?? 1), ih = CGFloat(pin.currentImage?.height ?? 1)
        let d = pin.displaySize
        let s = pin.state
        return CGAffineTransform.identity
            .translatedBy(x: v.midX, y: v.midY)
            .rotated(by: -CGFloat(s.rotation) * .pi / 180)
            .scaledBy(x: s.flipH ? -1 : 1, y: s.flipV ? -1 : 1)
            .scaledBy(x: d.width / iw, y: -d.height / ih)
            .translatedBy(x: -iw / 2, y: -ih / 2)
    }

    var annotationView: NSView { pin.pinView }

    func viewPoint(fromPixel p: CGPoint) -> CGPoint { p.applying(transform) }

    func pixelPoint(fromView p: CGPoint) -> CGPoint { p.applying(transform.inverted()) }

    var pixelsPerPoint: CGFloat {
        CGFloat(pin.currentImage?.width ?? 1) / max(1, pin.displaySize.width)
    }

    var annotationBounds: CGRect {
        CGRect(x: 0, y: 0, width: pin.currentImage?.width ?? 0, height: pin.currentImage?.height ?? 0)
    }

    func annotationsDidChange() {
        pin.pinView.needsDisplay = true
    }

    private func draw(in ctx: CGContext) {
        guard !pin.state.thumbnail, pin.state.showAnnotations || isActive else { return }
        ctx.saveGState()
        ctx.concatenate(transform)
        ctx.saveGState()
        ctx.clip(to: annotationBounds)
        controller.drawContent(in: ctx)
        ctx.restoreGState()
        if isActive { controller.drawDecorations(in: ctx) }
        ctx.restoreGState()
    }
}
