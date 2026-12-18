import AppKit

/// 截图工具栏（基础版：复制 / 保存 / 取消）。M4 中由完整的标注工具栏替代。
class CaptureToolbar: NSView {
    let stack = NSStackView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.95).cgColor
        layer?.cornerRadius = 6
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.separatorColor.cgColor
        stack.orientation = .horizontal
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 3, left: 4, bottom: 3, right: 4)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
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
