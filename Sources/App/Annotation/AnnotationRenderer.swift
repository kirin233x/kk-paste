import AppKit
import CoreImage
import KKCore

/// 标注渲染器：屏幕显示与导出共用同一套绘制代码，保证「所见即所得」。
/// 所有绘制都在「像素坐标、y 向下」的上下文中进行。
@MainActor
final class AnnotationRenderer {
    /// 底图（马赛克 / 模糊 / 橡皮擦 / 放大镜从这里取像素）。
    var baseImage: CGImage? { didSet { if oldValue !== baseImage { effectCache.removeAll() } } }
    private var effectCache: [UUID: (key: String, image: CGImage)] = [:]
    private static let ciContext = CIContext(options: [.cacheIntermediates: false])

    init(baseImage: CGImage?) {
        self.baseImage = baseImage
    }

    // MARK: 文字测量

    static func font(for style: AnnotationStyle) -> NSFont {
        let size = CGFloat(max(4, style.fontSize))
        if !style.fontName.isEmpty, let f = NSFont(name: style.fontName, size: size) { return f }
        return NSFont.systemFont(ofSize: size, weight: .medium)
    }

    static func textAttributes(_ style: AnnotationStyle) -> [NSAttributedString.Key: Any] {
        [.font: font(for: style), .foregroundColor: style.color.nsColor]
    }

    static let textPadding: CGFloat = 4

    /// 文本标注的尺寸（像素，含内边距）。
    static func textSize(_ a: Annotation) -> CGSize {
        let text = a.text.isEmpty ? " " : a.text
        let s = NSAttributedString(string: text, attributes: textAttributes(a.style))
        let r = s.boundingRect(with: CGSize(width: 100_000, height: 100_000), options: [.usesLineFragmentOrigin, .usesFontLeading])
        return CGSize(width: ceil(r.width) + textPadding * 2, height: ceil(r.height) + textPadding * 2)
    }

    static func sizeHint(_ a: Annotation) -> CGSize { a.tool == .text ? textSize(a) : .zero }

    // MARK: 绘制

    /// 在 ctx（像素坐标、y 向下）中绘制整个文档。
    func draw(_ doc: AnnotationDocument, in ctx: CGContext, skip: Set<UUID> = []) {
        // 删除 / 撤销掉的马赛克、模糊不再占着缓存的图像（留一点余量给正在拖动创建的那个）
        if effectCache.count > doc.items.count + 2 {
            let alive = Set(doc.items.map(\.id))
            effectCache = effectCache.filter { alive.contains($0.key) }
        }
        for a in doc.items where !skip.contains(a.id) {
            draw(a, in: ctx)
        }
    }

    func draw(_ a: Annotation, in ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        if a.rotation != 0 && a.supportsRotation {
            let b = AnnotationGeometry.baseBounds(a, textSize: Self.sizeHint(a))
            ctx.translateBy(x: b.midX, y: b.midY)
            ctx.rotate(by: CGFloat(a.rotation))
            ctx.translateBy(x: -b.midX, y: -b.midY)
        }
        let s = a.style
        let lw = CGFloat(s.lineWidth)
        ctx.setLineWidth(lw)
        ctx.setStrokeColor(s.color.cgColor)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let dash = s.dash.pattern(lineWidth: lw)
        switch a.tool {
        case .blackout:
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            ctx.fill(a.twoPointRect.integral)
        case .spotlight:
            guard !a.twoPointRect.isEmpty else { return }
            ctx.addRect(ctx.boundingBoxOfClipPath.union(a.twoPointRect).insetBy(dx: -1, dy: -1))
            ctx.addPath(Self.roundedRect(a.twoPointRect, radius: CGFloat(s.cornerRadius)))
            ctx.setFillColor(CGColor(gray: 0, alpha: CGFloat(s.dimming / 100)))
            ctx.fillPath(using: .evenOdd)
        case .rect:
            let path = Self.roundedRect(a.twoPointRect, radius: CGFloat(s.cornerRadius))
            if let fill = s.fill {
                ctx.setFillColor(fill.cgColor)
                ctx.addPath(path)
                ctx.fillPath()
            }
            ctx.setLineDash(phase: 0, lengths: dash)
            ctx.setLineJoin(s.cornerRadius > 0 ? .round : .miter)
            ctx.addPath(path)
            ctx.strokePath()
        case .ellipse:
            if let fill = s.fill {
                ctx.setFillColor(fill.cgColor)
                ctx.fillEllipse(in: a.twoPointRect)
            }
            ctx.setLineDash(phase: 0, lengths: dash)
            ctx.strokeEllipse(in: a.twoPointRect)
        case .line:
            guard a.points.count >= 2 else { return }
            ctx.setLineDash(phase: 0, lengths: dash)
            ctx.strokeLineSegments(between: [a.points[0], a.points[1]])
        case .polyline:
            guard a.points.count >= 2 else { return }
            ctx.setLineDash(phase: 0, lengths: dash)
            ctx.addLines(between: a.points)
            ctx.strokePath()
        case .arrow:
            drawArrow(a, ctx: ctx, dash: dash)
        case .pen:
            ctx.setLineDash(phase: 0, lengths: dash)
            ctx.addPath(Self.smoothPath(a.points))
            ctx.strokePath()
        case .marker:
            ctx.setBlendMode(.multiply)
            ctx.setFillColor(s.color.cgColor)
            switch s.areaShape {
            case .freehand:
                ctx.setLineCap(.square)
                ctx.addPath(Self.smoothPath(a.points))
                ctx.strokePath()
            case .rect:
                ctx.fill(a.twoPointRect)
            case .ellipse:
                ctx.fillEllipse(in: a.twoPointRect)
            }
        case .mosaic, .blur, .eraser:
            drawEffect(a, ctx: ctx)
        case .text:
            drawText(a, ctx: ctx)
        case .counter:
            drawCounter(a, ctx: ctx)
        case .magnifier:
            drawMagnifier(a, ctx: ctx)
        case .select:
            break
        }
    }

    static func roundedRect(_ r: CGRect, radius: CGFloat) -> CGPath {
        let rr = min(radius, min(r.width, r.height) / 2)
        return rr > 0 ? CGPath(roundedRect: r, cornerWidth: rr, cornerHeight: rr, transform: nil) : CGPath(rect: r, transform: nil)
    }

    /// 经过中点的二次曲线平滑路径。
    static func smoothPath(_ pts: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = pts.first else { return path }
        path.move(to: first)
        if pts.count == 1 {
            path.addLine(to: CGPoint(x: first.x + 0.01, y: first.y))
            return path
        }
        if pts.count == 2 {
            path.addLine(to: pts[1])
            return path
        }
        for i in 1..<pts.count - 1 {
            let mid = CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2)
            path.addQuadCurve(to: mid, control: pts[i])
        }
        path.addLine(to: pts[pts.count - 1])
        return path
    }

    private func drawArrow(_ a: Annotation, ctx: CGContext, dash: [CGFloat]) {
        guard a.points.count >= 2 else { return }
        let s = a.style
        let lw = CGFloat(s.lineWidth)
        var p0 = a.points[0], p1 = a.points[1]
        let len = hypot(p1.x - p0.x, p1.y - p0.y)
        guard len > 0.5 else { return }
        let head = max(10, lw * 3.5)
        let ux = (p1.x - p0.x) / len, uy = (p1.y - p0.y) / len
        let atEnd = s.arrowEnds != .start, atStart = s.arrowEnds != .end
        let inset = s.arrowHead == .filled ? head * 0.6 : 0
        if let c = AnnotationGeometry.arrowControl(a) {
            let first = atan2(c.y - p0.y, c.x - p0.x)
            let last = atan2(p1.y - c.y, p1.x - c.x)
            ctx.setLineDash(phase: 0, lengths: dash)
            ctx.move(to: CGPoint(x: p0.x + (atStart ? inset * cos(first) : 0), y: p0.y + (atStart ? inset * sin(first) : 0)))
            ctx.addQuadCurve(to: CGPoint(x: p1.x - (atEnd ? inset * cos(last) : 0), y: p1.y - (atEnd ? inset * sin(last) : 0)), control: c)
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
            if atEnd { drawHead(tip: p1, dirX: cos(last), dirY: sin(last), size: head, style: s, ctx: ctx) }
            if atStart { drawHead(tip: p0, dirX: -cos(first), dirY: -sin(first), size: head, style: s, ctx: ctx) }
            return
        }
        if atEnd { p1 = CGPoint(x: p1.x - ux * inset, y: p1.y - uy * inset) }
        if atStart { p0 = CGPoint(x: p0.x + ux * inset, y: p0.y + uy * inset) }
        ctx.setLineDash(phase: 0, lengths: dash)
        ctx.strokeLineSegments(between: [p0, p1])
        ctx.setLineDash(phase: 0, lengths: [])
        if atEnd { drawHead(tip: a.points[1], dirX: ux, dirY: uy, size: head, style: s, ctx: ctx) }
        if atStart { drawHead(tip: a.points[0], dirX: -ux, dirY: -uy, size: head, style: s, ctx: ctx) }
    }

    private func drawHead(tip: CGPoint, dirX: CGFloat, dirY: CGFloat, size: CGFloat, style: AnnotationStyle, ctx: CGContext) {
        let angle: CGFloat = .pi / 7
        let back = CGPoint(x: tip.x - dirX * size, y: tip.y - dirY * size)
        let nx = -dirY, ny = dirX
        let w = size * tan(angle)
        let left = CGPoint(x: back.x + nx * w, y: back.y + ny * w)
        let right = CGPoint(x: back.x - nx * w, y: back.y - ny * w)
        switch style.arrowHead {
        case .filled:
            ctx.setFillColor(style.color.cgColor)
            ctx.move(to: tip); ctx.addLine(to: left); ctx.addLine(to: right); ctx.closePath()
            ctx.fillPath()
        case .open:
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.move(to: tip); ctx.addLine(to: left); ctx.addLine(to: right); ctx.closePath()
            ctx.drawPath(using: .fillStroke)
        case .line:
            ctx.move(to: left); ctx.addLine(to: tip); ctx.addLine(to: right)
            ctx.strokePath()
        case .none:
            break
        }
    }

    // MARK: 区域效果

    /// 区域路径：矩形 / 椭圆，或自由笔画（作为描边轮廓）。
    private func areaClip(_ a: Annotation, ctx: CGContext) {
        switch a.style.areaShape {
        case .rect: ctx.addRect(a.twoPointRect)
        case .ellipse: ctx.addEllipse(in: a.twoPointRect)
        case .freehand:
            ctx.addPath(Self.smoothPath(a.points))
            ctx.setLineWidth(CGFloat(a.style.lineWidth))
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.replacePathWithStrokedPath()
        }
        ctx.clip()
    }

    private func effectRect(_ a: Annotation) -> CGRect {
        var r = a.style.areaShape == .freehand
            ? AnnotationGeometry.pointsBounds(a.points).insetBy(dx: -CGFloat(a.style.lineWidth) / 2, dy: -CGFloat(a.style.lineWidth) / 2)
            : a.twoPointRect
        if a.rotation != 0 {
            r = AnnotationGeometry.visualBounds(a)
        }
        if let base = baseImage {
            r = r.integral.intersection(CGRect(x: 0, y: 0, width: base.width, height: base.height))
        }
        return r
    }

    private func drawEffect(_ a: Annotation, ctx: CGContext) {
        guard let base = baseImage else { return }
        let rect = effectRect(a)
        guard !rect.isNull, rect.width >= 1, rect.height >= 1 else { return }
        ctx.saveGState()
        areaClip(a, ctx: ctx)
        if a.tool == .eraser {
            if let crop = base.cropping(to: rect) { Self.drawImage(crop, in: rect, ctx: ctx) }
        } else if let img = effectImage(a, rect: rect, base: base) {
            Self.drawImage(img, in: rect, ctx: ctx)
        }
        ctx.restoreGState()
    }

    private func effectImage(_ a: Annotation, rect: CGRect, base: CGImage) -> CGImage? {
        let key = "\(a.tool.rawValue)|\(rect)|\(a.style.mosaicBlock)|\(a.style.blurRadius)"
        if let c = effectCache[a.id], c.key == key { return c.image }
        let h = CGFloat(base.height)
        let ciRect = CGRect(x: rect.minX, y: h - rect.maxY, width: rect.width, height: rect.height)
        let input = CIImage(cgImage: base)
        var output: CIImage?
        if a.tool == .mosaic {
            let block = max(2, a.style.mosaicBlock)
            let f = CIFilter(name: "CIPixellate")
            f?.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
            f?.setValue(block, forKey: kCIInputScaleKey)
            f?.setValue(CIVector(x: 0, y: 0), forKey: kCIInputCenterKey)
            output = f?.outputImage?.cropped(to: ciRect)
        } else {
            let f = CIFilter(name: "CIGaussianBlur")
            f?.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
            f?.setValue(max(1, a.style.blurRadius), forKey: kCIInputRadiusKey)
            output = f?.outputImage?.cropped(to: ciRect)
        }
        guard let out = output, let cg = Self.ciContext.createCGImage(out, from: ciRect) else { return nil }
        effectCache[a.id] = (key, cg)
        return cg
    }

    /// 在 y 向下的上下文中正向绘制 CGImage。
    static func drawImage(_ image: CGImage, in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    // MARK: 文本、序号、放大镜

    private func withNSContext(_ ctx: CGContext, _ body: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        body()
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawText(_ a: Annotation, ctx: CGContext) {
        guard let origin = a.points.first, !a.text.isEmpty else { return }
        let s = a.style
        let size = Self.textSize(a)
        let box = CGRect(origin: origin, size: size)
        if let bg = s.textBackground {
            ctx.setFillColor(bg.cgColor)
            ctx.addPath(CGPath(roundedRect: box, cornerWidth: 3, cornerHeight: 3, transform: nil))
            ctx.fillPath()
        }
        let textRect = box.insetBy(dx: Self.textPadding, dy: Self.textPadding)
        withNSContext(ctx) {
            if let stroke = s.textStrokeColor, s.textStrokeWidth > 0 {
                var attrs = Self.textAttributes(s)
                attrs[.strokeColor] = stroke.nsColor
                // strokeWidth 为字号百分比；正值只描边。描边画在下层，填充画在上层，效果为外描边。
                attrs[.strokeWidth] = s.textStrokeWidth * 2 / s.fontSize * 100
                NSAttributedString(string: a.text, attributes: attrs)
                    .draw(with: textRect, options: [.usesLineFragmentOrigin, .usesFontLeading])
            }
            NSAttributedString(string: a.text, attributes: Self.textAttributes(s))
                .draw(with: textRect, options: [.usesLineFragmentOrigin, .usesFontLeading])
        }
    }

    private func drawCounter(_ a: Annotation, ctx: CGContext) {
        guard let c = a.points.first else { return }
        let s = a.style
        let r = AnnotationGeometry.counterRadius(a)
        let circle = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
        if a.points.count > 1 {
            let t = a.points[1]
            let d = hypot(t.x - c.x, t.y - c.y)
            if d > r {
                let start = CGPoint(x: c.x + (t.x - c.x) / d * r, y: c.y + (t.y - c.y) / d * r)
                ctx.setLineWidth(max(1.5, CGFloat(s.lineWidth) * 0.6))
                ctx.strokeLineSegments(between: [start, t])
                ctx.setFillColor(s.color.cgColor)
                ctx.fillEllipse(in: CGRect(x: t.x - 3, y: t.y - 3, width: 6, height: 6))
            }
        }
        let filled = s.counterStyle != .outlined
        if filled {
            ctx.setFillColor(s.color.cgColor)
            ctx.fillEllipse(in: circle)
        } else {
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fillEllipse(in: circle)
            ctx.setLineWidth(max(2, r * 0.15))
            ctx.strokeEllipse(in: circle.insetBy(dx: r * 0.075, dy: r * 0.075))
        }
        let textColor: NSColor = filled ? (Self.isLight(s.color) ? .black : .white) : s.color.nsColor
        let str = NSAttributedString(string: "\(a.counterValue)", attributes: [
            .font: NSFont.systemFont(ofSize: r * 1.05, weight: .bold),
            .foregroundColor: textColor,
        ])
        let size = str.size()
        withNSContext(ctx) {
            str.draw(at: CGPoint(x: c.x - size.width / 2, y: c.y - size.height / 2))
        }
    }

    static func isLight(_ c: RGBAColor) -> Bool {
        0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent > 0.7
    }

    private func drawMagnifier(_ a: Annotation, ctx: CGContext) {
        guard a.points.count >= 3, let base = baseImage else { return }
        let src = a.twoPointRect
        guard src.width >= 2, src.height >= 2 else { return }
        let r = AnnotationGeometry.magnifierRadius(a)
        let c = a.points[2]
        let circle = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
        let lw = max(1.5, CGFloat(a.style.lineWidth) * 0.7)
        ctx.setLineWidth(lw)
        // 连接线：源区域中心到圆的切点方向
        let sc = CGPoint(x: src.midX, y: src.midY)
        let d = hypot(c.x - sc.x, c.y - sc.y)
        if d > r {
            let edge = CGPoint(x: c.x - (c.x - sc.x) / d * r, y: c.y - (c.y - sc.y) / d * r)
            ctx.strokeLineSegments(between: [sc, edge])
        }
        ctx.stroke(src)
        // 放大内容：以源区域中心为中心、按倍数放大
        let side = max(src.width, src.height)
        let square = CGRect(x: sc.x - side / 2, y: sc.y - side / 2, width: side, height: side)
            .integral.intersection(CGRect(x: 0, y: 0, width: base.width, height: base.height))
        if let crop = base.cropping(to: square) {
            ctx.saveGState()
            ctx.addEllipse(in: circle)
            ctx.clip()
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(circle)
            ctx.interpolationQuality = .none
            let k = CGFloat(a.style.magnification)
            let dest = CGRect(x: c.x - (sc.x - square.minX) * k, y: c.y - (sc.y - square.minY) * k,
                              width: square.width * k, height: square.height * k)
            Self.drawImage(crop, in: dest, ctx: ctx)
            ctx.restoreGState()
        }
        ctx.strokeEllipse(in: circle)
    }

    // MARK: 导出

    /// 渲染 rect（像素）区域：底图 + 标注。annotations 坐标与底图一致。
    func render(rect: CGRect, document: AnnotationDocument, background: CGImage? = nil) -> CGImage? {
        let w = Int(rect.width.rounded()), h = Int(rect.height.rounded())
        guard w > 0, h > 0, let ctx = ImageEffects.makeContext(width: w, height: h) else { return nil }
        // 翻转为 y 向下，并平移到 rect 原点
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -rect.minX, y: -rect.minY)
        if let bg = background ?? baseImage {
            Self.drawImage(bg, in: CGRect(x: 0, y: 0, width: bg.width, height: bg.height), ctx: ctx)
        }
        draw(document, in: ctx)
        return ctx.makeImage()
    }
}
