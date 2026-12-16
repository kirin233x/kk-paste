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
    var outputs = AnnotationToolbar.Outputs()

    init(pin: PinWindow, settings: SettingsModel) {
        self.pin = pin
        self.settings = settings
        controller = AnnotationController(baseImage: pin.currentImage, settings: settings)
        controller.host = self
        pin.annotationRenderer = { [weak self, weak pin] base in
            guard let self, let pin, !self.controller.isEmpty else { return nil }
            self.controller.commitText()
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
        if controller.tool == nil { controller.tool = .rect }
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
        let screen = pin.screen ?? NSScreen.main
        let vf = screen?.visibleFrame ?? .zero
        var origin = NSPoint(x: pin.frame.maxX - size.width, y: pin.frame.minY - size.height - 6)
        if origin.y < vf.minY { origin.y = pin.frame.maxY + 6 }
        origin.x = min(max(origin.x, vf.minX + 4), vf.maxX - size.width - 4)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    // MARK: 事件

    private func handleMouse(_ kind: PinWindow.MouseKind, _ p: NSPoint, _ event: NSEvent) -> Bool {
        let px = pixelPoint(fromView: p)
        switch kind {
        case .down:
            mouseCaptured = true
            controller.mouseDown(px, event: event)
        case .dragged:
            guard mouseCaptured else { return true }
            controller.mouseDragged(px, event: event)
        case .up:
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
            if combo.keyCode == KeyCodes.escape, controller.performUndo() { return true }
            exit()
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
