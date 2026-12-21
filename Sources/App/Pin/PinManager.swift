import AppKit
import KKCore

/// 管理所有贴图：创建、分组、显示 / 隐藏、Solo、多选、穿透、贴图历史。
@MainActor
final class PinManager {
    static let defaultGroup = "默认"

    let settingsModel: SettingsModel
    private let output: OutputController
    private(set) var pins: [PinWindow] = []
    private(set) var groups: [String] = [PinManager.defaultGroup]
    private(set) var currentGroup = PinManager.defaultGroup
    private(set) var allHidden = false
    /// Solo / 暂时隐藏的贴图。
    private var temporarilyHidden = Set<UUID>()
    let history: PinHistory

    /// 进入标注模式（M4 注入）。
    var annotate: ((PinWindow) -> Void)?
    /// OCR（M6 注入）。
    var ocr: ((CGImage) -> Void)?

    init(settings: SettingsModel, output: OutputController) {
        settingsModel = settings
        self.output = output
        history = PinHistory(limit: settings.settings.history.pinHistoryLimit)
    }

    var settings: PinSettings { settingsModel.settings.pin }
    var keymap: ModeKeymap<PinCommand> { settings.keymap }
    var selectedPins: [PinWindow] { pins.filter(\.isSelected) }
    var visiblePins: [PinWindow] { pins.filter { $0.isVisible } }

    // MARK: 创建

    @discardableResult
    func pin(_ content: PinContent, frame: CGRect? = nil, state: PinState? = nil, sourceData: Data? = nil) -> PinWindow {
        var st = state ?? PinState()
        if state == nil {
            st.opacity = settings.defaultOpacity
            st.background = settings.background
            st.thumbnailSize = settings.thumbnailSize
        }
        st.group = currentGroup
        if !groups.contains(st.group) { groups.append(st.group) }
        let w = PinWindow(content: content, state: st, settings: settings)
        w.manager = self
        w.sourceData = sourceData
        let size = w.desiredSize
        if let frame {
            w.setFrame(CGRect(origin: frame.origin, size: size).integral, display: false)
        } else {
            let m = NSEvent.mouseLocation
            w.setFrame(CGRect(x: m.x - size.width / 2, y: m.y - size.height / 2, width: size.width, height: size.height).integral,
                       display: false)
        }
        pins.append(w)
        if allHidden { allHidden = false; showAll() }
        w.orderFrontRegardless()
        w.makeKey()
        return w
    }

    /// 截图结果贴到原位置。
    func pin(result: CaptureResult) {
        let scale = result.display.scale
        let pointSize = CGSize(width: CGFloat(result.image.width) / scale, height: CGFloat(result.image.height) / scale)
        let space = CoordinateSpace(primaryHeight: NSScreen.screens.first?.frame.height ?? 0)
        let local = PixelMath.localRect(fromPixel: result.pixelRect, scale: scale)
        let frame = space.appKitRect(fromLocal: local, in: result.display)
        pin(.image(result.image, pointSize: pointSize), frame: CGRect(origin: frame.origin, size: pointSize))
    }

    func pin(image: CGImage, scale: CGFloat = 2) {
        pin(.image(image, pointSize: CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)))
    }

    /// F3：剪贴板内容贴为贴图。
    func pinClipboard() {
        do {
            let pb = NSPasteboard.general
            let content = try PinContentLoader.fromPasteboard(pb, settings: settings)
            var data: Data?
            if case .animated = content {
                data = pb.data(forType: NSPasteboard.PasteboardType("com.compuserve.gif"))
                if data == nil, let urls = pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL], let u = urls.first {
                    data = try? Data(contentsOf: u)
                }
            }
            pin(content, sourceData: data)
        } catch {
            Toast.show(error.localizedDescription, duration: 2)
        }
    }

    func pin(fileURL: URL) throws {
        let data = try Data(contentsOf: fileURL)
        guard let content = PinContentLoader.fromImageData(data) else { throw PinContentError.unreadableFile(fileURL.path) }
        pin(content, sourceData: content.isAnimatedContent ? data : nil)
    }

    // MARK: 关闭与历史

    func close(_ pin: PinWindow, record: Bool) {
        if record { history.record(pin) }
        pin.orderOut(nil)
        pin.close()
        pins.removeAll { $0 === pin }
        temporarilyHidden.remove(pin.pinID)
        NotificationCenter.default.post(name: .kkPinsDidChange, object: nil)
    }

    func closeAll() {
        for p in pins { close(p, record: true) }
    }

    func restoreLastClosed() {
        guard let meta = history.entries.first else {
            Toast.show("没有可恢复的贴图")
            return
        }
        restore(meta.id)
    }

    func restore(_ id: UUID) {
        guard let (content, meta, data) = history.take(id) else { return }
        let w = pin(content, frame: meta.frame, state: meta.state, sourceData: data)
        w.setFrame(meta.frame, display: true)
    }

    // MARK: 可见性

    func toggleAllVisibility() {
        allHidden ? showAll() : hideAll()
    }

    func hideAll() {
        allHidden = true
        for p in pins { p.orderOut(nil) }
    }

    func showAll() {
        allHidden = false
        for p in pins where p.state.group == currentGroup && !temporarilyHidden.contains(p.pinID) {
            p.orderFrontRegardless()
        }
    }

    /// Solo：只显示这一张。
    func solo(_ pin: PinWindow) {
        for p in pins where p !== pin && p.isVisible {
            temporarilyHidden.insert(p.pinID)
            p.orderOut(nil)
        }
    }

    func hideOthers(_ pin: PinWindow) { solo(pin) }

    func showTemporarilyHidden() {
        for p in pins where temporarilyHidden.contains(p.pinID) && p.state.group == currentGroup {
            p.orderFrontRegardless()
        }
        temporarilyHidden.removeAll()
    }

    var hasTemporarilyHidden: Bool { !temporarilyHidden.isEmpty }

    func disablePassthroughForAll() {
        var count = 0
        for p in pins where p.state.passthrough {
            p.state.passthrough = false
            count += 1
        }
        Toast.show(count > 0 ? "已取消 \(count) 张贴图的鼠标穿透" : "没有开启穿透的贴图")
    }

    // MARK: 分组

    func switchGroup(to name: String) {
        guard groups.contains(name) else { return }
        currentGroup = name
        allHidden = false
        for p in pins {
            if p.state.group == name && !temporarilyHidden.contains(p.pinID) {
                p.orderFrontRegardless()
            } else {
                p.orderOut(nil)
            }
        }
        Toast.show("贴图组：\(name)")
    }

    func cycleGroup(_ delta: Int) {
        guard let i = groups.firstIndex(of: currentGroup), groups.count > 1 else {
            Toast.show("只有一个贴图组")
            return
        }
        switchGroup(to: groups[(i + delta + groups.count) % groups.count])
    }

    @discardableResult
    func createGroup(_ name: String) -> Bool {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, !groups.contains(n) else { return false }
        groups.append(n)
        return true
    }

    func renameGroup(_ old: String, to new: String) {
        let n = new.trimmingCharacters(in: .whitespaces)
        guard let i = groups.firstIndex(of: old), !n.isEmpty, !groups.contains(n) else { return }
        groups[i] = n
        for p in pins where p.state.group == old { p.state.group = n }
        if currentGroup == old { currentGroup = n }
    }

    /// 删除分组：组内贴图移到默认组。
    func deleteGroup(_ name: String) {
        guard name != Self.defaultGroup, let i = groups.firstIndex(of: name) else { return }
        groups.remove(at: i)
        for p in pins where p.state.group == name { p.state.group = Self.defaultGroup }
        if currentGroup == name { switchGroup(to: Self.defaultGroup) }
    }

    func move(_ pins: [PinWindow], toGroup name: String) {
        guard groups.contains(name) else { return }
        for p in pins {
            p.state.group = name
            if name != currentGroup { p.orderOut(nil) }
        }
    }

    // MARK: 多选

    func toggleSelection(_ pin: PinWindow) { pin.isSelected.toggle() }
    func clearSelection() { pins.forEach { $0.isSelected = false } }
    func selectAll() { visiblePins.forEach { $0.isSelected = true } }

    /// 批量导出到目录。
    func export(_ pins: [PinWindow]) {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "导出到此处"
        panel.directoryURL = settingsModel.settings.output.panelDirectory
        guard panel.runModal() == .OK, let dir = panel.url else { return }
        settingsModel.update { $0.output.lastPanelDirectory = dir.path }
        var ok = 0
        for p in pins {
            guard let img = p.renderedImage() else { continue }
            let url = output.nextFileURL(in: dir, image: img, appName: "")
            if output.write(img, to: url, format: settingsModel.settings.output.format) { ok += 1 }
        }
        Toast.show("已导出 \(ok) 张贴图")
    }

    func pinStateDidChange(_ pin: PinWindow) {}

    // MARK: 命令

    func perform(_ cmd: PinCommand, on pin: PinWindow) {
        switch cmd {
        case .rotateLeft: pin.rotate(by: -90)
        case .rotateRight: pin.rotate(by: 90)
        case .rotateLeftFine: pin.rotate(by: -1)
        case .rotateRightFine: pin.rotate(by: 1)
        case .flipHorizontal: pin.state.flipH.toggle()
        case .flipVertical: pin.state.flipV.toggle()
        case .annotate:
            if let annotate { annotate(pin) } else { NSSound.beep() }
        case .togglePassthrough:
            pin.state.passthrough = true
            Toast.show("已开启鼠标穿透，按 ⇧F4 取消")
        case .copy:
            let targets = pin.isSelected && selectedPins.count > 1 ? [pin] : [pin]
            if let img = targets.first?.renderedImage(), output.copy(img) { Toast.show("已复制") }
        case .save:
            if pin.isSelected && selectedPins.count > 1 {
                export(selectedPins)
            } else if let img = pin.renderedImage() {
                output.saveWithPanel(img)
            }
        case .close:
            escape(settings.escAction, pin)
        case .destroy:
            escape(settings.shiftEscAction, pin)
        case .selectAll:
            selectAll()
        case .zoomIn:
            pin.setZoom(PinGeometry.nextZoom(pin.state.zoom, zoomIn: true))
        case .zoomOut:
            pin.setZoom(PinGeometry.nextZoom(pin.state.zoom, zoomIn: false))
        case .resetZoom:
            pin.setZoom(1)
        case .toggleThumbnail:
            pin.toggleThumbnail()
        }
    }

    private func escape(_ action: PinEscapeAction, _ pin: PinWindow) {
        let targets = pin.isSelected && selectedPins.count > 1 ? selectedPins : [pin]
        switch action {
        case .close: targets.forEach { close($0, record: true) }
        case .destroy: targets.forEach { close($0, record: false) }
        case .nothing: break
        }
    }

    func applyCrop(_ pin: PinWindow, viewRect: CGRect) {
        guard pin.state.rotation == 0, let rect = pin.pinView.contentPixelRect(fromView: viewRect),
              rect.width >= 1, rect.height >= 1 else {
            Toast.show("旋转后的贴图暂不支持裁剪，请先旋转回 0°")
            return
        }
        let scaleX = CGFloat(pin.currentImage?.width ?? 1) / pin.contentPointSize.width
        let newPoint = CGSize(width: rect.width / scaleX, height: rect.height / scaleX)
        let topLeft = CGPoint(x: pin.frame.minX + viewRect.minX, y: pin.frame.minY + viewRect.maxY)
        switch pin.content {
        case .image(let img, _):
            guard let cropped = img.cropping(to: rect) else { return }
            pin.replaceContent(.image(cropped, pointSize: newPoint))
        case .animated(let frames, let delays, _):
            let cropped = frames.compactMap { $0.cropping(to: rect) }
            pin.sourceData = nil
            pin.replaceContent(.animated(frames: cropped, delays: delays, pointSize: newPoint))
        case .color:
            return
        }
        let size = pin.desiredSize
        pin.setFrame(CGRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height).integral, display: true)
    }

    // MARK: 精确尺寸

    func promptSize(_ pin: PinWindow) {
        let field = NSTextField(string: "\(Int((pin.state.zoom * 100).rounded()))%")
        field.frame = NSRect(x: 0, y: 0, width: 220, height: 24)
        field.placeholderString = "如 150% 或 800x600"
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "设置贴图尺寸"
        alert.informativeText = "输入缩放比例（如 150%）或宽 × 高（point，如 800x600，按宽度等比缩放）。"
        alert.accessoryView = field
        alert.addButton(withTitle: "确定")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let text = field.stringValue.trimmingCharacters(in: .whitespaces).lowercased()
        if text.hasSuffix("%"), let v = Double(text.dropLast()), v > 0 {
            pin.setZoom(v / 100)
        } else if let x = text.firstIndex(where: { $0 == "x" || $0 == "×" || $0 == "*" }),
                  let w = Double(text[..<x].trimmingCharacters(in: .whitespaces)), w > 0 {
            pin.setZoom(w / Double(pin.contentPointSize.width))
        } else if let v = Double(text), v > 0 {
            pin.setZoom(v > 10 ? v / 100 : v)
        } else {
            Toast.show("无法识别的尺寸：\(text)")
        }
    }

    // MARK: 色卡

    func editColor(_ pin: PinWindow) {
        guard case .color(let c, let f) = pin.content else { return }
        let field = NSTextField(string: f.string(for: c))
        field.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "修改颜色"
        alert.informativeText = "支持 #RRGGBB、rgb()、hsl()、hsv() 等格式。"
        alert.accessoryView = field
        alert.addButton(withTitle: "确定")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let nc = ColorParser.parse(field.stringValue) else {
            Toast.show("无法识别的颜色值")
            return
        }
        pin.replaceContent(.color(nc, format: PinContentLoader.guessFormat(field.stringValue)))
    }

    func setColorFormat(_ pin: PinWindow, _ format: ColorFormat) {
        guard case .color(let c, _) = pin.content else { return }
        pin.replaceContent(.color(c, format: format))
    }

    // MARK: 右键菜单

    func contextMenu(for pin: PinWindow) -> NSMenu {
        PinMenuBuilder(manager: self, pin: pin).build()
    }

    func promptGroupName(title: String, initial: String = "") -> String? {
        let field = NSTextField(string: initial)
        field.frame = NSRect(x: 0, y: 0, width: 220, height: 24)
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.accessoryView = field
        alert.addButton(withTitle: "确定")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let s = field.stringValue.trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? nil : s
    }

    var outputController: OutputController { output }
}

extension PinContent {
    var isAnimatedContent: Bool {
        if case .animated = self { return true }
        return false
    }
}

extension Notification.Name {
    static let kkPinsDidChange = Notification.Name("kkPinsDidChange")
}
