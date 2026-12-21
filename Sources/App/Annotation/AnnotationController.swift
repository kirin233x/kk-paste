import AppKit
import KKCore

/// 承载标注的宿主（截图 overlay 或贴图）。
@MainActor
protocol AnnotationHost: AnyObject {
    /// 用于放置文本编辑框、触发重绘的视图。
    var annotationView: NSView { get }
    func viewPoint(fromPixel p: CGPoint) -> CGPoint
    func pixelPoint(fromView p: CGPoint) -> CGPoint
    /// 每个视图 point 对应多少像素（用于容差、控制点大小、文字编辑字号）。
    var pixelsPerPoint: CGFloat { get }
    /// 允许标注的像素区域（截图为选区，贴图为整张图）。
    var annotationBounds: CGRect { get }
    func annotationsDidChange()
}

/// 标注交互：创建、选择、移动、变形、旋转、改样式、删除、撤销重做、文本编辑。
@MainActor
final class AnnotationController: NSObject, NSTextViewDelegate {
    weak var host: AnnotationHost?
    let renderer: AnnotationRenderer
    private(set) var doc = AnnotationDocument()
    private var undo = UndoStack<AnnotationDocument>()
    private let settingsModel: SettingsModel

    /// 当前工具；nil 表示没有选择工具（截图模式下此时鼠标用于调整选区）。
    var tool: AnnotationTool? {
        didSet {
            if tool != .polyline { finishPolyline() }
            if tool != oldValue && tool != .select && tool != nil { selection.removeAll() }
            onStateChange?()
            host?.annotationsDidChange()
        }
    }
    private(set) var selection = Set<UUID>()
    /// 状态变化（工具、选中、撤销可用性）通知工具栏刷新。
    var onStateChange: (() -> Void)?

    private enum Drag {
        case creating(Annotation, start: CGPoint)
        case moving(start: CGPoint, originals: [UUID: Annotation])
        case handle(UUID, AnnotationGeometry.Handle, original: Annotation)
        case marquee(start: CGPoint, current: CGPoint)
    }
    private var drag: Drag?
    private var dragStartDoc: AnnotationDocument?
    private var polyline: Annotation?

    private var textView: AnnotationTextView?
    private var editingID: UUID?
    private var editingOrigin: CGPoint = .zero
    private var editorTopLeft: CGPoint = .zero

    init(baseImage: CGImage?, settings: SettingsModel) {
        renderer = AnnotationRenderer(baseImage: baseImage)
        settingsModel = settings
        super.init()
        doc.nextCounter = settings.settings.annotation.counterStart
    }

    /// 清空全部标注与编辑状态（截图界面右键重新选区时）。
    func reset() {
        textView?.removeFromSuperview()
        textView = nil
        editingID = nil
        drag = nil
        dragStartDoc = nil
        polyline = nil
        selection.removeAll()
        let next = settingsModel.settings.annotation.counterStart
        doc = AnnotationDocument()
        doc.nextCounter = next
        undo.clear()
        tool = nil
        onStateChange?()
        host?.annotationsDidChange()
    }

    // MARK: 样式

    func style(for tool: AnnotationTool) -> AnnotationStyle {
        settingsModel.settings.annotation.toolStyles[tool.rawValue] ?? AnnotationStyle.defaults(for: tool)
    }

    /// 修改当前工具（及选中对象）的样式。每种工具各自记住上次使用的样式。
    func updateStyle(_ body: (inout AnnotationStyle) -> Void) {
        if !selection.isEmpty {
            let before = doc
            for id in selection {
                doc.update(id) { body(&$0.style) }
            }
            if doc != before { undo.record(before) }
            if let first = selection.first, let a = doc.items.first(where: { $0.id == first }) {
                settingsModel.update { $0.annotation.toolStyles[a.tool.rawValue] = a.style }
            }
        } else if let tool, tool != .select {
            var s = style(for: tool)
            body(&s)
            settingsModel.update { $0.annotation.toolStyles[tool.rawValue] = s }
        }
        if let tv = textView {
            applyEditorStyle(tv, style: currentEditingStyle)
        }
        onStateChange?()
        host?.annotationsDidChange()
    }

    /// 工具栏显示的样式：有选中对象时显示其样式，否则显示当前工具样式。
    var displayedStyle: AnnotationStyle {
        if let first = selection.first, let a = doc.items.first(where: { $0.id == first }) { return a.style }
        if let tool, tool != .select { return style(for: tool) }
        return AnnotationStyle()
    }

    /// 工具栏样式区针对的工具。
    var styleTargetTool: AnnotationTool? {
        if let first = selection.first, let a = doc.items.first(where: { $0.id == first }) { return a.tool }
        return tool == .select ? nil : tool
    }

    // MARK: 撤销

    var canUndo: Bool { undo.canUndo }
    var canRedo: Bool { undo.canRedo }
    var isEmpty: Bool { doc.items.isEmpty }

    @discardableResult
    func performUndo() -> Bool {
        commitText()
        guard let prev = undo.undo(current: doc) else { return false }
        doc = prev
        selection = selection.filter { doc.index(of: $0) != nil }
        changed()
        return true
    }

    @discardableResult
    func performRedo() -> Bool {
        commitText()
        guard let next = undo.redo(current: doc) else { return false }
        doc = next
        changed()
        return true
    }

    private func mutate(_ body: (inout AnnotationDocument) -> Void) {
        let before = doc
        body(&doc)
        if doc != before { undo.record(before) }
        changed()
    }

    private func changed() {
        onStateChange?()
        host?.annotationsDidChange()
    }

    /// 取消选中（不改动文档）。
    func clearSelection() {
        guard !selection.isEmpty else { return }
        selection.removeAll()
        changed()
    }

    func deleteSelection() {
        guard !selection.isEmpty else { return }
        let ids = selection
        mutate { $0.remove(ids) }
        selection.removeAll()
        changed()
    }

    func setNextCounter(_ n: Int) {
        doc.nextCounter = max(0, n)
        settingsModel.update { $0.annotation.counterStart = max(0, n) }
        changed()
    }

    func replaceDocument(_ d: AnnotationDocument) {
        doc = d
        undo.clear()
        selection.removeAll()
        changed()
    }

    // MARK: 命中

    // 命中容差（屏幕 point 换算成像素）：放宽一些，细线条也容易抓住
    private var tolerance: CGFloat { 7 * (host?.pixelsPerPoint ?? 1) }
    private var handleRadius: CGFloat { 8 * (host?.pixelsPerPoint ?? 1) }

    /// 该点是否落在某个标注或选中标注的控制点上（用于光标和截图选区锁定）。
    /// 在 p 按下时是否会抓起已有标注（手柄或标注本体），用于光标与事件分派。
    func hitsAnnotation(at p: CGPoint) -> Bool {
        if handleHit(at: p) != nil { return true }
        if let tool, tool.drawsOverExisting { return false }
        return topmost(at: p) != nil
    }

    private func topmost(at p: CGPoint) -> Annotation? {
        doc.items.last { AnnotationGeometry.hitTest($0, point: p, tolerance: tolerance, textSize: AnnotationRenderer.sizeHint($0)) }
    }

    private func handleHit(at p: CGPoint) -> (UUID, AnnotationGeometry.Handle)? {
        guard selection.count == 1, let id = selection.first, let a = doc.items.first(where: { $0.id == id }) else { return nil }
        let base = AnnotationGeometry.baseBounds(a, textSize: AnnotationRenderer.sizeHint(a))
        let center = CGPoint(x: base.midX, y: base.midY)
        for (h, pt) in AnnotationGeometry.handles(a, textSize: AnnotationRenderer.sizeHint(a)) {
            var q = pt
            if a.rotation != 0 && a.supportsRotation { q = AnnotationGeometry.rotate(pt, around: center, by: a.rotation) }
            if hypot(q.x - p.x, q.y - p.y) <= handleRadius { return (id, h) }
        }
        return nil
    }

    /// 截图模式下判断该点是否应交给标注处理（有工具，或点中了已有标注）。
    func wantsMouse(at p: CGPoint) -> Bool {
        if textView != nil { return true }
        if let tool, tool != .select { return true }
        if handleHit(at: p) != nil { return true }
        if tool == .select { return true }
        return topmost(at: p) != nil
    }

    private func clamp(_ p: CGPoint) -> CGPoint {
        guard let b = host?.annotationBounds else { return p }
        return CGPoint(x: min(max(p.x, b.minX), b.maxX), y: min(max(p.y, b.minY), b.maxY))
    }

    // MARK: 鼠标

    func mouseDown(_ p: CGPoint, event: NSEvent) {
        if textView != nil {
            commitText()
            return
        }
        dragStartDoc = doc
        let cmd = event.modifierFlags.contains(.command)

        if let poly = polyline {
            if event.clickCount >= 2 {
                finishPolyline()
            } else {
                var a = poly
                a.points[a.points.count - 1] = clamp(p)
                a.points.append(clamp(p))
                polyline = a
                changed()
            }
            return
        }

        if let (id, h) = handleHit(at: p), let a = doc.items.first(where: { $0.id == id }) {
            drag = .handle(id, h, original: a)
            return
        }

        // 点中已有标注时选中 / 移动它（即使当前选着形状工具），在空白处才创建新标注。
        // 橡皮擦、马赛克等叠加类工具例外：它们就是要在已有标注上画，按下时总是新建（⌘ 仍可选中）。
        let drawsOver = tool?.drawsOverExisting == true && !cmd
        let hit = drawsOver ? nil : topmost(at: p)
        let selecting = hit != nil || tool == nil || tool == .select || cmd
        if let hit, selecting {
            if event.clickCount == 2, hit.tool == .text {
                beginEditing(existing: hit)
                return
            }
            if cmd {
                if selection.contains(hit.id) { selection.remove(hit.id) } else { selection.insert(hit.id) }
            } else if !selection.contains(hit.id) {
                selection = [hit.id]
            }
            let originals = Dictionary(uniqueKeysWithValues: doc.items.filter { selection.contains($0.id) }.map { ($0.id, $0) })
            drag = .moving(start: p, originals: originals)
            changed()
            return
        }

        guard let tool, tool != .select else {
            selection.removeAll()
            drag = .marquee(start: p, current: p)
            changed()
            return
        }
        selection.removeAll()
        let start = clamp(p)
        let style = style(for: tool)
        switch tool {
        case .text:
            beginEditing(at: start, style: style)
        case .counter:
            var a = Annotation(tool: .counter, style: style, points: [start], counterValue: doc.nextCounter)
            if style.counterStyle == .leader { a.points.append(start) }
            drag = .creating(a, start: start)
        case .polyline:
            polyline = Annotation(tool: .polyline, style: style, points: [start, start])
        case .pen:
            drag = .creating(Annotation(tool: .pen, style: style, points: [start]), start: start)
        case .marker, .mosaic, .blur, .eraser:
            // 注意：多个模式后的 where 只作用于最后一个模式，所以这里显式判断形状
            let points = style.areaShape == .freehand ? [start] : [start, start]
            drag = .creating(Annotation(tool: tool, style: style, points: points), start: start)
        case .magnifier:
            drag = .creating(Annotation(tool: .magnifier, style: style, points: [start, start, start]), start: start)
        default:
            drag = .creating(Annotation(tool: tool, style: style, points: [start, start]), start: start)
        }
        changed()
    }

    func mouseMoved(_ p: CGPoint) {
        guard var poly = polyline else { return }
        poly.points[poly.points.count - 1] = clamp(p)
        polyline = poly
        host?.annotationsDidChange()
    }

    func mouseDragged(_ p: CGPoint, event: NSEvent) {
        let shift = event.modifierFlags.contains(.shift)
        let option = event.modifierFlags.contains(.option)
        switch drag {
        case .creating(var a, let start):
            let q = clamp(p)
            switch a.tool {
            case .pen:
                if let last = a.points.last, hypot(last.x - q.x, last.y - q.y) >= 1 { a.points.append(q) }
            case .marker, .mosaic, .blur, .eraser:
                if a.style.areaShape == .freehand {
                    if let last = a.points.last, hypot(last.x - q.x, last.y - q.y) >= 1 { a.points.append(q) }
                } else {
                    let (p0, p1) = AnnotationGeometry.constrainedRect(from: start, to: q, square: shift, fromCenter: option)
                    a.points[0] = p0
                    a.points[1] = p1
                }
            case .line, .arrow:
                a.points[1] = shift ? AnnotationGeometry.snap45(from: start, to: q) : q
            case .counter:
                if a.points.count > 1 { a.points[1] = q } else { a.points[0] = q }
            case .magnifier:
                let (p0, p1) = AnnotationGeometry.constrainedRect(from: start, to: q, square: true, fromCenter: option)
                a.points[0] = p0
                a.points[1] = p1
            default:
                let (p0, p1) = AnnotationGeometry.constrainedRect(from: start, to: q, square: shift, fromCenter: option)
                a.points[0] = p0
                a.points[1] = p1
            }
            drag = .creating(a, start: start)
        case .moving(let start, let originals):
            var d = CGVector(dx: p.x - start.x, dy: p.y - start.y)
            if shift {
                if abs(d.dx) > abs(d.dy) { d.dy = 0 } else { d.dx = 0 }
            }
            for (id, orig) in originals {
                doc.update(id) { $0 = AnnotationGeometry.move(orig, by: d) }
            }
        case .handle(let id, let h, let original):
            let updated = AnnotationGeometry.drag(h, of: original, to: p, square: shift, fromCenter: option,
                                                   textSize: AnnotationRenderer.sizeHint(original))
            doc.update(id) { $0 = updated }
        case .marquee(let start, _):
            drag = .marquee(start: start, current: p)
        case nil:
            return
        }
        host?.annotationsDidChange()
    }

    func mouseUp(_ p: CGPoint, event: NSEvent) {
        defer {
            drag = nil
            dragStartDoc = nil
            changed()
        }
        switch drag {
        case .creating(var a, _):
            guard isMeaningful(a) else { return }
            if a.tool == .marker, a.style.alignMarker, !event.modifierFlags.contains(.option),
               let image = renderer.baseImage, let host {
                a = Highlighter.aligned(a, image: image, bounds: host.annotationBounds)
            }
            if a.tool == .magnifier { a.points[2] = magnifierTarget(for: a) }
            let before = doc
            doc.items.append(a)
            if a.tool == .counter { doc.nextCounter += 1 }
            undo.record(before)
            selection = [a.id]
        case .marquee(let start, let current):
            let r = CGRect(x: min(start.x, current.x), y: min(start.y, current.y),
                           width: abs(current.x - start.x), height: abs(current.y - start.y))
            if r.width > 2 || r.height > 2 {
                selection = Set(doc.items.filter { AnnotationGeometry.intersects($0, rect: r, textSize: AnnotationRenderer.sizeHint($0)) }.map(\.id))
            }
        case .moving, .handle:
            if let before = dragStartDoc, before != doc { undo.record(before) }
        case nil:
            break
        }
    }

    private func isMeaningful(_ a: Annotation) -> Bool {
        let minSize = 2 * (host?.pixelsPerPoint ?? 1)
        switch a.tool {
        case .counter, .text: return true
        case .pen: return !a.points.isEmpty
        case .line, .arrow:
            return hypot(a.points[1].x - a.points[0].x, a.points[1].y - a.points[0].y) >= minSize
        default:
            if a.isFreehandArea { return !a.points.isEmpty }
            let r = a.twoPointRect
            return r.width >= minSize && r.height >= minSize
        }
    }

    private func magnifierTarget(for a: Annotation) -> CGPoint {
        let src = a.twoPointRect
        let r = AnnotationGeometry.magnifierRadius(a)
        var c = CGPoint(x: src.maxX + r + 16, y: src.midY)
        if let b = host?.annotationBounds {
            if c.x + r > b.maxX { c.x = src.minX - r - 16 }
            c.x = min(max(c.x, b.minX + r), b.maxX - r)
            c.y = min(max(c.y, b.minY + r), b.maxY - r)
        }
        return c
    }

    private func finishPolyline() {
        guard var poly = polyline else { return }
        polyline = nil
        // 去掉跟随鼠标的最后一个点（若与前一点重合）
        if poly.points.count > 2, poly.points[poly.points.count - 1] == poly.points[poly.points.count - 2] {
            poly.points.removeLast()
        }
        if poly.points.count >= 2 {
            let before = doc
            doc.items.append(poly)
            undo.record(before)
            selection = [poly.id]
        }
        changed()
    }

    /// 使用应用内对象剪贴板，不把可编辑的文字或标注对象发到系统剪贴板。
    private static var objectClipboard: [Annotation] = []

    private func pasteObjects(_ objects: [Annotation]) {
        guard !objects.isEmpty else { return }
        let area = host?.annotationBounds ?? .zero
        let bounds = objects.reduce(CGRect.null) { $0.union(AnnotationGeometry.baseBounds($1, textSize: AnnotationRenderer.sizeHint($1))) }
        let step = 12 * (host?.pixelsPerPoint ?? 1)
        let dx = area.contains(bounds.offsetBy(dx: step, dy: 0)) ? step : area.midX - bounds.midX
        let dy = area.contains(bounds.offsetBy(dx: 0, dy: step)) ? step : area.midY - bounds.midY
        let copies = objects.map { original -> Annotation in
            var copy = AnnotationGeometry.move(original, by: CGVector(dx: dx, dy: dy))
            copy.id = UUID()
            return copy
        }
        selection = Set(copies.map(\.id))
        mutate { document in
            for var item in copies {
                if item.tool == .counter { item.counterValue = document.nextCounter; document.nextCounter += 1 }
                document.items.append(item)
            }
        }
    }

    // MARK: 键盘

    /// 返回 true 表示已处理。
    func keyDown(_ event: NSEvent) -> Bool {
        if textView != nil { return false }
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let code = UInt32(event.keyCode)
        if polyline != nil && (code == KeyCodes.returnKey || code == KeyCodes.escape || code == 76) {
            finishPolyline()
            return true
        }
        if mods == .command && code == 2 && !selection.isEmpty {
            pasteObjects(doc.items.filter { selection.contains($0.id) })
            return true
        }
        // 保留原有 ⌘C 整图复制和 ⌘V 贴图工作流。
        if mods == [.command, .option] && code == 8 && !selection.isEmpty {
            Self.objectClipboard = doc.items.filter { selection.contains($0.id) }
            return true
        }
        if mods == [.command, .option] && code == 9 && !Self.objectClipboard.isEmpty {
            pasteObjects(Self.objectClipboard)
            return true
        }
        if mods == .command && code == 6 { return performUndo() || true }
        if mods == [.command, .shift] && code == 6 { return performRedo() || true }
        if (code == KeyCodes.delete || code == KeyCodes.forwardDelete) && !selection.isEmpty {
            deleteSelection()
            return true
        }
        if !selection.isEmpty, [123, 124, 125, 126].contains(code), mods.isSubset(of: [.shift]) {
            let step: CGFloat = (mods.contains(.shift) ? 10 : 1)
            let d: CGVector
            switch code {
            case 123: d = CGVector(dx: -step, dy: 0)
            case 124: d = CGVector(dx: step, dy: 0)
            case 125: d = CGVector(dx: 0, dy: step)
            default: d = CGVector(dx: 0, dy: -step)
            }
            let ids = selection
            mutate { doc in
                for id in ids { doc.update(id) { $0 = AnnotationGeometry.move($0, by: d) } }
            }
            return true
        }
        if code == KeyCodes.escape && !selection.isEmpty && mods.isEmpty {
            selection.removeAll()
            changed()
            return true
        }
        return false
    }

    // MARK: 文本编辑

    private var currentEditingStyle: AnnotationStyle {
        if let id = editingID, let a = doc.items.first(where: { $0.id == id }) { return a.style }
        return style(for: .text)
    }

    private func beginEditing(at p: CGPoint, style: AnnotationStyle) {
        editingID = nil
        editingOrigin = p
        showEditor(text: "", origin: p, style: style)
    }

    private func beginEditing(existing a: Annotation) {
        selection = [a.id]
        editingID = a.id
        editingOrigin = a.points.first ?? .zero
        showEditor(text: a.text, origin: editingOrigin, style: a.style)
        changed()
    }

    var editingAnnotationID: UUID? { textView == nil ? nil : editingID }
    var isEditingText: Bool { textView != nil }

    private func showEditor(text: String, origin: CGPoint, style: AnnotationStyle) {
        guard let host else { return }
        let tv = AnnotationTextView(frame: .zero)
        tv.delegate = self
        tv.string = text
        tv.onCommit = { [weak self] in self?.commitText() }
        tv.onCancel = { [weak self] in self?.cancelText() }
        applyEditorStyle(tv, style: style)
        editorTopLeft = host.viewPoint(fromPixel: CGPoint(x: origin.x + AnnotationRenderer.textPadding,
                                                          y: origin.y + AnnotationRenderer.textPadding))
        tv.frame.origin = editorTopLeft
        host.annotationView.addSubview(tv)
        textView = tv
        resizeEditor()
        tv.window?.makeFirstResponder(tv)
        tv.selectAll(nil)
        changed()
    }

    private func applyEditorStyle(_ tv: AnnotationTextView, style: AnnotationStyle) {
        let ppp = host?.pixelsPerPoint ?? 1
        let f = AnnotationRenderer.font(for: style)
        tv.font = NSFont(descriptor: f.fontDescriptor, size: f.pointSize / ppp) ?? f
        tv.textColor = style.color.nsColor
        tv.insertionPointColor = style.color.nsColor
        tv.backgroundColor = style.textBackground?.nsColor ?? NSColor.white.withAlphaComponent(0.01)
        tv.typingAttributes = [.font: tv.font as Any, .foregroundColor: style.color.nsColor]
        if let storage = tv.textStorage {
            storage.setAttributes(tv.typingAttributes, range: NSRange(location: 0, length: storage.length))
        }
        resizeEditor()
    }

    func textDidChange(_ notification: Notification) { resizeEditor() }

    private func resizeEditor() {
        guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc)
        let size = NSSize(width: max(40, ceil(used.width) + 12), height: max(ceil(used.height), (tv.font?.pointSize ?? 14) * 1.3))
        tv.setFrameSize(size)
        // 非翻转坐标系的宿主（贴图）中，frame 原点在左下，需要保持左上角不动
        if let superview = tv.superview, !superview.isFlipped {
            tv.setFrameOrigin(NSPoint(x: editorTopLeft.x, y: editorTopLeft.y - size.height))
        } else {
            tv.setFrameOrigin(editorTopLeft)
        }
    }

    func commitText() {
        guard let tv = textView else { return }
        let text = tv.string.trimmingCharacters(in: .newlines)
        tv.removeFromSuperview()
        textView = nil
        let before = doc
        if let id = editingID {
            if text.isEmpty {
                doc.remove([id])
                selection.remove(id)
            } else {
                doc.update(id) { $0.text = text }
            }
        } else if !text.isEmpty {
            let a = Annotation(tool: .text, style: style(for: .text), points: [editingOrigin], text: text)
            doc.items.append(a)
            selection = [a.id]
        }
        editingID = nil
        if doc != before { undo.record(before) }
        host?.annotationView.window?.makeFirstResponder(host?.annotationView.superview ?? host?.annotationView)
        changed()
    }

    private func cancelText() {
        textView?.removeFromSuperview()
        textView = nil
        editingID = nil
        changed()
    }

    // MARK: 绘制

    /// 在像素坐标（y 向下）的上下文中绘制：全部标注 + 正在创建的标注。
    func drawContent(in ctx: CGContext) {
        renderer.draw(doc, in: ctx, skip: editingID.map { [$0] } ?? [])
        if case .creating(let a, _) = drag { renderer.draw(a, in: ctx) }
        if let poly = polyline { renderer.draw(poly, in: ctx) }
    }

    /// 选中框、控制点、框选矩形（尺寸按屏幕 point 恒定）。
    func drawDecorations(in ctx: CGContext) {
        let ppp = host?.pixelsPerPoint ?? 1
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setLineWidth(1 * ppp)
        let accent = ChromeView.accent.cgColor
        for a in doc.items where selection.contains(a.id) && a.id != editingID {
            let hint = AnnotationRenderer.sizeHint(a)
            let base = AnnotationGeometry.baseBounds(a, textSize: hint)
            let pad = CGFloat(a.style.lineWidth) / 2 + 3 * ppp
            ctx.saveGState()
            if a.rotation != 0 && a.supportsRotation {
                ctx.translateBy(x: base.midX, y: base.midY)
                ctx.rotate(by: CGFloat(a.rotation))
                ctx.translateBy(x: -base.midX, y: -base.midY)
            }
            ctx.setStrokeColor(accent)
            ctx.setLineDash(phase: 0, lengths: [4 * ppp, 3 * ppp])
            ctx.stroke(base.insetBy(dx: -pad, dy: -pad))
            ctx.setLineDash(phase: 0, lengths: [])
            if selection.count == 1 {
                let s = 7 * ppp
                for (h, pt) in AnnotationGeometry.handles(a, textSize: hint) {
                    let r = CGRect(x: pt.x - s / 2, y: pt.y - s / 2, width: s, height: s)
                    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
                    if h == .rotation {
                        ctx.strokeLineSegments(between: [CGPoint(x: base.midX, y: base.minY - pad), CGPoint(x: pt.x, y: pt.y + s / 2)])
                        ctx.fillEllipse(in: r)
                        ctx.strokeEllipse(in: r)
                    } else {
                        ctx.fill(r)
                        ctx.stroke(r)
                    }
                }
            }
            ctx.restoreGState()
        }
        if case .marquee(let s, let c) = drag {
            let r = CGRect(x: min(s.x, c.x), y: min(s.y, c.y), width: abs(c.x - s.x), height: abs(c.y - s.y))
            ctx.setFillColor(ChromeView.accent.withAlphaComponent(0.12).cgColor)
            ctx.fill(r)
            ctx.setStrokeColor(accent)
            ctx.stroke(r)
        }
    }

    /// 导出：底图 rect 区域 + 全部标注。
    func render(rect: CGRect) -> CGImage? {
        commitText()
        return renderer.render(rect: rect, document: doc)
    }
}

/// 标注文本编辑框：Esc 取消，⌘↩ 或点击别处提交，↩ 换行。
final class AnnotationTextView: NSTextView {
    var onCommit: (() -> Void)?
    var onCancel: (() -> Void)?

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
        configure()
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func configure() {
        isRichText = false
        usesFontPanel = false
        drawsBackground = true
        isHorizontallyResizable = true
        isVerticallyResizable = true
        textContainer?.widthTracksTextView = false
        textContainer?.containerSize = NSSize(width: 100_000, height: 100_000)
        textContainer?.lineFragmentPadding = 0
        textContainerInset = .zero
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        focusRingType = .none
        wantsLayer = true
        layer?.borderColor = ChromeView.accent.cgColor
        layer?.borderWidth = 1
    }

    // 颜色面板会把 changeColor: 发给第一响应者。编辑文字时第一响应者就是这里，
    // 若不拦截，调整背景色 / 描边色时文字本身也会被改成同一颜色。
    // 文字颜色只由标注样式决定（applyEditorStyle），所以这里直接忽略。
    override func changeColor(_ sender: Any?) {}
    override func changeAttributes(_ sender: Any?) {}

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            if string.isEmpty { onCancel?() } else { onCommit?() }
            return
        }
        if event.keyCode == 36 && event.modifierFlags.contains(.command) {
            onCommit?()
            return
        }
        super.keyDown(with: event)
    }
}
