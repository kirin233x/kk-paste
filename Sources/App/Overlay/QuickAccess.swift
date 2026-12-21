import AppKit
import SwiftUI
import KKCore

@MainActor
final class QuickAccess {
    private unowned let app: AppController
    private var panel: NSPanel?
    private var timer: Timer?
    private var dragging = false

    init(app: AppController) { self.app = app }

    func hide() {
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
        panel = nil
        dragging = false
    }

    func restore() {
        guard let entry = app.history.entries.first, let image = app.history.image(at: 0),
              let screen = NSScreen.screens.first(where: { $0.displayID == entry.displayID }) ?? NSScreen.main else {
            Toast.show("暂无可预览的截图")
            return
        }
        show(CaptureResult(image: image, original: image, pixelRect: entry.pixelRect, display: screen.displayInfo))
    }

    func show(_ result: CaptureResult, file: URL? = nil, dimensions: String? = nil) {
        hide()
        guard let screen = NSScreen.screens.first(where: { $0.displayID == result.display.id }) ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        let config = app.settings.settings.output
        let rect = CGRect(x: config.previewOnLeft ? area.minX + 18 : area.maxX - 298,
                          y: area.minY + 18, width: 280, height: 210)
        let p = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .floating
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.isReleasedWhenClosed = false
        let view = PreviewCard(image: result.image, dimensions: dimensions, action: { [weak self] action in
            guard let self else { return }
            if action != .copy || !NSEvent.modifierFlags.contains(.option) { self.hide() }
            if let file {
                if action == .reveal { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                if action == .open { NSWorkspace.shared.open(file) }
                if action == .copy && !PNGTransfer.copy(file) { Toast.show("文件复制失败") }
                return
            }
            switch action {
            case .resize: ImageActions.resize(result.image, output: self.app.output)
            case .retina: ImageActions.resize(result.image, output: self.app.output, scale: 1 / max(1, result.display.scale))
            case .printPages: ImageActions.printPages(result.image)
            case .barcode: RecognitionRunner.barcodes(result.image)
            case .close, .reveal, .open: break
            case .copy:
                if !self.app.output.copy(result.image, appName: result.appName) { Toast.show("未能写入剪贴板") }
            case .save: self.app.output.saveWithPanel(result.image, appName: result.appName)
            case .pin: self.app.pins.edit(result.image, document: nil, editing: false)
            case .edit: self.app.pins.edit(result.original, document: result.annotations)
            case .ocr: RecognitionRunner.ocr(result.image)
            case .share: self.app.output.share(result.image, from: nil)
            case .layout: self.app.openLayout([result.image])
            }
        }, hover: { [weak self, weak p] inside in
            guard let self, self.panel === p else { return }
            self.restartTimer(paused: inside)
        }, drag: { [weak self] in
            if let file { return file }
            let image = self?.app.output.decorated(result.image) ?? result.image
            guard let bytes = ImageCodec.png(image) else { throw OutputError.encodeFailed("PNG") }
            return try PNGTransfer.temporaryFile(bytes)
        }, dragging: { [weak self, weak p] active in
            guard let self, let p, self.panel === p else { return }
            self.dragging = active
            self.restartTimer(paused: p.frame.contains(NSEvent.mouseLocation))
        }, openInPreview: { [weak self] in
            guard let self else { return }
            do {
                let url: URL
                if let file { url = file } else {
                    let image = self.app.output.decorated(result.image)
                    guard let bytes = ImageCodec.png(image) else { throw OutputError.encodeFailed("PNG") }
                    url = try PNGTransfer.temporaryFile(bytes)
                }
                Self.openInPreview(url)
                self.hide()
            } catch {
                Toast.show("无法打开图片：\(error.localizedDescription)")
            }
        })
        p.contentView = NSHostingView(rootView: view)
        panel = p
        p.orderFrontRegardless()
        restartTimer(paused: false)
    }

    /// 用系统「预览」打开；找不到「预览」时用默认程序打开。
    static func openInPreview(_ url: URL) {
        let ws = NSWorkspace.shared
        guard let preview = ws.urlForApplication(withBundleIdentifier: "com.apple.Preview") else {
            ws.open(url)
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        ws.open([url], withApplicationAt: preview, configuration: config) { _, error in
            if let error {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { Toast.show("无法用「预览」打开：\(error.localizedDescription)") }
                }
            }
        }
    }

    private func restartTimer(paused: Bool) {
        timer?.invalidate()
        let seconds = app.settings.settings.output.previewSeconds
        guard !dragging, !paused, seconds > 0, panel != nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Double(seconds), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }
    }
}

private struct PreviewCard: View {
    enum Action: String, CaseIterable {
        case open = "打开原图", reveal = "在 Finder 中显示"
        case copy = "复制", save = "另存为", edit = "继续标注", layout = "背景与拼图"
        case resize = "调整像素尺寸并复制…", retina = "按 1× 复制", printPages = "分页打印…", barcode = "识别二维码或条码"
        case pin = "贴到屏幕", ocr = "识别文字", share = "分享", close = "关闭"
        var icon: String {
            switch self {
            case .open: return "arrow.up.forward.app"
            case .reveal: return "folder"
            case .resize: return "arrow.up.left.and.arrow.down.right"
            case .retina: return "1.circle"
            case .printPages: return "printer"
            case .barcode: return "qrcode.viewfinder"
            case .copy: return "doc.on.doc"
            case .save: return "square.and.arrow.down"
            case .edit: return "pencil.tip"
            case .layout: return "rectangle.on.rectangle"
            case .pin: return "pin"
            case .ocr: return "text.viewfinder"
            case .share: return "square.and.arrow.up"
            case .close: return "xmark"
            }
        }
    }

    let image: CGImage
    let dimensions: String?
    let action: (Action) -> Void
    let hover: (Bool) -> Void
    let drag: () throws -> URL
    let dragging: (Bool) -> Void
    var openInPreview: (() -> Void)?
    private var actions: [Action] {
        dimensions == nil ? [.copy, .save, .edit, .layout, .pin, .ocr, .share] : [.copy, .open, .reveal]
    }

    private func button(_ item: Action) -> some View {
        Button { action(item) } label: {
            Image(systemName: item.icon).frame(width: 26, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.borderless).help(item.rawValue).accessibilityLabel(Text(item.rawValue))
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(dimensions ?? "\(image.width) × \(image.height) px").monospacedDigit()
                Spacer()
                Text("拖出图片").foregroundStyle(.secondary)
                button(.close)
            }.font(.caption)
            ScreenshotDragView(image: image, file: drag, dragging: dragging, openInPreview: openInPreview)
                .frame(width: 252, height: 122)
                .id(ObjectIdentifier(image))
            HStack(spacing: 9) {
                ForEach(actions, id: \.self) { item in button(item) }
            }
        }
        .padding(.horizontal, 12).frame(width: 280, height: 210)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .contextMenu {
            ForEach(dimensions == nil ? [Action.resize, .retina, .barcode, .printPages] : actions, id: \.self) { item in
                Button(item.rawValue) { action(item) }
            }
        }
        .onHover(perform: hover)
    }
}
