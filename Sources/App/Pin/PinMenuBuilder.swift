import AppKit
import KKCore

/// 贴图右键菜单：提供全部操作。
@MainActor
struct PinMenuBuilder {
    let manager: PinManager
    let pin: PinWindow

    func build() -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        let multi = pin.isSelected && manager.selectedPins.count > 1
        let output = manager.outputController

        m.add("复制", key: "c", modifiers: .command) {
            if let img = pin.renderedImage(), output.copy(img) { Toast.show("已复制") }
        }
        m.add("复制为文件") {
            if let img = pin.renderedImage(), output.copyAsFile(img) { Toast.show("已复制为文件") }
        }
        m.add(multi ? "导出所选 \(manager.selectedPins.count) 张…" : "保存…", key: "s", modifiers: .command) {
            manager.perform(.save, on: pin)
        }
        m.add(multi ? "拼接所选贴图…" : "背景与拼图…") {
            let images = (multi ? manager.selectedPins : [pin]).compactMap { $0.renderedImage() }
            PhotoLayoutWindow.show(images, output: output, settings: manager.settingsModel)
        }
        m.add("保存可编辑工程…") { ShotProjectIO.save(pin: pin) }
        m.add("调整像素尺寸并复制…") {
            if let img = pin.renderedImage() { ImageActions.resize(img, output: output) }
        }
        m.add("分页打印…") {
            if let img = pin.renderedImage() { ImageActions.printPages(img) }
        }
        m.add("快速保存") {
            if let img = pin.renderedImage() { output.quickSave(img) }
        }
        m.add("分享…") {
            if let img = pin.renderedImage() { output.share(img, from: pin.pinView) }
        }
        if let ocr = manager.ocr {
            m.add("识别文字（OCR）") { if let img = pin.renderedImage() { ocr(img) } }
        }
        m.add("识别二维码 / 条码") { if let img = pin.renderedImage() { RecognitionRunner.barcodes(img) } }
        let commands = manager.settingsModel.settings.output.customCommands
        if !commands.isEmpty {
            m.submenu("自定义命令") { sub in
                for c in commands {
                    sub.add(c.name.isEmpty ? c.command : c.name) {
                        if let img = pin.renderedImage() { output.run(c, image: img) }
                    }
                }
            }
        }
        m.addItem(.separator())

        m.add("标注", key: " ") { manager.perform(.annotate, on: pin) }
        m.add("显示标注", state: pin.state.showAnnotations) { pin.state.showAnnotations.toggle() }
        m.addItem(.separator())

        m.submenu("缩放") { sub in
            for z in [0.25, 0.5, 0.75, 1, 1.5, 2, 3] {
                sub.add("\(Int(z * 100))%", state: abs(pin.state.zoom - z) < 0.001) { pin.setZoom(z) }
            }
            sub.addItem(.separator())
            sub.add("精确尺寸…") { manager.promptSize(pin) }
        }
        m.submenu("透明度") { sub in
            for o in [1.0, 0.9, 0.75, 0.5, 0.3] {
                sub.add("\(Int(o * 100))%", state: abs(pin.state.opacity - o) < 0.001) { pin.state.opacity = o }
            }
        }
        m.submenu("旋转与翻转") { sub in
            sub.add("逆时针旋转 90°", key: "1") { pin.rotate(by: -90) }
            sub.add("顺时针旋转 90°", key: "2") { pin.rotate(by: 90) }
            sub.add("逆时针旋转 1°") { pin.rotate(by: -1) }
            sub.add("顺时针旋转 1°") { pin.rotate(by: 1) }
            sub.add("水平翻转", key: "3") { pin.state.flipH.toggle() }
            sub.add("垂直翻转", key: "4") { pin.state.flipV.toggle() }
            sub.add("复位") {
                pin.state.flipH = false
                pin.state.flipV = false
                pin.rotate(by: -pin.state.rotation)
            }
        }
        m.submenu("滤镜") { sub in
            sub.add("灰度", state: pin.state.grayscale) { pin.state.grayscale.toggle() }
            sub.add("反色", state: pin.state.invert) { pin.state.invert.toggle() }
        }
        m.add("裁剪", enabled: pin.state.rotation == 0 && !pin.state.thumbnail) {
            pin.pinView.cropMode = true
            Toast.show("在贴图上拖出裁剪区域")
        }
        m.add("缩略图", state: pin.state.thumbnail) { pin.toggleThumbnail() }
        m.submenu("背景") { sub in
            for b in PinBackground.allCases {
                sub.add(b.title, state: pin.state.background == b) { pin.state.background = b }
            }
        }
        if case .color(_, let f) = pin.content {
            m.submenu("色卡") { sub in
                sub.add("修改颜色…") { manager.editColor(pin) }
                sub.addItem(.separator())
                for format in ColorFormat.allCases {
                    sub.add(format.title, state: f == format) { manager.setColorFormat(pin, format) }
                }
                sub.add("复制颜色值") {
                    if case .color(let c, let f) = pin.content {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(f.string(for: c), forType: .string)
                        Toast.show("已复制 \(f.string(for: c))")
                    }
                }
            }
        }
        if pin.isAnimated {
            m.submenu("播放速度") { sub in
                for s in [0.25, 0.5, 1, 1.5, 2, 4] {
                    sub.add("\(s)×", state: abs(pin.state.gifSpeed - s) < 0.001) { pin.state.gifSpeed = s }
                }
            }
        }
        m.addItem(.separator())

        m.add("置顶", state: pin.state.topmost) { pin.state.topmost.toggle() }
        m.add("鼠标穿透（⇧F4 取消）", key: "x") { manager.perform(.togglePassthrough, on: pin) }
        m.add("Solo（只显示此贴图）") { manager.solo(pin) }
        m.add("显示被隐藏的贴图", enabled: manager.hasTemporarilyHidden) { manager.showTemporarilyHidden() }
        m.submenu("分组") { sub in
            for g in manager.groups {
                sub.add("移到「\(g)」", state: pin.state.group == g) {
                    manager.move(multi ? manager.selectedPins : [pin], toGroup: g)
                }
            }
            sub.addItem(.separator())
            sub.add("新建分组并移入…") {
                if let name = manager.promptGroupName(title: "新建贴图分组"), manager.createGroup(name) {
                    manager.move(multi ? manager.selectedPins : [pin], toGroup: name)
                }
            }
        }
        m.add("全选贴图", key: "a", modifiers: .command) { manager.selectAll() }
        m.addItem(.separator())
        m.add(multi ? "关闭所选" : "关闭", key: "\u{1b}") { manager.perform(.close, on: pin) }
        m.add(multi ? "彻底销毁所选" : "彻底销毁", key: "\u{1b}", modifiers: .shift) { manager.perform(.destroy, on: pin) }
        return m
    }
}
