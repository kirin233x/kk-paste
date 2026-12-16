import AppKit
import KKCore

struct MagnifierModel {
    var cursor: CGPoint          // 本地 point
    var pixel: CGPoint           // 光标所在像素
    var image: CGImage
    var settings: MagnifierSettings
    var color: RGBAColor?
    var colorFormat: ColorFormat
    var pixelSize: CGSize        // 所在屏幕像素尺寸（坐标提示用）
}

/// 放大镜：局部像素放大（最近邻）、十字准线、颜色值、坐标。
enum MagnifierRenderer {
    static func draw(_ m: MagnifierModel, in ctx: CGContext, bounds: CGRect) {
        let n = max(5, m.settings.samplePixels | 1)
        let zoom = CGFloat(max(2, m.settings.zoom))
        let side = CGFloat(n) * zoom
        var infoLines: [String] = []
        if m.settings.showCoordinates { infoLines.append("(\(Int(m.pixel.x)), \(Int(m.pixel.y)))") }
        if m.settings.showColor, let c = m.color { infoLines.append(m.colorFormat.string(for: c)) }
        if m.settings.showColor { infoLines.append("C 复制 · ⇧ 切换格式") }
        let lineHeight: CGFloat = 16
        let infoHeight = CGFloat(infoLines.count) * lineHeight + (infoLines.isEmpty ? 0 : 8)
        let total = CGSize(width: max(side, 150), height: side + infoHeight)
        let frame = ToolbarLayout.cursorAccessoryFrame(for: total, cursor: m.cursor, bounds: bounds)
        let zoomRect = CGRect(x: frame.minX + (frame.width - side) / 2, y: frame.minY, width: side, height: side)

        ctx.saveGState()
        // 背景
        let bg = CGPath(roundedRect: frame.insetBy(dx: -3, dy: -3), cornerWidth: 6, cornerHeight: 6, transform: nil)
        ctx.addPath(bg)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.8).cgColor)
        ctx.fillPath()

        // 放大像素
        let half = n / 2
        let sample = CGRect(x: Int(m.pixel.x) - half, y: Int(m.pixel.y) - half, width: n, height: n)
        let imageBounds = CGRect(x: 0, y: 0, width: m.image.width, height: m.image.height)
        let visible = sample.intersection(imageBounds)
        ctx.setFillColor(NSColor.darkGray.cgColor)
        ctx.fill(zoomRect)
        if !visible.isNull, let crop = m.image.cropping(to: visible) {
            let dest = CGRect(x: zoomRect.minX + (visible.minX - sample.minX) * zoom,
                              y: zoomRect.minY + (visible.minY - sample.minY) * zoom,
                              width: visible.width * zoom, height: visible.height * zoom)
            ctx.saveGState()
            ctx.clip(to: zoomRect)
            ctx.interpolationQuality = .none
            // 视图是翻转坐标系，CGImage 需要再翻一次才能正着画
            ctx.translateBy(x: dest.minX, y: dest.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(crop, in: CGRect(origin: .zero, size: dest.size))
            ctx.restoreGState()
        }

        // 十字准线
        let center = CGRect(x: zoomRect.minX + CGFloat(half) * zoom, y: zoomRect.minY + CGFloat(half) * zoom,
                            width: zoom, height: zoom)
        ctx.setFillColor(ChromeView.accent.withAlphaComponent(0.35).cgColor)
        ctx.fill(CGRect(x: zoomRect.minX, y: center.minY, width: side, height: zoom))
        ctx.fill(CGRect(x: center.minX, y: zoomRect.minY, width: zoom, height: side))
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1)
        ctx.stroke(center.insetBy(dx: 0.5, dy: 0.5))
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.8).cgColor)
        ctx.stroke(zoomRect.insetBy(dx: 0.5, dy: 0.5))
        ctx.restoreGState()

        // 文本
        var y = zoomRect.maxY + 4
        for (i, line) in infoLines.enumerated() {
            let isHint = m.settings.showColor && i == infoLines.count - 1
            let attrs: [NSAttributedString.Key: Any] = [
                .font: isHint ? NSFont.systemFont(ofSize: 10) : NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
                .foregroundColor: isHint ? NSColor.lightGray : NSColor.white,
            ]
            var x = frame.minX + 4
            if i == (m.settings.showCoordinates ? 1 : 0), m.settings.showColor, let c = m.color {
                let swatch = CGRect(x: x, y: y + 2, width: 12, height: 12)
                ctx.setFillColor(CGColor(srgbRed: c.redComponent, green: c.greenComponent, blue: c.blueComponent, alpha: 1))
                ctx.fill(swatch)
                ctx.setStrokeColor(NSColor.white.cgColor)
                ctx.stroke(swatch)
                x += 16
            }
            NSAttributedString(string: line, attributes: attrs).draw(at: CGPoint(x: x, y: y))
            y += lineHeight
        }
    }
}
