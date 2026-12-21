import AppKit
import CoreImage
import KKCore

/// 单个贴图的状态。
struct PinState: Codable, Equatable {
    var zoom: Double = 1
    var rotation: Double = 0          // 角度，顺时针为正
    var flipH = false
    var flipV = false
    var opacity: Double = 1
    var thumbnail = false
    var thumbnailSize: Double = 64
    var passthrough = false
    var topmost = true
    var grayscale = false
    var invert = false
    var background: PinBackground = .checkerboard
    var group = PinManager.defaultGroup
    var showAnnotations = true
    var gifSpeed: Double = 1
}

/// 贴图窗口：无边框、置顶、可在所有桌面空间显示。
@MainActor
final class PinWindow: NSPanel {
    let pinID = UUID()
    private(set) var content: PinContent
    var state: PinState { didSet { stateDidChange(from: oldValue) } }
    weak var manager: PinManager?
    let pinView: PinView
    /// 原始数据（GIF 恢复用）。
    var sourceData: Data?
    var isSelected = false { didSet { pinView.needsDisplay = true } }
    private var animationTimer: Timer?
    private(set) var frameIndex = 0
    enum MouseKind { case down, dragged, up, moved }
    /// 标注模式下的鼠标拦截（视图坐标）。
    var mouseInterceptor: ((MouseKind, NSPoint, NSEvent) -> Bool)?
    /// 在内容绘制之后绘制标注（视图坐标上下文）。
    var annotationDrawer: ((CGContext) -> Void)?
    /// 标注（首次进入标注模式时创建）。
    var annotation: PinAnnotation?

    init(content: PinContent, state: PinState, settings: PinSettings) {
        self.content = content
        self.state = state
        pinView = PinView(frame: .zero)
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = settings.showShadow
        isReleasedWhenClosed = false
        isMovable = false
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        animationBehavior = .utilityWindow
        applyCollectionBehavior(joinAllSpaces: settings.joinAllSpaces)
        pinView.window_ = self
        contentView = pinView
        applyLevel()
        alphaValue = CGFloat(state.opacity)
        ignoresMouseEvents = state.passthrough
        startAnimationIfNeeded()
        // 贴图被隐藏 / 完全遮挡时暂停 GIF 动画，重新可见时继续，避免后台空转占 CPU
        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: self, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.isShownOnScreen {
                    if self.animationTimer == nil { self.startAnimationIfNeeded() }
                } else {
                    self.stopAnimation()
                }
            }
        }
    }

    private var occlusionObserver: NSObjectProtocol?

    private var isShownOnScreen: Bool { isVisible && occlusionState.contains(.visible) }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func applyCollectionBehavior(joinAllSpaces: Bool) {
        var b: NSWindow.CollectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        b.insert(joinAllSpaces ? .canJoinAllSpaces : .managed)
        collectionBehavior = b
    }

    private func applyLevel() {
        level = state.topmost ? .floating : .normal
    }

    // MARK: 内容

    func replaceContent(_ c: PinContent) {
        content = c
        frameIndex = 0
        pinView.invalidateCache()
        startAnimationIfNeeded()
        resizeKeepingCenter()
    }

    var currentImage: CGImage? {
        switch content {
        case .animated(let frames, _, _): return frames.isEmpty ? nil : frames[min(frameIndex, frames.count - 1)]
        default: return content.staticImage
        }
    }

    /// 内容尺寸（point，未缩放、未旋转）。
    var contentPointSize: CGSize { content.pointSize }

    /// 缩放后的内容尺寸（point）。
    var displaySize: CGSize {
        CGSize(width: contentPointSize.width * state.zoom, height: contentPointSize.height * state.zoom)
    }

    /// 窗口应有的尺寸。
    var desiredSize: CGSize {
        if state.thumbnail {
            let t = CGFloat(state.thumbnailSize)
            let s = contentPointSize
            let k = min(t / max(s.width, 1), t / max(s.height, 1))
            return CGSize(width: max(16, s.width * k), height: max(16, s.height * k))
        }
        let s = PinGeometry.rotatedBoundingSize(displaySize, degrees: state.rotation)
        return CGSize(width: max(8, s.width.rounded()), height: max(8, s.height.rounded()))
    }

    func resizeKeepingCenter() {
        let c = CGPoint(x: frame.midX, y: frame.midY)
        resize(anchor: c)
    }

    func resize(anchor: CGPoint) {
        let newFrame = PinGeometry.zoom(frame: frame, to: desiredSize, anchor: anchor)
        setFrame(newFrame.integral, display: true)
        pinView.needsDisplay = true
        if annotation?.isActive == true { annotation?.positionToolbar() }
    }

    private func stateDidChange(from old: PinState) {
        alphaValue = CGFloat(state.opacity)
        ignoresMouseEvents = state.passthrough
        if old.topmost != state.topmost { applyLevel() }
        if old.grayscale != state.grayscale || old.invert != state.invert { pinView.invalidateCache() }
        if old.gifSpeed != state.gifSpeed { startAnimationIfNeeded() }
        pinView.needsDisplay = true
        manager?.pinStateDidChange(self)
    }

    // MARK: GIF

    private func startAnimationIfNeeded() {
        animationTimer?.invalidate()
        animationTimer = nil
        guard case .animated(let frames, let delays, _) = content, frames.count > 1 else { return }
        let delay = max(0.01, delays[min(frameIndex, delays.count - 1)] / max(0.1, state.gifSpeed))
        animationTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.animationTimer = nil
                guard self.isShownOnScreen else { return }
                self.frameIndex = (self.frameIndex + 1) % frames.count
                self.pinView.needsDisplay = true
                self.startAnimationIfNeeded()
            }
        }
    }

    var isAnimated: Bool {
        if case .animated = content { return true }
        return false
    }

    func stopAnimation() {
        animationTimer?.invalidate()
        animationTimer = nil
    }

    // MARK: 变换

    func rotate(by degrees: Double) {
        state.rotation = PinGeometry.normalize(degrees: state.rotation + degrees)
        resizeKeepingCenter()
    }

    func setZoom(_ z: Double, anchor: CGPoint? = nil) {
        state.zoom = min(10, max(0.05, z))
        resize(anchor: anchor ?? CGPoint(x: frame.midX, y: frame.midY))
    }

    func toggleThumbnail() {
        let anchor = CGPoint(x: frame.minX, y: frame.maxY)
        state.thumbnail.toggle()
        // 缩略图以左上角为基准折叠 / 展开
        let size = desiredSize
        setFrame(CGRect(x: anchor.x, y: anchor.y - size.height, width: size.width, height: size.height).integral, display: true)
    }

    /// 输出图像：应用缩放以外的全部变换（旋转、翻转、灰度、反色、标注）。
    func renderedImage(includeAnnotations: Bool = true) -> CGImage? {
        guard let base = pinView.filteredImage() else { return nil }
        var img = base
        if includeAnnotations, state.showAnnotations, let annotated = annotationRenderer?(img) {
            img = annotated
        }
        if state.rotation == 0 && !state.flipH && !state.flipV { return img }
        let w = CGFloat(img.width), h = CGFloat(img.height)
        let out = PinGeometry.rotatedBoundingSize(CGSize(width: w, height: h), degrees: state.rotation)
        guard let ctx = ImageEffects.makeContext(width: Int(out.width.rounded()), height: Int(out.height.rounded())) else { return img }
        ctx.translateBy(x: out.width / 2, y: out.height / 2)
        ctx.rotate(by: -CGFloat(state.rotation) * .pi / 180)
        ctx.scaleBy(x: state.flipH ? -1 : 1, y: state.flipV ? -1 : 1)
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        return ctx.makeImage()
    }

    /// 标注渲染（M4 注入）：输入底图，输出带标注的图。
    var annotationRenderer: ((CGImage) -> CGImage?)?

    // MARK: 键盘

    override func keyDown(with event: NSEvent) {
        if let handler = keyInterceptor, handler(event) { return }
        guard let manager, let cmd = manager.keymap.command(for: KeyCombo(event: event)) else {
            super.keyDown(with: event)
            return
        }
        manager.perform(cmd, on: self)
    }

    /// 标注模式下的按键拦截。
    var keyInterceptor: ((NSEvent) -> Bool)?

    override func cancelOperation(_ sender: Any?) {}

    override func close() {
        annotation?.exit()
        stopAnimation()
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        occlusionObserver = nil
        super.close()
    }
}

/// 贴图内容视图：背景（棋盘格 / 纯色 / 透明）、图像、选中边框。
@MainActor
final class PinView: NSView {
    weak var window_: PinWindow?
    private var cache: [Int: CGImage] = [:]
    private var dragStart: NSPoint?
    private var dragOrigins: [(PinWindow, NSPoint)] = []
    private var scrollAccumulator: CGFloat = 0
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    /// 裁剪模式。
    var cropMode = false { didSet { cropRect = nil; needsDisplay = true; window?.invalidateCursorRects(for: self) } }
    private var cropRect: CGRect?
    private var cropStart: CGPoint?

    override var isFlipped: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func invalidateCache() {
        cache.removeAll()
        needsDisplay = true
    }

    /// 应用灰度 / 反色后的当前帧。
    func filteredImage() -> CGImage? {
        guard let pin = window_, let img = pin.currentImage else { return nil }
        let s = pin.state
        if !s.grayscale && !s.invert { return img }
        if let cached = cache[pin.frameIndex] { return cached }
        var ci = CIImage(cgImage: img)
        if s.grayscale, let f = CIFilter(name: "CIColorControls") {
            f.setValue(ci, forKey: kCIInputImageKey)
            f.setValue(0, forKey: kCIInputSaturationKey)
            ci = f.outputImage ?? ci
        }
        if s.invert, let f = CIFilter(name: "CIColorInvert") {
            f.setValue(ci, forKey: kCIInputImageKey)
            ci = f.outputImage ?? ci
        }
        let out = Self.ciContext.createCGImage(ci, from: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        if let out { cache[pin.frameIndex] = out }
        return out ?? img
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let pin = window_, let ctx = NSGraphicsContext.current?.cgContext, let image = filteredImage() else { return }
        let s = pin.state
        if s.thumbnail {
            drawBackground(ctx, rect: bounds, mode: s.background, hasAlpha: image.hasAlpha)
            ctx.interpolationQuality = .high
            ctx.draw(image, in: bounds)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.9).cgColor)
            ctx.setLineWidth(2)
            ctx.stroke(bounds.insetBy(dx: 1, dy: 1))
        } else {
            let size = pin.displaySize
            ctx.saveGState()
            ctx.translateBy(x: bounds.midX, y: bounds.midY)
            ctx.rotate(by: -CGFloat(s.rotation) * .pi / 180)
            ctx.scaleBy(x: s.flipH ? -1 : 1, y: s.flipV ? -1 : 1)
            let rect = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
            drawBackground(ctx, rect: rect, mode: s.background, hasAlpha: image.hasAlpha)
            ctx.interpolationQuality = s.zoom >= 2 ? .none : .high
            ctx.draw(image, in: rect)
            ctx.restoreGState()
            pin.annotationDrawer?(ctx)
        }
        if let crop = cropRect {
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.45).cgColor)
            ctx.addRect(bounds)
            ctx.addRect(crop)
            ctx.fillPath(using: .evenOdd)
            ctx.setStrokeColor(ChromeView.accent.cgColor)
            ctx.setLineWidth(1)
            ctx.stroke(crop.insetBy(dx: 0.5, dy: 0.5))
        } else if cropMode {
            ctx.setStrokeColor(ChromeView.accent.cgColor)
            ctx.setLineDash(phase: 0, lengths: [4, 3])
            ctx.setLineWidth(2)
            ctx.stroke(bounds.insetBy(dx: 1, dy: 1))
        }
        if pin.isSelected {
            ctx.setLineDash(phase: 0, lengths: [])
            ctx.setStrokeColor(ChromeView.accent.cgColor)
            ctx.setLineWidth(3)
            ctx.stroke(bounds.insetBy(dx: 1.5, dy: 1.5))
        }
    }

    private func drawBackground(_ ctx: CGContext, rect: CGRect, mode: PinBackground, hasAlpha: Bool) {
        guard hasAlpha else { return }
        switch mode {
        case .transparent:
            break
        case .solid:
            ctx.setFillColor(window_?.manager?.settings.solidBackground.cgColor ?? CGColor(gray: 1, alpha: 1))
            ctx.fill(rect)
        case .checkerboard:
            ctx.saveGState()
            ctx.clip(to: rect)
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(rect)
            ctx.setFillColor(CGColor(gray: 0.85, alpha: 1))
            let s: CGFloat = 8
            var y = rect.minY
            var row = 0
            while y < rect.maxY {
                var x = rect.minX + (row % 2 == 0 ? 0 : s)
                while x < rect.maxX {
                    ctx.fill(CGRect(x: x, y: y, width: s, height: s))
                    x += s * 2
                }
                y += s
                row += 1
            }
            ctx.restoreGState()
        }
    }

    // MARK: 鼠标

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        _ = window_?.mouseInterceptor?(.moved, convert(event.locationInWindow, from: nil), event)
    }

    override func mouseDown(with event: NSEvent) {
        guard let pin = window_, let manager = pin.manager else { return }
        if let intercept = pin.mouseInterceptor, intercept(.down, convert(event.locationInWindow, from: nil), event) {
            pin.makeKey()
            return
        }
        if cropMode {
            cropStart = convert(event.locationInWindow, from: nil)
            return
        }
        if event.clickCount == 2 && manager.settings.doubleClickCloses {
            manager.close(pin, record: true)
            return
        }
        if event.modifierFlags.contains(.command) {
            manager.toggleSelection(pin)
        } else if !pin.isSelected {
            manager.clearSelection()
        }
        pin.makeKey()
        dragStart = NSEvent.mouseLocation
        let movers = pin.isSelected ? manager.selectedPins : [pin]
        dragOrigins = movers.map { ($0, $0.frame.origin) }
    }

    override func mouseDragged(with event: NSEvent) {
        if let intercept = window_?.mouseInterceptor, intercept(.dragged, convert(event.locationInWindow, from: nil), event) { return }
        if cropMode, let start = cropStart {
            let p = convert(event.locationInWindow, from: nil)
            cropRect = CGRect(x: min(start.x, p.x), y: min(start.y, p.y), width: abs(p.x - start.x), height: abs(p.y - start.y))
                .intersection(bounds)
            needsDisplay = true
            return
        }
        guard let start = dragStart else { return }
        let now = NSEvent.mouseLocation
        let dx = now.x - start.x, dy = now.y - start.y
        for (w, origin) in dragOrigins {
            w.setFrameOrigin(NSPoint(x: origin.x + dx, y: origin.y + dy))
        }
    }

    override func mouseUp(with event: NSEvent) {
        if let intercept = window_?.mouseInterceptor, intercept(.up, convert(event.locationInWindow, from: nil), event) { return }
        if cropMode {
            if let rect = cropRect, rect.width > 4, rect.height > 4 {
                window_?.manager?.applyCrop(window_!, viewRect: rect)
            }
            cropStart = nil
            cropMode = false
            return
        }
        dragStart = nil
        dragOrigins = []
    }

    override func scrollWheel(with event: NSEvent) {
        guard let pin = window_ else { return }
        // 标注模式：滚轮移动图片（长图可滚动查看）；按住 ⌘ 滚动仍是缩放
        if let a = pin.annotation, a.isActive, !event.modifierFlags.contains(.command), !event.modifierFlags.contains(.option) {
            a.pan(with: event)
            return
        }
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / 10 : event.scrollingDeltaY
        scrollAccumulator += delta
        guard abs(scrollAccumulator) >= 1 else { return }
        let up = scrollAccumulator > 0
        scrollAccumulator = 0
        if event.modifierFlags.contains(.option) {
            pin.state.opacity = min(1, max(0.1, pin.state.opacity + (up ? 0.05 : -0.05)))
            Toast.show("透明度 \(Int((pin.state.opacity * 100).rounded()))%", duration: 0.6)
        } else if pin.state.thumbnail {
            pin.state.thumbnailSize = min(400, max(24, pin.state.thumbnailSize + (up ? 8 : -8)))
            pin.resize(anchor: NSPoint(x: pin.frame.minX, y: pin.frame.maxY))
        } else {
            pin.setZoom(PinGeometry.nextZoom(pin.state.zoom, zoomIn: up), anchor: NSEvent.mouseLocation)
            Toast.show("\(Int((pin.state.zoom * 100).rounded()))%", duration: 0.6)
        }
    }

    override func otherMouseDown(with event: NSEvent) {
        guard event.buttonNumber == 2, let pin = window_, let manager = pin.manager else {
            super.otherMouseDown(with: event)
            return
        }
        manager.close(pin, record: true)
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let pin = window_, let manager = pin.manager else { return }
        let menu = manager.contextMenu(for: pin)
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    /// 视图坐标（point，左下原点）→ 内容图像像素矩形（左上原点），用于裁剪。只在未旋转时精确。
    func contentPixelRect(fromView r: CGRect) -> CGRect? {
        guard let pin = window_, let img = pin.currentImage else { return nil }
        let size = pin.displaySize
        let origin = CGPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2)
        var local = r.offsetBy(dx: -origin.x, dy: -origin.y)
        if pin.state.flipH { local.origin.x = size.width - local.maxX }
        if !pin.state.flipV { local.origin.y = size.height - local.maxY }
        let kx = CGFloat(img.width) / size.width
        let ky = CGFloat(img.height) / size.height
        let px = CGRect(x: local.minX * kx, y: local.minY * ky, width: local.width * kx, height: local.height * ky)
        return PixelMath.integral(px, clampedTo: CGRect(x: 0, y: 0, width: img.width, height: img.height))
    }
}

extension CGImage {
    var hasAlpha: Bool {
        switch alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: return true
        }
    }
}
