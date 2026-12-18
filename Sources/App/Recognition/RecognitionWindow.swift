import AppKit
import KKCore

/// 识别结果窗口：文字可编辑、可复制；条码中的链接可点击。
@MainActor
final class RecognitionWindowController: NSWindowController, NSWindowDelegate {
    private static var open: [RecognitionWindowController] = []
    private let textView = NSTextView()
    private var original = ""
    private var source: CGImage?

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
        source = image
        original = content
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 420),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = kind == .text ? "文字识别结果" : "条码识别结果"
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 360, height: 260)
        super.init(window: window)
        window.delegate = self
        build(kind: kind, image: image)
        setText(content, kind: kind)
        placeOnMouseScreen(window)
    }

    /// 放在鼠标所在屏幕的中央，尺寸不超过该屏可用区域（避免横跨两块屏幕）。
    private func placeOnMouseScreen(_ window: NSWindow) {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else {
            window.center()
            return
        }
        let visible = screen.visibleFrame
        let size = NSSize(width: min(560, visible.width - 80), height: min(460, visible.height - 80))
        window.setFrame(NSRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                               width: size.width, height: size.height), display: false)
        window.contentMaxSize = NSSize(width: visible.width, height: visible.height)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func build(kind: Kind, image: CGImage?) {
        guard let content = window?.contentView else { return }
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        textView.isEditable = true
        textView.allowsUndo = true
        textView.isRichText = kind == .barcode
        textView.font = .systemFont(ofSize: 14)
        textView.isAutomaticLinkDetectionEnabled = false
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainerInset = NSSize(width: 6, height: 6)
        scroll.documentView = textView

        var views: [NSView] = []
        var preview: NSImageView?
        if let image {
            // 预览图只缩小显示，不能用图片的像素宽度撑大窗口（宽截图会让窗口横跨两块屏幕）
            let iv = NSImageView(image: NSImage(cgImage: image, size: NSSize(width: image.width / 2, height: image.height / 2)))
            iv.imageScaling = .scaleProportionallyDown
            iv.imageAlignment = .alignCenter
            iv.translatesAutoresizingMaskIntoConstraints = false
            iv.heightAnchor.constraint(equalToConstant: min(120, max(40, CGFloat(image.height) / 2))).isActive = true
            iv.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
            iv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            iv.setContentHuggingPriority(.defaultLow, for: .horizontal)
            views.append(iv)
            preview = iv
        }
        views.append(scroll)

        let copy = NSButton(title: "复制全部", target: self, action: #selector(copyAll))
        copy.keyEquivalent = "\r"
        var buttons: [NSView] = [copy]
        if kind == .text {
            let unwrap = NSButton(checkboxWithTitle: "合并换行", target: self, action: #selector(toggleUnwrap(_:)))
            buttons.insert(unwrap, at: 0)
            if image != nil {
                buttons.insert(NSButton(title: "自动识别语言", target: self, action: #selector(autoDetect)), at: 0)
            }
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
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 120),
        ])
        preview?.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24).isActive = true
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

    @objc private func autoDetect() {
        if let source { RecognitionRunner.ocr(source, automatic: true) }
    }

    @objc private func copyAll() {
        NSPasteboard.general.clearContents()
        let copied = NSPasteboard.general.setString(textView.string, forType: .string)
        Toast.show(copied ? "已复制识别结果" : "未能写入剪贴板")
    }

    @objc private func toggleUnwrap(_ sender: NSButton) {
        if sender.state == .on {
            original = textView.string
            textView.string = TextLayout.unwrap(original)
        } else {
            if textView.string != TextLayout.unwrap(original),
               !Alerts.confirm(title: "恢复合并前的文字？", message: "合并后做的修改会丢失。", confirm: "恢复", cancel: "保留修改") {
                sender.state = .on
                return
            }
            textView.string = original
        }
        textView.undoManager?.removeAllActions(withTarget: textView)
    }

    func windowWillClose(_ notification: Notification) {
        Self.open.removeAll { $0 === self }
    }
}

/// OCR / 条码的统一入口：执行识别并展示结果或明确的失败提示。
@MainActor
enum RecognitionRunner {
    static func ocr(_ image: CGImage, automatic: Bool = false) {
        Toast.show("正在识别文字…", duration: 30)
        Task { @MainActor in
            do {
                var text = try await Recognizer.recognizeText(in: image, automatic: automatic)
                if text.isEmpty && !automatic {
                    text = try await Recognizer.recognizeText(in: image, automatic: true)
                }
                Toast.hide()
                if text.isEmpty {
                    Alerts.show(title: "未识别到文字", message: "已尝试自动检测语言，图片中没有检测到可识别的文字。")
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
