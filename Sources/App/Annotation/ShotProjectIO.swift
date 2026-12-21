import AppKit
import ImageIO
import UniformTypeIdentifiers
import KKCore

@MainActor
enum ShotProjectIO {
    private static var type: UTType { UTType(filenameExtension: "kkshot") ?? .data }

    static func save(pin: PinWindow) {
        pin.annotation?.controller.commitText()
        guard let image = pin.currentImage else { return }
        let document = pin.annotation?.controller.doc ?? AnnotationDocument()
        save(image, document: document, state: pin.state)
    }

    static func save(_ image: CGImage, document: AnnotationDocument, state: PinState = PinState()) {
        NSApp.activate()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = "截图.kkshot"
        panel.directoryURL = defaultDirectory()
        panel.message = "默认存到 kkpaste 的截图工程目录，与截图历史一样按设置的天数自动清理；要长期保留请选择其他位置。工程包含未打码的底图，对外分享请导出普通图片。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard let png = ImageCodec.png(image) else { throw CocoaError(.fileWriteUnknown) }
            let project = ShotProject(png: png, document: document, rotation: state.rotation, flipH: state.flipH,
                                      flipV: state.flipV, grayscale: state.grayscale, invert: state.invert)
            let data = try project.encode()
            guard data.count <= 256_000_000, image.width <= 32000, image.height <= 32000,
                  image.width * image.height <= 48_000_000 else { throw CocoaError(.fileReadTooLarge) }
            try data.write(to: url, options: .atomic)
        } catch { Alerts.show(title: "保存工程失败", message: error.localizedDescription) }
    }

    /// 截图工程默认目录（不存在时创建）。
    static func defaultDirectory() -> URL {
        let dir = Paths.projectsDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func open(in pins: PinManager) {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [type]
        panel.allowsMultipleSelection = false
        // 固定从截图工程目录开始，不沿用其他对话框（例如拼图选图）上次的位置
        panel.directoryURL = defaultDirectory()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= 256_000_000 else { throw CocoaError(.fileReadTooLarge) }
            let file = try ShotProject.read(Data(contentsOf: url, options: .mappedIfSafe))
            guard let source = CGImageSourceCreateWithData(file.png as CFData, nil),
                  let identifier = CGImageSourceGetType(source), identifier as String == UTType.png.identifier,
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
                  (1...32000).contains(w), (1...32000).contains(h), w * h <= 48_000_000,
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw CocoaError(.fileReadCorruptFile) }
            var state = PinState()
            state.rotation = file.rotation
            state.flipH = file.flipH
            state.flipV = file.flipV
            state.grayscale = file.grayscale
            state.invert = file.invert
            pins.edit(image, document: file.document, state: state)
        } catch { Alerts.show(title: "无法打开截图工程", message: error.localizedDescription) }
    }
}

extension PinManager {
    func edit(_ image: CGImage, document: AnnotationDocument?, state: PinState = PinState(), editing: Bool = true) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        let size = CGSize(width: CGFloat(image.width) / screen.backingScaleFactor,
                          height: CGFloat(image.height) / screen.backingScaleFactor)
        let box = PinGeometry.rotatedBoundingSize(size, degrees: state.rotation)
        var initial = state
        let fitAll = min(1, (area.width - 60) / box.width, (area.height - 180) / box.height)
        let fitWidth = min(1, (area.width - 60) / box.width)
        // 标注长图时不再整张缩到屏幕里（字会小到没法标），按屏幕宽度显示，从顶部开始，拖动 / 滚动查看其余部分
        let tall = editing && fitAll < fitWidth * 0.6
        // 窗口过高会超出系统窗口尺寸上限、占用大量显存，高度最多 6000 pt
        initial.zoom = tall ? min(fitWidth, 6000 / box.height) : fitAll
        let window = pin(.image(image, pointSize: size), state: initial)
        let actual = window.frame.size
        let y = tall ? area.maxY - actual.height - 8 : area.midY - actual.height / 2 + 40
        window.setFrameOrigin(NSPoint(x: area.midX - actual.width / 2, y: y))
        if editing {
            annotate?(window)
            if let document { window.annotation?.controller.replaceDocument(document) }
        }
    }
}
