import AppKit
import KKCore

/// 截图模式下的标注接入：画布、鼠标路由、工具栏、撤销 / Esc、输出渲染。
@MainActor
final class CaptureAnnotation: AnnotationHost {
    private weak var session: CaptureSession?
    let controller: AnnotationController
    private let settings: SettingsModel
    private var canvas: AnnotationCanvasView?
    private var display: Int?
    private var mouseCaptured = false
    var outputs = AnnotationToolbar.Outputs()

    init(session: CaptureSession, settings: SettingsModel) {
        self.session = session
        self.settings = settings
        controller = AnnotationController(baseImage: nil, settings: settings)
        controller.host = self
    }

    func attach() {
        guard let session else { return }
        session.mouseInterceptor = { [weak self] kind, p, display, event in
            self?.handleMouse(kind, p, display, event) ?? false
        }
        session.extraKeyHandler = { [weak self] event in self?.controller.keyDown(event) ?? false }
        session.resultRenderer = { [weak self] display, rect in
            guard let self, !self.controller.isEmpty, display == self.display else { return nil }
            return self.controller.render(rect: rect)
        }
        session.onImageReplaced = { [weak self] index, image in
            guard let self, index == self.display else { return }
            self.controller.renderer.baseImage = image
            self.canvas?.needsDisplay = true
        }
        session.chromeDidRefresh = { [weak self] index in self?.sync(index) }
        session.onSelectionCleared = { [weak self] in
            self?.mouseCaptured = false
            self?.controller.reset()
        }
        session.cursorOverride = { [weak self] _, display in
            guard let self, let s = self.session, s.phase == .selected, display == s.activeDisplay,
                  let tool = self.controller.tool, tool != .select else { return nil }
            return tool == .text ? .iBeam : .crosshair
        }
        session.toolbarFactory = { [weak self] in
            guard let self else { return CaptureToolbar(frame: .zero) }
            let bar = AnnotationToolbar(controller: self.controller, settings: self.settings, outputs: self.outputs)
            bar.onLayoutChange = { [weak self] in self?.session?.layoutToolbar() }
            return bar
        }
    }

    /// 处理撤销 / 重做 / Esc。返回 true 表示已处理。
    func handle(_ command: OverlayCommand) -> Bool {
        switch command {
        case .undo:
            controller.performUndo()
            return true
        case .redo:
            controller.performRedo()
            return true
        case .escape:
            // 正在输入文字时，Esc 先结束输入；否则交给截图界面直接退出
            if controller.isEditingText {
                controller.commitText()
                return true
            }
            return false
        default:
            return false
        }
    }

    /// 预先选中工具（白板）。
    func selectTool(_ tool: AnnotationTool) {
        controller.tool = tool
    }

    private func sync(_ index: Int) {
        guard let session else { return }
        guard let active = session.activeDisplay, session.phase == .selected || session.editor != nil else {
            canvas?.needsDisplay = true
            return
        }
        if display != active {
            canvas?.removeFromSuperview()
            canvas = nil
            display = active
            controller.renderer.baseImage = session.displays[active].image
        }
        if canvas == nil, let view = session.view(at: active) {
            let c = AnnotationCanvasView(frame: view.canvasContainer.bounds)
            c.autoresizingMask = [.width, .height]
            c.owner = self
            view.canvasContainer.addSubview(c)
            canvas = c
        }
        if index == active { canvas?.needsDisplay = true }
    }

    private func pixel(_ p: CGPoint) -> CGPoint {
        guard let s = session, let d = display else { return p }
        let scale = s.displays[d].info.scale
        return CGPoint(x: p.x * scale, y: p.y * scale)
    }

    private func handleMouse(_ kind: CaptureSession.MouseKind, _ p: CGPoint, _ display: Int, _ event: NSEvent) -> Bool {
        guard let session, session.phase == .selected, display == session.activeDisplay, let rect = session.editor?.rect else {
            return false
        }
        if self.display != display { sync(display) }
        let px = pixel(p)
        switch kind {
        case .moved:
            controller.mouseMoved(px)
            return false
        case .down:
            let toolActive = controller.tool != nil && controller.tool != .select
            let inside = rect.insetBy(dx: -4, dy: -4).contains(px)
            if controller.isEditingText || (inside && controller.wantsMouse(at: px)) {
                // 双击选区空白处（没有工具时）仍然是确认复制
                mouseCaptured = true
                controller.mouseDown(px, event: event)
                return true
            }
            if toolActive && !inside {
                // 工具激活时，选区外的点击不改变选区
                return true
            }
            return false
        case .dragged:
            guard mouseCaptured else { return false }
            controller.mouseDragged(px, event: event)
            return true
        case .up:
            guard mouseCaptured else { return false }
            mouseCaptured = false
            controller.mouseUp(px, event: event)
            return true
        }
    }

    // MARK: AnnotationHost

    var annotationView: NSView { canvas ?? NSView() }

    func viewPoint(fromPixel p: CGPoint) -> CGPoint {
        let scale = pixelsPerPoint
        return CGPoint(x: p.x / scale, y: p.y / scale)
    }

    func pixelPoint(fromView p: CGPoint) -> CGPoint {
        let scale = pixelsPerPoint
        return CGPoint(x: p.x * scale, y: p.y * scale)
    }

    var pixelsPerPoint: CGFloat {
        guard let s = session, let d = display, s.displays.indices.contains(d) else { return 1 }
        return s.displays[d].info.scale
    }

    var annotationBounds: CGRect { session?.editor?.rect ?? .zero }

    func annotationsDidChange() {
        canvas?.needsDisplay = true
    }

    /// 画布绘制：像素坐标，限制在选区内。
    func drawCanvas(in ctx: CGContext) {
        guard let session, let rect = session.editor?.rect else { return }
        let scale = pixelsPerPoint
        ctx.saveGState()
        ctx.scaleBy(x: 1 / scale, y: 1 / scale)
        ctx.saveGState()
        ctx.clip(to: rect)
        controller.drawContent(in: ctx)
        ctx.restoreGState()
        controller.drawDecorations(in: ctx)
        ctx.restoreGState()
    }
}

final class AnnotationCanvasView: ChildHitView {
    weak var owner: CaptureAnnotation?

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        MainActor.assumeIsolated { owner?.drawCanvas(in: ctx) }
    }
}
