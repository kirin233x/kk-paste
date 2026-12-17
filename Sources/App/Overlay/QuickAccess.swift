import AppKit
import SwiftUI
import KKCore

@MainActor
final class QuickAccess {
    private unowned let app: AppController
    private var panel: NSPanel?
    private var timer: Timer?

    init(app: AppController) { self.app = app }

    func hide() {
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
        panel = nil
    }

    func restore() {
        guard let entry = app.history.entries.first, let image = app.history.image(at: 0),
              let screen = NSScreen.screens.first(where: { $0.displayID == entry.displayID }) ?? NSScreen.main else {
            Toast.show("暂无可预览的截图")
            return
        }
        show(CaptureResult(image: image, original: image, pixelRect: entry.pixelRect, display: screen.displayInfo))
    }

    func show(_ result: CaptureResult) {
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
        let view = PreviewCard(image: result.image, action: { [weak self] action in
            guard let self else { return }
            if action != .copy || !NSEvent.modifierFlags.contains(.option) { self.hide() }
            switch action {
            case .resize: ImageActions.resize(result.image, output: self.app.output)
            case .retina: ImageActions.resize(result.image, output: self.app.output, scale: 1 / max(1, result.display.scale))
            case .printPages: ImageActions.printPages(result.image)
            case .barcode: RecognitionRunner.barcodes(result.image)
            case .close: break
            case .copy: self.app.output.copy(result.image, appName: result.appName)
            case .save: self.app.output.saveWithPanel(result.image, appName: result.appName)
            case .pin: self.app.pins.edit(result.image, document: nil, editing: false)
            case .edit: self.app.pins.edit(result.original, document: result.annotations)
            case .ocr: RecognitionRunner.ocr(result.image)
            case .share: self.app.output.share(result.image, from: nil)
            case .layout: self.app.openLayout([result.image])
            }
        }, hover: { [weak self] inside in self?.restartTimer(paused: inside) },
           drag: { [weak self] in
            let image = self?.app.output.decorated(result.image) ?? result.image
            let item = NSItemProvider()
            item.suggestedName = "截图.png"
            item.registerDataRepresentation(forTypeIdentifier: "public.png", visibility: .all) { completion in
                DispatchQueue.global(qos: .userInitiated).async {
                    if let png = ImageCodec.png(image) { completion(png, nil) }
                    else { completion(nil, CocoaError(.fileWriteUnknown)) }
                }
                return nil
            }
            return item
        })
        p.contentView = NSHostingView(rootView: view)
        panel = p
        p.orderFrontRegardless()
        restartTimer(paused: false)
    }

    private func restartTimer(paused: Bool) {
        timer?.invalidate()
        let seconds = app.settings.settings.output.previewSeconds
        guard !paused, seconds > 0, panel != nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Double(seconds), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }
    }
}

private struct PreviewCard: View {
    enum Action: String, CaseIterable {
        case copy = "复制", save = "另存为", edit = "继续标注", layout = "背景与拼图"
        case resize = "调整像素尺寸并复制…", retina = "按 1× 复制", printPages = "分页打印…", barcode = "识别二维码或条码"
        case pin = "贴到屏幕", ocr = "识别文字", share = "分享", close = "关闭"
        var icon: String {
            switch self {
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
    let action: (Action) -> Void
    let hover: (Bool) -> Void
    let drag: () -> NSItemProvider

    private func button(_ item: Action) -> some View {
        Button { action(item) } label: {
            Image(systemName: item.icon).frame(width: 26, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.borderless).help(item.rawValue).accessibilityLabel(Text(item.rawValue))
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text("\(image.width) × \(image.height) px").monospacedDigit()
                Spacer()
                Text("拖出图片").foregroundStyle(.secondary)
                button(.close)
            }.font(.caption)
            Image(decorative: image, scale: 1)
                .resizable().scaledToFit().frame(width: 252, height: 122)
                .contentShape(Rectangle()).onDrag(drag)
            HStack(spacing: 9) {
                ForEach([Action.copy, .save, .edit, .layout, .pin, .ocr, .share], id: \.self) { item in button(item) }
            }
        }
        .padding(.horizontal, 12).frame(width: 280, height: 210)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .contextMenu {
            ForEach([Action.resize, .retina, .barcode, .printPages], id: \.self) { item in
                Button(item.rawValue) { action(item) }
            }
        }
        .onHover(perform: hover)
    }
}
