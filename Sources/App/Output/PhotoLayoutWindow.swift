import AppKit
import SwiftUI
import UniformTypeIdentifiers
import KKCore

@MainActor
extension AppController {
    func chooseLayoutImages() {
        let images = PhotoLayoutWindow.chooseFiles()
        if !images.isEmpty { openLayout(images) }
    }

    func openLayout(_ images: [CGImage]) {
        PhotoLayoutWindow.show(images, output: output, settings: settings)
    }
}

@MainActor
final class PhotoLayoutWindow: NSWindowController, NSWindowDelegate {
    private static var windows: [PhotoLayoutWindow] = []

    static func chooseFiles(single: Bool = false) -> [CGImage] {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = !single
        guard panel.runModal() == .OK else { return [] }
        let images = panel.urls.compactMap { ImageCodec.load($0) }
        if images.count != panel.urls.count { Toast.show("部分文件无法作为图片读取") }
        return images
    }

    static func show(_ images: [CGImage], output: OutputController, settings: SettingsModel) {
        guard !images.isEmpty else { return }
        let root = LayoutEditor(images: images, settings: settings, output: output)
        let w = NSWindow(contentViewController: NSHostingController(rootView: root))
        w.title = "背景与拼图"
        w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        w.setContentSize(NSSize(width: 920, height: 640))
        w.contentMinSize = NSSize(width: 860, height: 600)
        w.isReleasedWhenClosed = false
        let controller = PhotoLayoutWindow(window: w)
        windows.append(controller)
        w.delegate = controller
        w.center()
        controller.showWindow(nil)
        WindowFront.bring(w)
    }

    func windowWillClose(_ notification: Notification) {
        Self.windows.removeAll { $0 === self }
    }
}

/// 拼图里的一张图：原图用于导出，缩略图用于预览（预览只有几百像素宽，没必要每次缩放原图）。
private struct LayoutItem: Identifiable {
    let id = UUID()
    let full: CGImage
    let thumb: CGImage

    init(_ image: CGImage) {
        full = image
        thumb = LayoutRenderer.thumbnail(image, maxPixel: 1024)
    }
}

/// 预览需要重新生成的条件。
private struct PreviewKey: Equatable {
    var options: PhotoLayout.Options
    var ids: [UUID]
    var backdrop: UUID?
}

@MainActor
private struct LayoutEditor: View {
    @State private var items: [LayoutItem]
    @ObservedObject var settings: SettingsModel
    let output: OutputController
    @State private var options = PhotoLayout.Options()
    @State private var backdrop: LayoutItem?
    @State private var index = 0
    @State private var preview: CGImage?

    init(images: [CGImage], settings: SettingsModel, output: OutputController) {
        _items = State(initialValue: images.map(LayoutItem.init))
        self.settings = settings
        self.output = output
    }

    private var images: [CGImage] { items.map(\.full) }

    private var layout: PhotoLayout? {
        PhotoLayout(items.map { CGSize(width: $0.full.width, height: $0.full.height) }, options: options)
    }

    private var previewKey: PreviewKey {
        PreviewKey(options: options, ids: items.map(\.id), backdrop: backdrop?.id)
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 14) {
                if let layout {
                    Group {
                        if let preview {
                            Image(decorative: preview, scale: 1).resizable().scaledToFit()
                        } else {
                            ProgressView()
                        }
                    }.frame(minWidth: 420, maxWidth: .infinity, minHeight: 320, maxHeight: .infinity)
                    Text("\(Int(layout.size.width)) × \(Int(layout.size.height)) px").monospacedDigit()
                } else {
                    Text("画布过大，请减少图片、留白或改用自适应比例")
                        .frame(minWidth: 420, maxWidth: .infinity, minHeight: 320, maxHeight: .infinity)
                }
                // 图片管理分两行，窄窗口下也不会被挤成省略号
                HStack(spacing: 10) {
                    Button("添加图片…") { items += PhotoLayoutWindow.chooseFiles().map(LayoutItem.init) }
                    Spacer()
                    Text("当前").foregroundStyle(.secondary)
                    Picker("", selection: $index) {
                        ForEach(items.indices, id: \.self) { i in Text("第 \(i + 1) 张").tag(i) }
                    }.labelsHidden().fixedSize()
                }
                HStack(spacing: 10) {
                    Spacer()
                    Button("前移") { items.swapAt(index, index - 1); index -= 1 }.disabled(index == 0)
                    Button("后移") { items.swapAt(index, index + 1); index += 1 }.disabled(index >= items.count - 1)
                    Button("移除") {
                        let old = index
                        index = max(0, index - 1)
                        items.remove(at: old)
                    }.disabled(items.count <= 1)
                }
            }.padding(20)
            Divider()
            VStack(spacing: 12) {
                Form {
                    Picker("排列", selection: $options.horizontal) {
                        Text("竖排").tag(false)
                        Text("横排").tag(true)
                    }.pickerStyle(.segmented)
                    Picker("画布", selection: $options.aspect) {
                        Text("自适应").tag(0)
                        ForEach(1..<PhotoLayout.ratios.count, id: \.self) { i in
                            Text("\(PhotoLayout.ratios[i].0)∶\(PhotoLayout.ratios[i].1)").tag(i)
                        }
                    }
                    Picker("对齐", selection: $options.alignment) {
                        Text(options.horizontal ? "顶端" : "靠左").tag(0)
                        Text("居中").tag(1)
                        Text(options.horizontal ? "底端" : "靠右").tag(2)
                    }
                    Picker("背景", selection: $options.background) {
                        Text("透明").tag(0)
                        Text("蓝紫渐变").tag(1)
                        Text("日落渐变").tag(2)
                        Text("松石渐变").tag(3)
                        Text("纯色").tag(4)
                        if backdrop != nil { Text("自定义图片").tag(5) }
                    }
                    if options.background == 4 {
                        ColorPicker("颜色", selection: colorBinding($options.color))
                    }
                    Button("选择背景图…") {
                        if let img = PhotoLayoutWindow.chooseFiles(single: true).first {
                            backdrop = LayoutItem(img)
                            options.background = 5
                        }
                    }
                    slider("留白", $options.padding, 512)
                    slider("间距", $options.gap, 256).disabled(items.count < 2)
                    slider("圆角", $options.radius, 128)
                    Toggle("添加阴影", isOn: $options.shadow)
                }
                .formStyle(.grouped)
                .frame(maxHeight: .infinity)
                HStack {
                    Button("存为预设") {
                        settings.update { $0.output.layoutPreset = options }
                        Toast.show("已保存排版预设")
                    }.disabled(options.background == 5)
                    Button("套用预设") { options = settings.settings.output.layoutPreset ?? .init() }
                        .disabled(settings.settings.output.layoutPreset == nil)
                }
                Divider()
                HStack {
                    Button("另存为…") { export(copy: false) }
                    Button("复制成图") { export(copy: true) }.keyboardShortcut(.defaultAction)
                }.disabled(layout == nil)
            }
            .frame(width: 340)
            .padding(.vertical, 16)
            .padding(.trailing, 12)
        }
        .frame(minWidth: 860, idealWidth: 920, minHeight: 600, idealHeight: 640)
        // 预览在后台用缩略图生成；拖动滑块时新的改动会取消上一次未完成的生成，界面不卡
        .task(id: previewKey) {
            try? await Task.sleep(nanoseconds: 30_000_000)
            guard !Task.isCancelled, let layout else { return }
            let thumbs = items.map(\.thumb), opts = options, bg = backdrop?.thumb
            let image = await Task.detached(priority: .userInitiated) {
                LayoutRenderer.render(layout, images: thumbs, options: opts, backdrop: bg, preview: true)
            }.value
            guard !Task.isCancelled else { return }
            preview = image
        }
    }

    private func slider(_ label: String, _ binding: Binding<Int>, _ upper: Double) -> some View {
        HStack {
            Slider(value: Binding(get: { Double(binding.wrappedValue) }, set: { binding.wrappedValue = Int($0) }),
                   in: 0...upper, step: 1) { Text(label) }
            Text("\(binding.wrappedValue)").monospacedDigit().frame(width: 30)
        }
    }

    private func export(copy: Bool) {
        guard let layout, let image = render(layout, preview: false) else { Toast.show("无法生成画布"); return }
        if copy {
            if output.copy(image, decorate: false) { Toast.show("已复制拼图") }
        } else { output.saveWithPanel(image, decorate: false) }
    }

    private func render(_ layout: PhotoLayout, preview: Bool) -> CGImage? {
        LayoutRenderer.render(layout, images: images, options: options, backdrop: backdrop?.full, preview: preview)
    }
}

/// 不依赖主线程，预览可以在后台生成。
enum LayoutRenderer {
    /// 等比缩小到最长边不超过 maxPixel（已足够小时原样返回）。
    static func thumbnail(_ image: CGImage, maxPixel: Int) -> CGImage {
        let longest = max(image.width, image.height)
        guard longest > maxPixel else { return image }
        let k = CGFloat(maxPixel) / CGFloat(longest)
        let w = max(1, Int(CGFloat(image.width) * k)), h = max(1, Int(CGFloat(image.height) * k))
        guard let ctx = ImageEffects.makeContext(width: w, height: h) else { return image }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? image
    }

    private static func roundedRect(_ r: CGRect, radius: CGFloat) -> CGPath {
        let rr = min(radius, min(r.width, r.height) / 2)
        return rr > 0 ? CGPath(roundedRect: r, cornerWidth: rr, cornerHeight: rr, transform: nil) : CGPath(rect: r, transform: nil)
    }

    static func render(_ layout: PhotoLayout, images: [CGImage], options: PhotoLayout.Options,
                       backdrop: CGImage? = nil, preview: Bool = false) -> CGImage? {
        let size = layout.size
        let scale = preview ? min(1, 912 / size.width, 708 / size.height) : 1
        guard let ctx = ImageEffects.makeContext(width: Int(ceil(size.width * scale)),
                                                 height: Int(ceil(size.height * scale))) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        let bounds = CGRect(origin: .zero, size: size)
        switch options.background {
        case 1...3:
            // 固定的 sRGB 颜色（不随深色模式变化，后台线程也可安全使用，预览与导出一致）
            func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: 1) }
            let palette: [[CGColor]] = [
                [c(88, 86, 214), c(50, 173, 230)],
                [c(255, 45, 85), c(255, 149, 0)],
                [c(48, 176, 199), c(0, 199, 190)]
            ]
            if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                         colors: palette[options.background - 1] as CFArray, locations: nil) {
                ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size.height),
                                       end: CGPoint(x: size.width, y: 0), options: [])
            }
        case 4:
            ctx.setFillColor(options.color.cgColor)
            ctx.fill(bounds)
        case 5:
            if let bg = backdrop {
                let k = max(size.width / CGFloat(bg.width), size.height / CGFloat(bg.height))
                let w = CGFloat(bg.width) * k, h = CGFloat(bg.height) * k
                ctx.draw(bg, in: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h))
            }
        default: break
        }
        for (image, frame) in zip(images, layout.frames) {
            let r = CGRect(x: frame.minX, y: size.height - frame.maxY, width: frame.width, height: frame.height)
            let shape = roundedRect(r, radius: CGFloat(options.radius))
            ctx.saveGState()
            if options.shadow {
                ctx.setShadow(offset: CGSize(width: 0, height: -8 * scale), blur: 24 * scale,
                              color: CGColor(gray: 0, alpha: 0.32))
                ctx.beginTransparencyLayer(in: r, auxiliaryInfo: nil)
            }
            ctx.saveGState()
            ctx.addPath(shape)
            ctx.clip()
            ctx.draw(image, in: r)
            ctx.restoreGState()
            if options.shadow { ctx.endTransparencyLayer() }
            ctx.restoreGState()
        }
        return ctx.makeImage()
    }
}
