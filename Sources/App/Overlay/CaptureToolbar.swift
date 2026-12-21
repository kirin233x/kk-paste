import AppKit

/// 截图工具栏（基础版：复制 / 保存 / 取消）。M4 中由完整的标注工具栏替代。
class CaptureToolbar: NSView {
    let stack = NSStackView()
    private let grip = ToolbarGrip()

    /// 用户拖动工具栏后的新位置。
    /// - 在截图界面中：工具栏在 overlay 视图坐标系中的 origin；
    /// - movesWindow 为 true 时（贴图标注的独立工具栏窗口）：窗口在屏幕坐标中的 origin。
    var onUserMove: ((NSPoint) -> Void)?
    /// true：拖动时移动所在窗口（工具栏单独占一个窗口时）；false：在父视图内移动自身。
    var movesWindow = false
    private var dragOffset: NSPoint?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.95).cgColor
        layer?.cornerRadius = 6
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.separatorColor.cgColor
        stack.orientation = .horizontal
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 3, left: 2, bottom: 3, right: 4)
        stack.translatesAutoresizingMaskIntoConstraints = false
        grip.translatesAutoresizingMaskIntoConstraints = false
        grip.toolTip = "拖动这里移动工具栏"
        addSubview(grip)
        addSubview(stack)
        NSLayoutConstraint.activate([
            grip.leadingAnchor.constraint(equalTo: leadingAnchor),
            grip.topAnchor.constraint(equalTo: topAnchor),
            grip.bottomAnchor.constraint(equalTo: bottomAnchor),
            grip.widthAnchor.constraint(equalToConstant: 12),
            stack.leadingAnchor.constraint(equalTo: grip.trailingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    // MARK: 拖动（按住把手或工具栏空白处）

    override func mouseDown(with event: NSEvent) {
        if movesWindow, let window {
            let p = NSEvent.mouseLocation
            dragOffset = NSPoint(x: p.x - window.frame.minX, y: p.y - window.frame.minY)
        } else if let superview {
            let p = superview.convert(event.locationInWindow, from: nil)
            dragOffset = NSPoint(x: p.x - frame.minX, y: p.y - frame.minY)
        }
        NSCursor.closedHand.push()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let offset = dragOffset else { return }
        if movesWindow, let window {
            let p = NSEvent.mouseLocation
            var origin = NSPoint(x: p.x - offset.x, y: p.y - offset.y)
            if let vf = (window.screen ?? NSScreen.main)?.visibleFrame {
                origin.x = min(max(origin.x, vf.minX - window.frame.width + 40), vf.maxX - 40)
                origin.y = min(max(origin.y, vf.minY), vf.maxY - window.frame.height)
            }
            window.setFrameOrigin(origin)
            onUserMove?(origin)
        } else if let superview {
            let p = superview.convert(event.locationInWindow, from: nil)
            let b = superview.bounds
            let origin = NSPoint(x: min(max(p.x - offset.x, b.minX), b.maxX - frame.width),
                                 y: min(max(p.y - offset.y, b.minY), b.maxY - frame.height))
            setFrameOrigin(origin)
            onUserMove?(origin)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if dragOffset != nil { NSCursor.pop() }
        dragOffset = nil
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    static func button(symbol: String, tip: String, target: AnyObject?, action: Selector) -> NSButton {
        // 半粗、稍大的图标，在深色 / 浅色截图上都更清楚
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?.withSymbolConfiguration(config) ?? NSImage()
        let b = NSButton(image: image, target: target, action: action)
        b.bezelStyle = .regularSquare
        b.isBordered = false
        b.toolTip = tip
        b.setButtonType(.momentaryPushIn)
        b.translatesAutoresizingMaskIntoConstraints = false
        b.widthAnchor.constraint(equalToConstant: 30).isActive = true
        b.heightAnchor.constraint(equalToConstant: 28).isActive = true
        return b
    }

    static func separator() -> NSView {
        let v = NSBox()
        v.boxType = .separator
        v.translatesAutoresizingMaskIntoConstraints = false
        v.widthAnchor.constraint(equalToConstant: 1).isActive = true
        v.heightAnchor.constraint(equalToConstant: 20).isActive = true
        return v
    }

    @MainActor
    static func basic(target: CaptureSession, scrolling: Bool = false) -> CaptureToolbar {
        let bar = CaptureToolbar(frame: .zero)
        let proxy = ToolbarActionProxy(session: target)
        bar.proxy = proxy
        bar.stack.addArrangedSubview(button(symbol: "pin", tip: "贴到屏幕（F3）", target: proxy, action: #selector(ToolbarActionProxy.doPin)))
        if !scrolling {
            bar.stack.addArrangedSubview(button(symbol: "square.and.arrow.down", tip: "保存（⌘S）", target: proxy, action: #selector(ToolbarActionProxy.doSave)))
        }
        bar.stack.addArrangedSubview(button(symbol: "xmark", tip: "取消（Esc）", target: proxy, action: #selector(ToolbarActionProxy.doCancel)))
        bar.stack.addArrangedSubview(button(symbol: "checkmark", tip: scrolling ? "开始滚动截图（回车）" : "复制（Space / Enter）", target: proxy, action: #selector(ToolbarActionProxy.doCopy)))
        bar.layoutSubtreeIfNeeded()
        return bar
    }

    var proxy: AnyObject?
}

@MainActor
final class ToolbarActionProxy: NSObject {
    weak var session: CaptureSession?
    init(session: CaptureSession) { self.session = session }
    @objc func doCopy() { session?.perform(.copy) }
    @objc func doSave() { session?.perform(.save) }
    @objc func doPin() { session?.perform(.pin) }
    @objc func doCancel() { session?.cancel() }
}

/// 工具栏左侧的拖动把手（两列小圆点）。不单独接收鼠标，事件交给工具栏处理拖动。
final class ToolbarGrip: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.tertiaryLabelColor.setFill()
        let d: CGFloat = 2.5, gap: CGFloat = 4
        let rows = 3
        let totalH = CGFloat(rows) * d + CGFloat(rows - 1) * gap
        let y0 = bounds.midY - totalH / 2
        for col in 0..<2 {
            for row in 0..<rows {
                let x = bounds.midX - gap / 2 - d / 2 + CGFloat(col) * gap
                let y = y0 + CGFloat(row) * (d + gap)
                NSBezierPath(ovalIn: NSRect(x: x, y: y, width: d, height: d)).fill()
            }
        }
    }
}
