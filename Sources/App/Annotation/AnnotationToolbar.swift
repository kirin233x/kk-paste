import AppKit
import KKCore

/// 标注工具栏：工具按钮 + 样式区 + 撤销 / 重做 + 输出按钮。截图模式与贴图模式共用。
@MainActor
final class AnnotationToolbar: CaptureToolbar {
    struct Outputs {
        var project: (() -> Void)?
        var pin: (() -> Void)?
        var ocr: (() -> Void)?
        var share: ((NSView) -> Void)?
        var save: (() -> Void)?
        var copy: (() -> Void)?
        var cancel: (() -> Void)?
        var done: (() -> Void)?
    }

    private weak var controller: AnnotationController?
    private let settings: SettingsModel
    private let outputs: Outputs
    private let mainRow = NSStackView()
    private let styleRow = NSStackView()
    private var toolButtons: [AnnotationTool: NSButton] = [:]
    private var undoButton: NSButton?
    private var redoButton: NSButton?
    private var colorPanelTarget: ColorPanelRelay?
    private var actionTargets: [AnyObject] = []
    /// 尺寸变化后通知宿主重新布局。
    var onLayoutChange: (() -> Void)?

    init(controller: AnnotationController, settings: SettingsModel, outputs: Outputs) {
        self.controller = controller
        self.settings = settings
        self.outputs = outputs
        super.init(frame: .zero)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        for row in [mainRow, styleRow] {
            row.orientation = .horizontal
            row.spacing = 2
            row.alignment = .centerY
            stack.addArrangedSubview(row)
        }
        buildMainRow()
        rebuildStyleRow()
        controller.onStateChange = { [weak self] in self?.refresh() }
    }

    // MARK: 主行

    private func action(_ body: @escaping () -> Void) -> (AnyObject, Selector) {
        let t = BlockTarget(body)
        actionTargets.append(t)
        return (t, #selector(BlockTarget.fire))
    }

    private func makeButton(_ symbol: String, _ tip: String, _ body: @escaping () -> Void) -> NSButton {
        let (t, sel) = action(body)
        return CaptureToolbar.button(symbol: symbol, tip: tip, target: t, action: sel)
    }

    /// 贴图标注时的「拖动」按钮（不选任何工具）。
    private var panButton: NSButton?

    private func buildMainRow() {
        if outputs.done != nil {
            let b = makeButton("hand.raised", "拖动图片（H）：拖空白处移动图片，滚轮也可移动") { [weak self] in
                guard let c = self?.controller else { return }
                c.commitText()
                c.tool = nil
                self?.refresh()
            }
            b.setButtonType(.pushOnPushOff)
            panButton = b
            mainRow.addArrangedSubview(b)
            mainRow.addArrangedSubview(CaptureToolbar.separator())
        }
        let tools: [AnnotationTool] = [.rect, .ellipse, .line, .polyline, .arrow, .pen, .marker, .mosaic, .blur,
                                       .text, .counter, .magnifier, .spotlight, .blackout, .eraser, .select]
        for tool in tools {
            let b = makeButton(tool.symbol, tool.title) { [weak self] in self?.toggleTool(tool) }
            b.setButtonType(.pushOnPushOff)
            toolButtons[tool] = b
            mainRow.addArrangedSubview(b)
        }
        mainRow.addArrangedSubview(CaptureToolbar.separator())
        let u = makeButton("arrow.uturn.backward", "撤销（⌘Z）") { [weak self] in self?.controller?.performUndo() }
        let r = makeButton("arrow.uturn.forward", "重做（⇧⌘Z）") { [weak self] in self?.controller?.performRedo() }
        undoButton = u
        redoButton = r
        mainRow.addArrangedSubview(u)
        mainRow.addArrangedSubview(r)
        mainRow.addArrangedSubview(CaptureToolbar.separator())
        if let pin = outputs.pin { mainRow.addArrangedSubview(makeButton("pin", "贴到屏幕（F3）", pin)) }
        if let ocr = outputs.ocr { mainRow.addArrangedSubview(makeButton("text.viewfinder", "识别文字（⌘O）", ocr)) }
        if let share = outputs.share {
            var shareButton: NSButton?
            let b = makeButton("square.and.arrow.up", "分享") { if let v = shareButton { share(v) } }
            shareButton = b
            mainRow.addArrangedSubview(b)
        }
        if let project = outputs.project {
            mainRow.addArrangedSubview(makeButton("square.and.pencil", "保存可编辑工程…", project))
        }
        if let save = outputs.save { mainRow.addArrangedSubview(makeButton("square.and.arrow.down", "保存（⌘S）", save)) }
        if let cancel = outputs.cancel { mainRow.addArrangedSubview(makeButton("xmark", "关闭（Esc）", cancel)) }
        if let copy = outputs.copy { mainRow.addArrangedSubview(makeButton("checkmark", "复制（Space / Enter）", copy)) }
        if let done = outputs.done { mainRow.addArrangedSubview(makeButton("checkmark.circle", "完成标注（Space）", done)) }
    }

    private func toggleTool(_ tool: AnnotationTool) {
        guard let c = controller else { return }
        c.commitText()
        c.tool = (c.tool == tool) ? nil : tool
        refresh()
    }

    func refresh() {
        guard let c = controller else { return }
        for (tool, b) in toolButtons { b.state = c.tool == tool ? .on : .off }
        for (tool, b) in toolButtons {
            b.contentTintColor = c.tool == tool ? ChromeView.accent : nil
        }
        panButton?.state = c.tool == nil ? .on : .off
        panButton?.contentTintColor = c.tool == nil ? ChromeView.accent : nil
        undoButton?.isEnabled = c.canUndo
        redoButton?.isEnabled = c.canRedo
        rebuildStyleRow()
    }

    // MARK: 样式行

    private var styleSignature = ""

    private func rebuildStyleRow() {
        guard let c = controller else { return }
        let target = c.styleTargetTool
        let style = c.displayedStyle
        // 只在“结构”变化时重建样式行；滑块拖动产生的数值变化不重建，否则正在拖动的滑块会被移除
        let sig = Self.structuralSignature(tool: target, style: style, paletteCount: settings.settings.annotation.palette.count)
            + "|" + c.selection.map(\.uuidString).sorted().joined(separator: ",")
        guard sig != styleSignature else {
            updatePresetDots(style)
            return
        }
        styleSignature = sig
        styleRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        presetDots.removeAll()
        actionTargets.removeAll { ($0 as? BlockTarget)?.isStyle == true }
        guard let tool = target, tool != .blackout else {
            styleRow.isHidden = true
            needsLayout = true
            onLayoutChange?()
            return
        }
        styleRow.isHidden = false
        let usesColor = ![.mosaic, .blur, .eraser, .spotlight].contains(tool)
        if usesColor { addPalette(style) }
        switch tool {
        case .rect, .ellipse, .line, .polyline, .arrow, .pen:
            addWidthControls(style)
            addDashPopup(style)
            if tool == .rect || tool == .ellipse { addFillToggle(style) }
            if tool == .rect { addSlider("圆角", value: style.cornerRadius, range: 0...80) { s, v in s.cornerRadius = v } }
            if tool == .arrow { addArrowControls(style) }
        case .blackout: break
        case .spotlight:
            addSlider("暗度", value: style.dimming, range: 5...95) { s, v in s.dimming = v }
            addSlider("圆角", value: style.cornerRadius, range: 0...80) { s, v in s.cornerRadius = v }
        case .marker:
            addAreaShape(style)
            if style.areaShape == .freehand {
                let check = NSButton(checkboxWithTitle: "吸附文字行", target: nil, action: nil)
                check.controlSize = .small
                check.state = style.alignMarker ? .on : .off
                let (target, action) = styleAction { $0.alignMarker.toggle() }
                check.target = target
                check.action = action
                styleRow.addArrangedSubview(check)
            }
            addSlider("粗细", value: style.lineWidth, range: 4...60) { s, v in s.lineWidth = v }
        case .mosaic:
            addAreaShape(style)
            addSlider("块大小", value: style.mosaicBlock, range: 4...60) { s, v in s.mosaicBlock = v }
            if style.areaShape == .freehand { addSlider("笔宽", value: style.lineWidth, range: 6...120) { s, v in s.lineWidth = v } }
        case .blur:
            addAreaShape(style)
            addSlider("强度", value: style.blurRadius, range: 2...60) { s, v in s.blurRadius = v }
            if style.areaShape == .freehand { addSlider("笔宽", value: style.lineWidth, range: 6...120) { s, v in s.lineWidth = v } }
        case .eraser:
            addAreaShape(style)
            if style.areaShape == .freehand { addSlider("笔宽", value: style.lineWidth, range: 6...120) { s, v in s.lineWidth = v } }
        case .text:
            addFontControls(style)
        case .counter:
            addCounterControls(style)
        case .magnifier:
            addSlider("倍数", value: style.magnification, range: 1.5...6) { s, v in s.magnification = (v * 2).rounded() / 2 }
            addSlider("线宽", value: style.lineWidth, range: 1...10) { s, v in s.lineWidth = v }
        case .select:
            break
        }
        needsLayout = true
        layoutSubtreeIfNeeded()
        onLayoutChange?()
    }

    private var presetDots: [(width: Double, button: NSButton)] = []

    static func structuralSignature(tool: AnnotationTool?, style s: AnnotationStyle, paletteCount: Int) -> String {
        [tool?.rawValue ?? "-", s.areaShape.rawValue, s.fill == nil ? "nofill" : "fill",
         s.textStrokeWidth > 0 ? "stroke" : "nostroke", s.textBackground == nil ? "nobg" : "bg",
         "\(s.color.r),\(s.color.g),\(s.color.b)", s.dash.rawValue, s.arrowHead.rawValue, s.arrowEnds.rawValue,
         s.counterStyle.rawValue, s.alignMarker ? "align" : "free", s.fontName, "\(paletteCount)"].joined(separator: "|")
    }

    private func updatePresetDots(_ style: AnnotationStyle) {
        for (w, b) in presetDots {
            b.image = Self.dotImage(diameter: min(16, max(3, CGFloat(w))), selected: abs(style.lineWidth - w) < 0.01)
        }
    }

    private func styleAction(_ body: @escaping (inout AnnotationStyle) -> Void) -> (AnyObject, Selector) {
        let t = BlockTarget { [weak self] in self?.controller?.updateStyle(body) }
        t.isStyle = true
        actionTargets.append(t)
        return (t, #selector(BlockTarget.fire))
    }

    private func addPalette(_ style: AnnotationStyle) {
        for color in settings.settings.annotation.palette {
            let sw = ColorSwatch(color: color, selected: color.r == style.color.r && color.g == style.color.g && color.b == style.color.b)
            sw.onClick = { [weak self] in
                let alpha = self?.controller?.displayedStyle.color.a ?? 255
                self?.controller?.updateStyle { s in s.color = RGBAColor(r: color.r, g: color.g, b: color.b, a: alpha) }
            }
            sw.onScroll = { [weak self] up in
                self?.controller?.updateStyle { s in
                    let a = Int(s.color.a) + (up ? 15 : -15)
                    s.color.a = UInt8(min(255, max(20, a)))
                }
                if let a = self?.controller?.displayedStyle.color.a { Toast.show("不透明度 \(Int(Double(a) / 2.55))%", duration: 0.5) }
            }
            styleRow.addArrangedSubview(sw)
        }
        let more = makeButton("paintpalette", "更多颜色…") { [weak self] in self?.openColorPanel() }
        more.actionTargetTag()
        styleRow.addArrangedSubview(more)
        styleRow.addArrangedSubview(CaptureToolbar.separator())
    }

    private func openColorPanel() {
        guard let c = controller else { return }
        showColorPanel(initial: c.displayedStyle.color) { s, color in s.color = color }
    }

    /// 打开共享颜色面板并把它绑定到 apply。
    /// 先解除旧绑定再设置初始颜色：设置 panel.color 会立即触发一次 action，
    /// 否则会把这个颜色写进上一次绑定的属性（例如把背景色写成文字颜色）。
    private func showColorPanel(initial: RGBAColor, apply: @escaping (inout AnnotationStyle, RGBAColor) -> Void) {
        let panel = NSColorPanel.shared
        panel.setTarget(nil)
        panel.setAction(nil)
        panel.showsAlpha = true
        panel.isContinuous = true
        panel.color = initial.nsColor
        let relay = ColorPanelRelay { [weak self] color in
            self?.controller?.updateStyle { s in apply(&s, RGBAColor(nsColor: color)) }
        }
        colorPanelTarget = relay
        panel.setTarget(relay)
        panel.setAction(#selector(ColorPanelRelay.changed(_:)))
        panel.level = .popUpMenu
        panel.orderFrontRegardless()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { detachColorPanel() }
    }

    /// 工具栏消失时解除颜色面板绑定并关闭面板，避免面板继续改写已结束会话的样式。
    func detachColorPanel() {
        guard colorPanelTarget != nil else { return }
        let panel = NSColorPanel.shared
        panel.setTarget(nil)
        panel.setAction(nil)
        colorPanelTarget = nil
        panel.orderOut(nil)
    }

    private func addWidthControls(_ style: AnnotationStyle) {
        for w in settings.settings.annotation.penPresets.prefix(5) {
            let b = NSButton(title: "", target: nil, action: nil)
            let (t, sel) = styleAction { s in s.lineWidth = w }
            b.target = t
            b.action = sel
            b.image = Self.dotImage(diameter: min(16, max(3, CGFloat(w))), selected: abs(style.lineWidth - w) < 0.01)
            b.isBordered = false
            b.toolTip = "笔尖 \(Int(w))"
            b.translatesAutoresizingMaskIntoConstraints = false
            b.widthAnchor.constraint(equalToConstant: 22).isActive = true
            presetDots.append((w, b))
            styleRow.addArrangedSubview(b)
        }
        addSlider("粗细", value: style.lineWidth, range: 1...40) { s, v in s.lineWidth = v.rounded() }
    }

    static func dotImage(diameter: CGFloat, selected: Bool) -> NSImage {
        NSImage(size: NSSize(width: 18, height: 18), flipped: false) { r in
            if selected {
                ChromeView.accent.withAlphaComponent(0.25).setFill()
                NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
            }
            NSColor.labelColor.setFill()
            NSBezierPath(ovalIn: NSRect(x: r.midX - diameter / 2, y: r.midY - diameter / 2, width: diameter, height: diameter)).fill()
            return true
        }
    }

    private func addSlider(_ title: String, value: Double, range: ClosedRange<Double>,
                           apply: @escaping (inout AnnotationStyle, Double) -> Void) {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 11)
        let slider = NSSlider(value: value, minValue: range.lowerBound, maxValue: range.upperBound, target: nil, action: nil)
        slider.controlSize = .small
        slider.isContinuous = true
        slider.translatesAutoresizingMaskIntoConstraints = false
        slider.widthAnchor.constraint(equalToConstant: 80).isActive = true
        let t = BlockTarget { }
        t.isStyle = true
        t.sliderBody = { [weak self] v in self?.controller?.updateStyle { s in apply(&s, v) } }
        actionTargets.append(t)
        slider.target = t
        slider.action = #selector(BlockTarget.slider(_:))
        styleRow.addArrangedSubview(label)
        styleRow.addArrangedSubview(slider)
    }

    private func addPopup<T: CaseIterable & Equatable>(_ options: [T], selected: T, title: (T) -> String,
                                                        apply: @escaping (inout AnnotationStyle, T) -> Void) {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.controlSize = .small
        popup.font = .systemFont(ofSize: 11)
        for o in options { popup.addItem(withTitle: title(o)) }
        if let i = options.firstIndex(of: selected) { popup.selectItem(at: i) }
        let t = BlockTarget { }
        t.isStyle = true
        t.popupBody = { [weak self] idx in
            guard options.indices.contains(idx) else { return }
            self?.controller?.updateStyle { s in apply(&s, options[idx]) }
        }
        actionTargets.append(t)
        popup.target = t
        popup.action = #selector(BlockTarget.popup(_:))
        styleRow.addArrangedSubview(popup)
    }

    private func addDashPopup(_ style: AnnotationStyle) {
        addPopup(Array(DashStyle.allCases), selected: style.dash, title: { $0.title }) { s, v in s.dash = v }
    }

    private func addFillToggle(_ style: AnnotationStyle) {
        let check = NSButton(checkboxWithTitle: "填充", target: nil, action: nil)
        check.controlSize = .small
        check.font = .systemFont(ofSize: 11)
        check.state = style.fill == nil ? .off : .on
        let (t, sel) = styleAction { s in
            if s.fill == nil {
                var c = s.color
                c.a = min(c.a, 90)
                s.fill = c
            } else {
                s.fill = nil
            }
        }
        check.target = t
        check.action = sel
        styleRow.addArrangedSubview(check)
    }

    private func addArrowControls(_ style: AnnotationStyle) {
        addPopup(Array(ArrowHead.allCases), selected: style.arrowHead, title: { $0.title }) { s, v in s.arrowHead = v }
        addSlider("弯曲", value: style.bend, range: -1...1) { s, v in s.bend = abs(v) < 0.05 ? 0 : v }
        addPopup(Array(ArrowEnds.allCases), selected: style.arrowEnds, title: { $0.title }) { s, v in s.arrowEnds = v }
    }

    private func addAreaShape(_ style: AnnotationStyle) {
        addPopup(Array(AreaShape.allCases), selected: style.areaShape, title: { $0.title }) { s, v in s.areaShape = v }
    }

    private func addFontControls(_ style: AnnotationStyle) {
        let families = ["系统字体"] + NSFontManager.shared.availableFontFamilies
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.controlSize = .small
        popup.font = .systemFont(ofSize: 11)
        popup.addItems(withTitles: families)
        let currentFamily = style.fontName.isEmpty ? "系统字体" : (NSFont(name: style.fontName, size: 12)?.familyName ?? "系统字体")
        popup.selectItem(withTitle: currentFamily)
        popup.translatesAutoresizingMaskIntoConstraints = false
        popup.widthAnchor.constraint(lessThanOrEqualToConstant: 140).isActive = true
        let t = BlockTarget { }
        t.isStyle = true
        t.popupBody = { [weak self] idx in
            let name = idx == 0 ? "" : (NSFontManager.shared.font(withFamily: families[idx], traits: [], weight: 5, size: 12)?.fontName
                ?? NSFont(name: families[idx], size: 12)?.fontName ?? families[idx])
            self?.controller?.updateStyle { s in s.fontName = name }
        }
        actionTargets.append(t)
        popup.target = t
        popup.action = #selector(BlockTarget.popup(_:))
        styleRow.addArrangedSubview(popup)
        addFontSizePopup(style)
        let stroke = NSButton(checkboxWithTitle: "描边", target: nil, action: nil)
        stroke.controlSize = .small
        stroke.font = .systemFont(ofSize: 11)
        stroke.state = style.textStrokeWidth > 0 ? .on : .off
        let (st, ssel) = styleAction { s in
            if s.textStrokeWidth > 0 {
                s.textStrokeWidth = 0
            } else {
                s.textStrokeWidth = 2
                s.textStrokeColor = AnnotationRenderer.isLight(s.color) ? RGBAColor(r: 0, g: 0, b: 0) : RGBAColor(r: 255, g: 255, b: 255)
            }
        }
        stroke.target = st
        stroke.action = ssel
        styleRow.addArrangedSubview(stroke)
        if style.textStrokeWidth > 0 {
            addSlider("描边宽", value: style.textStrokeWidth, range: 1...8) { s, v in s.textStrokeWidth = v.rounded() }
            addColorWell(style.textStrokeColor ?? RGBAColor(r: 255, g: 255, b: 255)) { s, c in s.textStrokeColor = c }
        }
        let bg = NSButton(checkboxWithTitle: "背景", target: nil, action: nil)
        bg.controlSize = .small
        bg.font = .systemFont(ofSize: 11)
        bg.state = style.textBackground == nil ? .off : .on
        let (bt, bsel) = styleAction { s in
            s.textBackground = s.textBackground == nil
                ? (AnnotationRenderer.isLight(s.color) ? RGBAColor(r: 0, g: 0, b: 0, a: 200) : RGBAColor(r: 255, g: 255, b: 255, a: 230))
                : nil
        }
        bg.target = bt
        bg.action = bsel
        styleRow.addArrangedSubview(bg)
        if let bgColor = style.textBackground {
            addColorWell(bgColor) { s, c in s.textBackground = c }
        }
    }

    private func addFontSizePopup(_ style: AnnotationStyle) {
        var sizes: [Double] = [10, 12, 14, 16, 18, 20, 22, 24, 28, 32, 36, 42, 48, 56, 64, 72, 96, 120]
        let current = style.fontSize.rounded()
        if !sizes.contains(current) { sizes.append(current); sizes.sort() }
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.controlSize = .small
        popup.font = .systemFont(ofSize: 11)
        popup.addItems(withTitles: sizes.map { "\(Int($0)) 号" })
        popup.selectItem(at: sizes.firstIndex(of: current) ?? 0)
        popup.toolTip = "字号"
        let t = BlockTarget { }
        t.isStyle = true
        t.popupBody = { [weak self] idx in
            guard sizes.indices.contains(idx) else { return }
            self?.controller?.updateStyle { s in s.fontSize = sizes[idx] }
        }
        actionTargets.append(t)
        popup.target = t
        popup.action = #selector(BlockTarget.popup(_:))
        styleRow.addArrangedSubview(popup)
    }

    private func addColorWell(_ color: RGBAColor, apply: @escaping (inout AnnotationStyle, RGBAColor) -> Void) {
        let sw = ColorSwatch(color: color, selected: false)
        sw.onClick = { [weak self] in self?.showColorPanel(initial: color, apply: apply) }
        styleRow.addArrangedSubview(sw)
    }

    private func addCounterControls(_ style: AnnotationStyle) {
        addPopup(Array(CounterStyle.allCases), selected: style.counterStyle, title: { $0.title }) { s, v in s.counterStyle = v }
        addSlider("大小", value: style.fontSize, range: 8...60) { s, v in s.fontSize = v.rounded() }
        let label = NSTextField(labelWithString: "下一个：\(controller?.doc.nextCounter ?? 1)")
        label.font = .systemFont(ofSize: 11)
        styleRow.addArrangedSubview(label)
        let stepper = NSStepper()
        stepper.minValue = 0
        stepper.maxValue = 999
        stepper.integerValue = controller?.doc.nextCounter ?? 1
        stepper.controlSize = .small
        let t = BlockTarget { }
        t.isStyle = true
        t.sliderBody = { [weak self] v in
            self?.controller?.setNextCounter(Int(v))
            label.stringValue = "下一个：\(Int(v))"
        }
        actionTargets.append(t)
        stepper.target = t
        stepper.action = #selector(BlockTarget.slider(_:))
        styleRow.addArrangedSubview(stepper)
    }
}

/// 色块按钮：点击选择，滚轮调透明度。
final class ColorSwatch: NSView {
    let color: RGBAColor
    let selected: Bool
    var onClick: (() -> Void)?
    var onScroll: ((Bool) -> Void)?

    init(color: RGBAColor, selected: Bool) {
        self.color = color
        self.selected = selected
        super.init(frame: NSRect(x: 0, y: 0, width: 18, height: 18))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 18).isActive = true
        heightAnchor.constraint(equalToConstant: 18).isActive = true
        toolTip = ColorFormat.hex.string(for: color) + "（滚轮调透明度）"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 2, dy: 2)
        let path = NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3)
        color.nsColor.setFill()
        path.fill()
        (selected ? ChromeView.accent : NSColor.separatorColor).setStroke()
        path.lineWidth = selected ? 2 : 1
        path.stroke()
    }

    override func mouseDown(with event: NSEvent) { onClick?() }

    override func scrollWheel(with event: NSEvent) {
        let dy = event.scrollingDeltaY
        if abs(dy) > 0.3 { onScroll?(dy > 0) }
    }
}

final class BlockTarget: NSObject {
    let body: () -> Void
    var isStyle = false
    var sliderBody: ((Double) -> Void)?
    var popupBody: ((Int) -> Void)?

    init(_ body: @escaping () -> Void) { self.body = body }

    @objc func fire() { body() }
    @objc func slider(_ sender: NSControl) { sliderBody?(sender.doubleValue) }
    @objc func popup(_ sender: NSPopUpButton) { popupBody?(sender.indexOfSelectedItem) }
}

final class ColorPanelRelay: NSObject {
    let body: (NSColor) -> Void
    init(_ body: @escaping (NSColor) -> Void) { self.body = body }
    @objc func changed(_ sender: NSColorPanel) { body(sender.color) }
}

private extension NSButton {
    func actionTargetTag() {}
}
