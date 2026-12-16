import AppKit
import KKCore

/// 识别结果窗口：文字可编辑、可复制；条码中的链接可点击。
@MainActor
final class RecognitionWindowController: NSWindowController, NSWindowDelegate {
    private static var open: [RecognitionWindowController] = []
    private let textView = NSTextView()
    private var original = ""
    private var unwrapped = false

    enum Kind { case text, barcode }

    static func show(_ content: String, kind: Kind, image: CGImage?) {
        let c = RecognitionWindowController(content: content, kind: kind, image: image)
        open.append(c)
        c.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        c.window?.makeKeyAndOrderFront(nil)
    }

    static func showBarcodes(_ payloads: [String], image: CGImage?) {
        show(payloads.joined(separator: "\n"), kind: .barcode, image: image)
    }

    private init(content: String, kind: Kind, image: CGImage?) {
        original = content
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 420),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = kind == .text ? "文字识别结果" : "条码识别结果"
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.delegate = self
        build(kind: kind, image: image)
        setText(content, kind: kind)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func build(kind: Kind, image: CGImage?) {
        guard let content = window?.contentView else { return }
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        textView.isEditable = true
        textView.isRichText = kind == .barcode
        textView.font = .systemFont(ofSize: 14)
        textView.isAutomaticLinkDetectionEnabled = false
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 6, height: 6)
        scroll.documentView = textView

        var views: [NSView] = []
        if let image {
            let iv = NSImageView(image: NSImage(cgImage: image, size: .zero))
            iv.imageScaling = .scaleProportionallyDown
            iv.translatesAutoresizingMaskIntoConstraints = false
            iv.heightAnchor.constraint(lessThanOrEqualToConstant: 120).isActive = true
            iv.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
            views.append(iv)
        }
        views.append(scroll)

        let copy = NSButton(title: "复制全部", target: self, action: #selector(copyAll))
        copy.keyEquivalent = "\r"
        var buttons: [NSView] = [copy]
        if kind == .text {
            let unwrap = NSButton(checkboxWithTitle: "合并换行", target: self, action: #selector(toggleUnwrap(_:)))
            buttons.insert(unwrap, at: 0)
        }
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = NSStackView(views: [spacer] + buttons)
        row.orientation = .horizontal
        views.append(row)

        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24),
            row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 160),
        ])
    }

    private func setText(_ text: String, kind: Kind) {
        guard kind == .barcode else {
            textView.string = text
            return
        }
        let out = NSMutableAttributedString()
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.labelColor]
        for (i, line) in text.components(separatedBy: "\n").enumerated() {
            if i > 0 { out.append(NSAttributedString(string: "\n", attributes: attrs)) }
            var a = attrs
            if let url = BarcodePayload.url(from: line) { a[.link] = url }
            out.append(NSAttributedString(string: line, attributes: a))
        }
        textView.textStorage?.setAttributedString(out)
    }

    @objc private func copyAll() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(textView.string, forType: .string)
        Toast.show("已复制识别结果")
    }

    @objc private func toggleUnwrap(_ sender: NSButton) {
        unwrapped = sender.state == .on
        textView.string = unwrapped ? TextLayout.unwrap(original) : original
    }

    func windowWillClose(_ notification: Notification) {
        Self.open.removeAll { $0 === self }
    }
}

/// OCR / 条码的统一入口：执行识别并展示结果或明确的失败提示。
@MainActor
enum RecognitionRunner {
    static func ocr(_ image: CGImage) {
        Toast.show("正在识别文字…", duration: 30)
        Task { @MainActor in
            do {
                let text = try await Recognizer.recognizeText(in: image)
                Toast.hide()
                if text.isEmpty {
                    Alerts.show(title: "未识别到文字", message: "图片中没有检测到可识别的文字（支持简体中文与英文）。")
                } else {
                    RecognitionWindowController.show(text, kind: .text, image: image)
                }
            } catch {
                Toast.hide()
                Alerts.show(title: "文字识别失败", message: error.localizedDescription)
            }
        }
    }

    static func barcodes(_ image: CGImage) {
        Toast.show("正在识别条码…", duration: 30)
        Task { @MainActor in
            do {
                let payloads = try await Recognizer.detectBarcodes(in: image)
                Toast.hide()
                if payloads.isEmpty {
                    Alerts.show(title: "未识别到条码", message: "图片中没有检测到二维码或条形码（已尝试反色重试）。")
                } else {
                    RecognitionWindowController.showBarcodes(payloads, image: image)
                }
            } catch {
                Toast.hide()
                Alerts.show(title: "条码识别失败", message: error.localizedDescription)
            }
        }
    }
}
