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
        w.styleMask = [.titled, .closable, .miniaturizable]
        w.isReleasedWhenClosed = false
        let controller = PhotoLayoutWindow(window: w)
        windows.append(controller)
        w.delegate = controller
        w.center()
        NSApp.activate()
        controller.showWindow(nil)
        w.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        Self.windows.removeAll { $0 === self }
    }
}

@MainActor
private struct LayoutEditor: View {
    @State var images: [CGImage]
    @ObservedObject var settings: SettingsModel
    let output: OutputController
    @State private var options = PhotoLayout.Options()
    @State private var backdrop: CGImage?
    @State private var index = 0

    private var layout: PhotoLayout? {
        PhotoLayout(images.map { CGSize(width: $0.width, height: $0.height) }, options: options)
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 14) {
                if let layout, let preview = render(layout, preview: true) {
                    Image(decorative: preview, scale: 1).resizable().scaledToFit()
                        .frame(width: 456, height: 354)
                    Text("\(Int(layout.size.width)) × \(Int(layout.size.height)) px").monospacedDigit()
                } else {
                    Text("画布过大，请减少图片、留白或改用自适应比例").frame(width: 456, height: 384)
                }
                HStack {
                    Button("添加图片…") { images += PhotoLayoutWindow.chooseFiles() }
                    Picker("", selection: $index) {
                        ForEach(images.indices, id: \.self) { i in Text("第 \(i + 1) 张").tag(i) }
                    }.labelsHidden().frame(width: 98)
                    Button("前移") { images.swapAt(index, index - 1); index -= 1 }.disabled(index == 0)
                    Button("后移") { images.swapAt(index, index + 1); index += 1 }.disabled(index >= images.count - 1)
                    Button("移除") {
                        let old = index
                        index = max(0, index - 1)
                        images.remove(at: old)
                    }.disabled(images.count <= 1)
                }
            }.padding(20)
            Divider()
            VStack(spacing: 14) {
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
                            backdrop = img
                            options.background = 5
                        }
                    }
                    slider("留白", $options.padding, 512)
                    slider("间距", $options.gap, 256).disabled(images.count < 2)
                    slider("圆角", $options.radius, 128)
                    Toggle("添加阴影", isOn: $options.shadow)
                }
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
            }.frame(width: 236).padding(20)
        }.frame(height: 510)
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
        LayoutRenderer.render(layout, images: images, options: options, backdrop: backdrop, preview: preview)
    }
}

@MainActor
enum LayoutRenderer {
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
            let palette: [[CGColor]] = [
                [NSColor.systemIndigo.cgColor, NSColor.systemCyan.cgColor],
                [NSColor.systemPink.cgColor, NSColor.systemOrange.cgColor],
                [NSColor.systemTeal.cgColor, NSColor.systemMint.cgColor]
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
            let shape = AnnotationRenderer.roundedRect(r, radius: CGFloat(options.radius))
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
