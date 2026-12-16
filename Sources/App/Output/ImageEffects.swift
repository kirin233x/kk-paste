import AppKit
import CoreGraphics
import KKCore

/// 输出时的图像效果：圆角、阴影、边框。
enum ImageEffects {
    static func makeContext(width: Int, height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// 圆角（透明角）。radius 单位为像素。
    static func roundCorners(_ image: CGImage, radius: Double) -> CGImage? {
        let w = image.width, h = image.height
        guard let ctx = makeContext(width: w, height: h) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        let r = min(CGFloat(radius), CGFloat(min(w, h)) / 2)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil))
        ctx.clip()
        ctx.draw(image, in: rect)
        return ctx.makeImage()
    }

    /// 边框 + 阴影。参数单位为像素。
    static func decorate(_ image: CGImage, border: BorderStyle?, shadow: ShadowStyle?) -> CGImage? {
        let bw = CGFloat(border?.width ?? 0)
        let blur = CGFloat(shadow?.radius ?? 0)
        let offset = CGSize(width: shadow?.offsetX ?? 0, height: shadow?.offsetY ?? 0)
        let pad = shadow == nil ? 0 : blur * 2 + max(abs(offset.width), abs(offset.height))
        let contentW = CGFloat(image.width) + bw * 2
        let contentH = CGFloat(image.height) + bw * 2
        let w = Int(ceil(contentW + pad * 2)), h = Int(ceil(contentH + pad * 2))
        guard let ctx = makeContext(width: w, height: h) else { return nil }
        let contentRect = CGRect(x: pad, y: pad, width: contentW, height: contentH)
        if let s = shadow {
            ctx.saveGState()
            // CG 坐标 y 向上，offsetY 正值表示向下偏移
            ctx.setShadow(offset: CGSize(width: offset.width, height: -offset.height), blur: blur,
                          color: s.color.cgColor)
            ctx.setFillColor(border?.color.cgColor ?? CGColor(gray: 1, alpha: 1))
            ctx.fill(contentRect)
            ctx.restoreGState()
        }
        if let b = border, b.width > 0 {
            ctx.setFillColor(b.color.cgColor)
            ctx.fill(contentRect)
        }
        ctx.draw(image, in: contentRect.insetBy(dx: bw, dy: bw))
        return ctx.makeImage()
    }
}

extension RGBAColor {
    var cgColor: CGColor {
        CGColor(srgbRed: redComponent, green: greenComponent, blue: blueComponent, alpha: alphaComponent)
    }

    var nsColor: NSColor {
        NSColor(srgbRed: redComponent, green: greenComponent, blue: blueComponent, alpha: alphaComponent)
    }

    init(nsColor: NSColor) {
        let c = nsColor.usingColorSpace(.sRGB) ?? .black
        self.init(red: Double(c.redComponent), green: Double(c.greenComponent),
                  blue: Double(c.blueComponent), alpha: Double(c.alphaComponent))
    }
}
