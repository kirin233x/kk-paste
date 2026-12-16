import AppKit
import KKCore

/// overlay 的根视图（isFlipped，原点左上，单位 point）：
/// 底层 CALayer 显示冻结画面，中间是标注画布（M4），最上层是选区、标签、放大镜等装饰。
final class OverlayView: NSView {
    let displayIndex: Int
    weak var session: CaptureSession?
    let imageLayer = CALayer()
    let chrome: ChromeView
    /// 标注画布挂载点（位于冻结画面与装饰层之间）。
    let canvasContainer: NSView

    init(frame: NSRect, displayIndex: Int, scale: CGFloat) {
        self.displayIndex = displayIndex
        chrome = ChromeView(frame: NSRect(origin: .zero, size: frame.size))
        canvasContainer = ChildHitView(frame: NSRect(origin: .zero, size: frame.size))
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        imageLayer.frame = bounds
        imageLayer.contentsGravity = .resize
        imageLayer.contentsScale = scale
        imageLayer.magnificationFilter = .nearest
        imageLayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer?.addSublayer(imageLayer)
        canvasContainer.autoresizingMask = [.width, .height]
        chrome.autoresizingMask = [.width, .height]
        addSubview(canvasContainer)
        addSubview(chrome)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func setImage(_ image: CGImage) {
        imageLayer.contents = image
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                       owner: self, userInfo: nil))
    }

    private func local(_ event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil)
    }

    override func mouseMoved(with event: NSEvent) { session?.mouseMoved(local(event), display: displayIndex, event: event) }
    override func mouseEntered(with event: NSEvent) { session?.mouseMoved(local(event), display: displayIndex, event: event) }
    override func mouseDown(with event: NSEvent) { session?.mouseDown(local(event), display: displayIndex, event: event) }
    override func mouseDragged(with event: NSEvent) { session?.mouseDragged(local(event), display: displayIndex, event: event) }
    override func mouseUp(with event: NSEvent) { session?.mouseUp(local(event), display: displayIndex, event: event) }
    override func rightMouseDown(with event: NSEvent) { session?.rightMouseDown(local(event), display: displayIndex, event: event) }
    override func scrollWheel(with event: NSEvent) { session?.scrollWheel(local(event), display: displayIndex, event: event) }
}

/// 不接收鼠标事件的视图（事件交给父视图统一处理）。
class PassthroughView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// 自身不接收鼠标，但允许子视图（如文本编辑框）接收。
class ChildHitView: PassthroughView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        for sub in subviews.reversed() {
            if let hit = sub.hitTest(local) { return hit }
        }
        return nil
    }
}

/// 绘制选区、遮罩、尺寸标签、放大镜。内容由 CaptureSession 提供。
final class ChromeView: PassthroughView {
    struct Model {
        var selection: CGRect?          // 本地 point
        var cornerRadius: CGFloat = 0   // point
        var highlight: CGRect?          // 检测高亮（本地 point）
        var dimOpacity: CGFloat = 0.45
        var showHandles = false
        var sizeLabel: String?
        var magnifier: MagnifierModel?
        var hint: String?
        var dimWhenNoSelection = false
    }

    var model = Model() { didSet { needsDisplay = true } }

    static let accent = NSColor(srgbRed: 0.12, green: 0.56, blue: 1.0, alpha: 1)

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let m = model

        // 遮罩
        if let sel = m.selection {
            ctx.saveGState()
            ctx.setFillColor(NSColor.black.withAlphaComponent(m.dimOpacity).cgColor)
            ctx.addRect(bounds)
            ctx.addPath(Self.selectionPath(sel, radius: m.cornerRadius))
            ctx.fillPath(using: .evenOdd)
            ctx.restoreGState()
        } else if let hl = m.highlight {
            ctx.saveGState()
            ctx.setFillColor(NSColor.black.withAlphaComponent(m.dimOpacity * 0.6).cgColor)
            ctx.addRect(bounds)
            ctx.addRect(hl)
            ctx.fillPath(using: .evenOdd)
            ctx.setStrokeColor(Self.accent.cgColor)
            ctx.setLineWidth(3)
            ctx.stroke(hl.insetBy(dx: 1.5, dy: 1.5))
            ctx.restoreGState()
        } else if m.dimWhenNoSelection {
            ctx.setFillColor(NSColor.black.withAlphaComponent(m.dimOpacity).cgColor)
            ctx.fill(bounds)
        }

        // 选区边框与控制点
        if let sel = m.selection {
            ctx.saveGState()
            ctx.setStrokeColor(Self.accent.cgColor)
            ctx.setLineWidth(2)
            // 边框画在选区外侧，不遮挡选区内容
            ctx.addPath(Self.selectionPath(sel.insetBy(dx: -1, dy: -1), radius: m.cornerRadius))
            ctx.strokePath()
            if m.showHandles {
                let s: CGFloat = 7
                ctx.setLineWidth(1.5)
                for p in Self.handlePoints(sel) {
                    let r = CGRect(x: p.x - s / 2, y: p.y - s / 2, width: s, height: s)
                    ctx.setFillColor(NSColor.white.cgColor)
                    ctx.fill(r)
                    ctx.setStrokeColor(Self.accent.cgColor)
                    ctx.stroke(r)
                }
            }
            ctx.restoreGState()
        }

        // 尺寸标签
        if let text = m.sizeLabel, let sel = m.selection ?? m.highlight {
            drawLabel(text, near: sel)
        }

        if let hint = m.hint {
            drawHint(hint)
        }

        if let mag = m.magnifier {
            MagnifierRenderer.draw(mag, in: ctx, bounds: bounds)
        }
    }

    static func selectionPath(_ r: CGRect, radius: CGFloat) -> CGPath {
        let rr = min(radius, min(r.width, r.height) / 2)
        if rr <= 0 { return CGPath(rect: r, transform: nil) }
        return CGPath(roundedRect: r, cornerWidth: rr, cornerHeight: rr, transform: nil)
    }

    static func handlePoints(_ r: CGRect) -> [CGPoint] {
        [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
         CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.midX, y: r.maxY),
         CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.midY)]
    }

    private func drawLabel(_ text: String, near sel: CGRect) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let str = NSAttributedString(string: text, attributes: attrs)
        let size = str.size()
        let box = CGSize(width: size.width + 12, height: size.height + 6)
        let frame = ToolbarLayout.labelFrame(for: box, selection: sel, bounds: bounds)
        let path = NSBezierPath(roundedRect: frame, xRadius: 4, yRadius: 4)
        NSColor.black.withAlphaComponent(0.75).setFill()
        path.fill()
        str.draw(at: CGPoint(x: frame.minX + 6, y: frame.minY + 3))
    }

    private func drawHint(_ text: String) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let str = NSAttributedString(string: text, attributes: attrs)
        let size = str.size()
        let frame = CGRect(x: bounds.midX - size.width / 2 - 12, y: 40, width: size.width + 24, height: size.height + 12)
        let path = NSBezierPath(roundedRect: frame, xRadius: 8, yRadius: 8)
        NSColor.black.withAlphaComponent(0.7).setFill()
        path.fill()
        str.draw(at: CGPoint(x: frame.minX + 12, y: frame.minY + 6))
    }
}
