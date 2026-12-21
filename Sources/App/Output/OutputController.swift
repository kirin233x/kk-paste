import AppKit
import UniformTypeIdentifiers
import KKCore

/// 输出：复制、复制为文件、保存（对话框 / 快速保存 / 自动保存）、多格式编码、阴影边框、分享、自定义命令。
@MainActor
final class OutputController {
    private let settings: SettingsModel

    init(settings: SettingsModel) {
        self.settings = settings
    }

    private var output: OutputSettings { settings.settings.output }

    // MARK: 编码

    static func utType(for format: ImageFormat) -> UTType {
        switch format {
        case .png: return .png
        case .jpeg: return .jpeg
        case .tiff: return .tiff
        case .heic: return .heic
        case .gif: return .gif
        case .webp: return .webP
        }
    }

    static func isWritable(_ format: ImageFormat) -> Bool {
        if format == .webp { return webPTool != nil }
        let ids = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
        return ids.contains(utType(for: format).identifier)
    }

    static func encode(_ image: CGImage, format: ImageFormat, quality: Int) throws -> Data {
        if format == .webp { return try encodeWebP(image, quality: quality) }
        guard isWritable(format) else { throw OutputError.encodeFailed("\(format.title)（系统不支持写入该格式）") }
        var img = image
        if !format.supportsAlpha, let flat = flatten(image) { img = flat }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, utType(for: format).identifier as CFString, 1, nil) else {
            throw OutputError.encodeFailed(format.title)
        }
        var props: [CFString: Any] = [:]
        if format == .jpeg || format == .heic {
            props[kCGImageDestinationLossyCompressionQuality] = Double(quality) / 100
        }
        CGImageDestinationAddImage(dest, img, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw OutputError.encodeFailed(format.title) }
        return data as Data
    }

    private static var webPTool: String? {
        ["/opt/homebrew/bin/cwebp", "/usr/local/bin/cwebp"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static func encodeWebP(_ image: CGImage, quality: Int) throws -> Data {
        guard let tool = webPTool else { throw OutputError.encodeFailed("WebP（请先安装 brew install webp）") }
        guard max(image.width, image.height) <= 16383 else {
            throw OutputError.encodeFailed("WebP 单边不能超过 16383 像素，请改用 PNG")
        }
        let fm = FileManager.default
        let dir = Paths.tempDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        let png = dir.appendingPathComponent("input.png")
        let webp = dir.appendingPathComponent("output.webp")
        try encode(image, format: .png, quality: 100).write(to: png)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: tool)
        proc.arguments = ["-quiet", "-q", String(quality), png.path, "-o", webp.path]
        try proc.run()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else { throw OutputError.encodeFailed("WebP") }
        return try Data(contentsOf: webp)
    }

    /// 去掉透明（铺白底），用于 JPEG。
    static func flatten(_ image: CGImage) -> CGImage? {
        guard let ctx = ImageEffects.makeContext(width: image.width, height: image.height) else { return nil }
        let r = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(r)
        ctx.draw(image, in: r)
        return ctx.makeImage()
    }

    /// 应用设置中的边框 / 阴影。
    func decorated(_ image: CGImage) -> CGImage {
        let o = output
        guard o.addBorder || o.addShadow else { return image }
        return ImageEffects.decorate(image, border: o.addBorder ? o.border : nil, shadow: o.addShadow ? o.shadow : nil) ?? image
    }

    // MARK: 文件名

    func nextFileURL(in dir: URL, image: CGImage, appName: String, format: ImageFormat? = nil) -> URL {
        let template = FileNameTemplate(output.fileNameTemplate)
        let counter = output.counter
        let ctx = FileNameTemplate.Context(date: Date(), appName: appName, counter: counter,
                                           width: image.width, height: image.height)
        let url = template.uniqueURL(in: dir, ext: (format ?? output.format).fileExtension, context: ctx)
        if template.usesCounter {
            settings.update { $0.output.counter = counter + 1 }
        }
        return url
    }

    func scrollDestination(width: Int, height: Int, appName: String) -> URL? {
        let template = FileNameTemplate(output.fileNameTemplate)
        let dir = output.resolvedSaveDirectory
        let context = FileNameTemplate.Context(appName: appName, counter: output.counter, width: width, height: height)
        let suggested = template.uniqueURL(in: dir, ext: "png", context: context)
        let destination: URL
        if output.autoSave, (try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)) != nil {
            destination = suggested
        } else {
            NSApp.activate()
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.png]
            panel.nameFieldStringValue = suggested.lastPathComponent
            panel.directoryURL = output.panelDirectory
            panel.message = "长图将按原尺寸保存成一张 PNG，并复制到剪贴板。"
            guard panel.runModal() == .OK, let url = panel.url else { return nil }
            rememberPanelDirectory(of: url)
            destination = url
        }
        if template.usesCounter { settings.update { $0.output.counter += 1 } }
        return destination
    }

    // MARK: 动作

    /// 复制到剪贴板：按设置复制图像数据或复制为文件。
    @discardableResult
    func copy(_ image: CGImage, appName: String = "", asFile: Bool? = nil, decorate: Bool = true) -> Bool {
        let img = decorate ? decorated(image) : image
        if asFile ?? output.copyAsFile {
            return copyAsFile(img, appName: appName)
        }
        return ImageOutput.copy(img)
    }

    /// 存成临时文件，并把文件 URL 放到剪贴板（可粘贴到 Finder、聊天软件）。
    @discardableResult
    func copyAsFile(_ image: CGImage, appName: String = "") -> Bool {
        let dir = Paths.tempDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = nextFileURL(in: dir, image: image, appName: appName)
            try Self.encode(image, format: output.format, quality: output.quality).write(to: url, options: .atomic)
            let pb = NSPasteboard.general
            pb.clearContents()
            return pb.writeObjects([url as NSURL])
        } catch {
            Alerts.show(title: "复制为文件失败", message: error.localizedDescription)
            return false
        }
    }

    /// 记住手动保存时选的目录，下次另存为从这里开始。
    func rememberPanelDirectory(of file: URL) {
        let dir = file.deletingLastPathComponent().path
        settings.update { $0.output.lastPanelDirectory = dir }
    }

    /// 弹出保存对话框。
    func saveWithPanel(_ image: CGImage, appName: String = "", decorate: Bool = true) {
        let img = decorate ? decorated(image) : image
        NSApp.activate()
        let panel = NSSavePanel()
        let format = Self.isWritable(output.format) ? output.format : .png
        let accessory = FormatAccessory(format: format)
        panel.accessoryView = accessory.view
        panel.allowedContentTypes = [Self.utType(for: format)]
        accessory.onChange = { [weak panel] f in panel?.allowedContentTypes = [Self.utType(for: f)] }
        let start = output.panelDirectory
        panel.directoryURL = start
        let suggested = nextFileURL(in: start, image: img, appName: appName, format: format)
        panel.nameFieldStringValue = suggested.lastPathComponent
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        rememberPanelDirectory(of: url)
        write(img, to: url, format: accessory.format)
    }

    /// 快速保存到固定目录，不弹对话框。返回保存位置。
    @discardableResult
    func quickSave(_ image: CGImage, appName: String = "", silent: Bool = false) -> URL? {
        let img = decorated(image)
        let dir = output.resolvedSaveDirectory
        let url = nextFileURL(in: dir, image: img, appName: appName)
        guard write(img, to: url, format: output.format) else { return nil }
        if !silent { Toast.show("已保存到 \(url.lastPathComponent)") }
        return url
    }

    @discardableResult
    func write(_ image: CGImage, to url: URL, format: ImageFormat) -> Bool {
        do {
            let data = try Self.encode(image, format: format, quality: output.quality)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            Log.app.error("保存失败：\(error.localizedDescription, privacy: .public)")
            Alerts.show(title: "保存失败", message: error.localizedDescription)
            return false
        }
    }

    /// 截图完成后按设置自动保存。
    func autoSaveIfNeeded(_ image: CGImage, appName: String) {
        guard output.autoSave else { return }
        quickSave(image, appName: appName, silent: true)
    }

    // MARK: 分享与自定义命令

    func share(_ image: CGImage, from view: NSView?, rect: NSRect? = nil, at screenPoint: NSPoint? = nil) {
        let img = decorated(image)
        let dir = Paths.tempDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = nextFileURL(in: dir, image: img, appName: "")
        guard write(img, to: url, format: output.format) else { return }
        let picker = NSSharingServicePicker(items: [url])
        if let view {
            picker.show(relativeTo: rect ?? view.bounds, of: view, preferredEdge: .minY)
        } else {
            // 没有锚点视图时，在鼠标位置建一个临时窗口作为锚点
            let anchor = AnchorWindow.make(at: screenPoint ?? NSEvent.mouseLocation)
            NSApp.activate(ignoringOtherApps: true)
            picker.show(relativeTo: anchor.contentView!.bounds, of: anchor.contentView!, preferredEdge: .minY)
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) { anchor.close() }
        }
    }

    func run(_ command: CustomCommand, image: CGImage) {
        let img = decorated(image)
        let dir = Paths.tempDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = nextFileURL(in: dir, image: img, appName: "")
        guard write(img, to: url, format: output.format) else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", command.shellCommand(file: url.path)]
        let errPipe = Pipe()
        process.standardError = errPipe
        process.terminationHandler = { p in
            let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            if p.terminationStatus != 0 {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        Alerts.show(title: "命令「\(command.name)」执行失败",
                                    message: "退出码 \(p.terminationStatus)\n\(err.prefix(800))")
                    }
                }
            }
        }
        do {
            try process.run()
        } catch {
            Alerts.show(title: "无法执行命令", message: error.localizedDescription)
        }
    }
}

/// 保存对话框中的格式选择。
@MainActor
final class FormatAccessory: NSObject {
    let view: NSView
    private let popup = NSPopUpButton()
    private(set) var format: ImageFormat
    var onChange: ((ImageFormat) -> Void)?
    private let formats = ImageFormat.allCases.filter { OutputController.isWritable($0) }

    init(format: ImageFormat) {
        self.format = format
        let label = NSTextField(labelWithString: "格式：")
        let stack = NSStackView(views: [label, popup])
        stack.orientation = .horizontal
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        view = stack
        super.init()
        for f in formats { popup.addItem(withTitle: f.title) }
        if let i = formats.firstIndex(of: format) { popup.selectItem(at: i) }
        popup.target = self
        popup.action = #selector(changed)
    }

    @objc private func changed() {
        format = formats[popup.indexOfSelectedItem]
        onChange?(format)
    }
}

/// 透明的 1×1 窗口，作为弹出菜单 / 分享面板的锚点。
@MainActor
enum AnchorWindow {
    static func make(at point: NSPoint) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: point.x, y: point.y, width: 1, height: 1), styleMask: .borderless,
                         backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.level = .popUpMenu
        w.isReleasedWhenClosed = false
        w.orderFrontRegardless()
        return w
    }
}
