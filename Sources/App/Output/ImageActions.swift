import AppKit
import KKCore

@MainActor
enum ImageActions {
    static func resize(_ image: CGImage, output: OutputController, scale: CGFloat? = nil) {
        let w: Int
        if let scale {
            w = max(1, Int((CGFloat(image.width) * scale).rounded()))
        } else {
            let field = NSTextField(string: "\(image.width)")
            field.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
            let dialog = NSAlert()
            dialog.messageText = "等比调整尺寸并复制"
            dialog.informativeText = "原图 \(image.width) × \(image.height) px。请输入目标宽度（像素）。"
            dialog.accessoryView = field
            dialog.addButton(withTitle: "复制")
            dialog.addButton(withTitle: "取消")
            dialog.window.initialFirstResponder = field
            NSApp.activate()
            guard dialog.runModal() == .alertFirstButtonReturn else { return }
            w = field.integerValue
        }
        guard (1...32000).contains(w) else { Toast.show("宽度须在 1 到 32000 之间"); return }
        let h = max(1, Int((Double(image.height) * Double(w) / Double(image.width)).rounded()))
        guard h <= 32000, w * h <= 48_000_000, let ctx = ImageEffects.makeContext(width: w, height: h) else {
            Toast.show("目标尺寸过大"); return
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        if let result = ctx.makeImage(), output.copy(result, decorate: false) { Toast.show("已复制 \(w) × \(h) px") }
    }

    static func printPages(_ image: CGImage) {
        NSApp.activate()
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.orientation = image.width > image.height ? .landscape : .portrait
        info.horizontalPagination = .automatic
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        let view = PagedImage(image, info: info)
        NSPrintOperation(view: view, printInfo: info).run()
    }
}

private final class PagedImage: NSView {
    private let image: NSImage
    private let info: NSPrintInfo
    private var page = CGSize.zero
    private let horizontal: Bool
    override var isFlipped: Bool { true }

    init(_ cg: CGImage, info: NSPrintInfo) {
        image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        self.info = info
        horizontal = cg.width > cg.height
        super.init(frame: NSRect(origin: .zero, size: image.size))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        let p = NSPrintOperation.current?.printInfo ?? info
        page = CGSize(width: max(1, p.paperSize.width - p.leftMargin - p.rightMargin),
                      height: max(1, p.paperSize.height - p.topMargin - p.bottomMargin))
        let ratio = horizontal ? page.height / image.size.height : page.width / image.size.width
        setFrameSize(CGSize(width: image.size.width * ratio, height: image.size.height * ratio))
        let count = horizontal ? bounds.width / page.width : bounds.height / page.height
        range.pointee = NSRange(location: 1, length: max(1, Int(ceil(count))))
        return true
    }

    override func rectForPage(_ number: Int) -> NSRect {
        let offset = CGFloat(number - 1)
        return CGRect(x: horizontal ? offset * page.width : 0, y: horizontal ? 0 : offset * page.height,
                      width: page.width, height: page.height).intersection(bounds)
    }

    override func draw(_ dirtyRect: NSRect) {
        image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}
