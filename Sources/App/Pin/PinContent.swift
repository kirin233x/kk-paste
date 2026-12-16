import AppKit
import ImageIO
import UniformTypeIdentifiers
import KKCore

/// 贴图内容。
enum PinContent {
    /// 静态图像；pointSize 为显示尺寸（point）。
    case image(CGImage, pointSize: CGSize)
    /// GIF 动图。
    case animated(frames: [CGImage], delays: [Double], pointSize: CGSize)
    /// 色卡。
    case color(RGBAColor, format: ColorFormat)

    var pointSize: CGSize {
        switch self {
        case .image(_, let s), .animated(_, _, let s): return s
        case .color: return CGSize(width: 200, height: 140)
        }
    }

    /// 首帧 / 静态图（色卡渲染后的图）。
    var staticImage: CGImage? {
        switch self {
        case .image(let img, _): return img
        case .animated(let frames, _, _): return frames.first
        case .color(let c, let f): return ColorCardRenderer.render(c, format: f, scale: 2)
        }
    }
}

enum PinContentError: LocalizedError {
    case emptyClipboard
    case unsupported
    case unreadableFile(String)

    var errorDescription: String? {
        switch self {
        case .emptyClipboard: return "剪贴板为空。"
        case .unsupported: return "剪贴板中没有可以贴出的内容（支持图片、文本、颜色值、图片文件）。"
        case .unreadableFile(let p): return "无法读取图片文件：\(p)"
        }
    }
}

@MainActor
enum PinContentLoader {
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "tiff", "tif", "heic", "heif", "bmp", "webp", "ico", "icns"]

    /// 从剪贴板读取：图片文件 / 图片数据 / 颜色 / 文本 / 富文本 / HTML。
    static func fromPasteboard(_ pb: NSPasteboard, settings: PinSettings) throws -> PinContent {
        guard let types = pb.types, !types.isEmpty else { throw PinContentError.emptyClipboard }

        // 1. Finder 复制的文件
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let url = urls.first(where: { imageExtensions.contains($0.pathExtension.lowercased()) }) {
            return try fromFile(url)
        }
        // 2. GIF 数据（浏览器复制动图）
        if let gif = pb.data(forType: NSPasteboard.PasteboardType(UTType.gif.identifier)), let c = fromImageData(gif) {
            return c
        }
        // 3. 图片数据
        for type in [NSPasteboard.PasteboardType.png, .tiff, NSPasteboard.PasteboardType(UTType.jpeg.identifier),
                     NSPasteboard.PasteboardType(UTType.heic.identifier)] {
            if let data = pb.data(forType: type), let c = fromImageData(data) { return c }
        }
        if let image = NSImage(pasteboard: pb), let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return .image(cg, pointSize: image.size)
        }
        // 4. 纯文本：颜色值 / 图片路径 / 网络图片地址以外的普通文本
        if let text = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            if let color = ColorParser.parse(text) {
                return .color(color, format: guessFormat(text))
            }
            let expanded = (text as NSString).expandingTildeInPath
            if !text.contains("\n"), expanded.hasPrefix("/"), FileManager.default.fileExists(atPath: expanded),
               imageExtensions.contains((expanded as NSString).pathExtension.lowercased()) {
                return try fromFile(URL(fileURLWithPath: expanded))
            }
            if text.hasPrefix("file://"), let url = URL(string: text), url.isFileURL,
               imageExtensions.contains(url.pathExtension.lowercased()) {
                return try fromFile(url)
            }
        }
        // 5. 富文本 / HTML / 纯文本 → 渲染成图片
        if let rtf = pb.data(forType: .rtf), let attr = NSAttributedString(rtf: rtf, documentAttributes: nil) {
            return renderText(attr, settings: settings)
        }
        if let html = pb.data(forType: .html),
           let attr = NSAttributedString(html: html, options: [.characterEncoding: String.Encoding.utf8.rawValue],
                                         documentAttributes: nil) {
            return renderText(attr, settings: settings)
        }
        if let text = pb.string(forType: .string), !text.isEmpty {
            let attr = NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: settings.textFontSize),
                .foregroundColor: NSColor.black,
            ])
            return renderText(attr, settings: settings)
        }
        throw PinContentError.unsupported
    }

    static func guessFormat(_ text: String) -> ColorFormat {
        let t = text.lowercased()
        if t.hasPrefix("rgb") { return .rgb }
        if t.hasPrefix("hsl") { return .hsl }
        if t.hasPrefix("hsv") || t.hasPrefix("hsb") { return .hsv }
        return .hex
    }

    static func fromFile(_ url: URL) throws -> PinContent {
        guard let data = try? Data(contentsOf: url), let c = fromImageData(data) else {
            throw PinContentError.unreadableFile(url.path)
        }
        return c
    }

    /// 解码图片数据；多帧 GIF 解码为动图。
    static func fromImageData(_ data: Data) -> PinContent? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let count = CGImageSourceGetCount(src)
        guard count > 0, let first = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let size = pointSize(of: first, source: src)
        let isGIF = (CGImageSourceGetType(src) as String?) == UTType.gif.identifier
        if isGIF && count > 1 {
            var frames: [CGImage] = []
            var delays: [Double] = []
            for i in 0..<min(count, 2000) {
                guard let img = CGImageSourceCreateImageAtIndex(src, i, nil) else { continue }
                frames.append(img)
                delays.append(gifDelay(src, index: i))
            }
            return .animated(frames: frames, delays: delays, pointSize: size)
        }
        return .image(first, pointSize: size)
    }

    private static func gifDelay(_ src: CGImageSource, index: Int) -> Double {
        guard let props = CGImageSourceCopyPropertiesAtIndex(src, index, nil) as? [CFString: Any],
              let gif = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] else { return 0.1 }
        let d = (gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? (gif[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
        return d < 0.02 ? 0.1 : d
    }

    /// 根据 DPI 推算显示尺寸（144 DPI 的 Retina 截图按一半尺寸显示）。
    private static func pointSize(of image: CGImage, source: CGImageSource) -> CGSize {
        var scale: CGFloat = 1
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let dpi = props[kCGImagePropertyDPIWidth] as? Double, dpi > 72 {
            scale = CGFloat(dpi / 72).rounded()
        }
        return CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
    }

    /// 文本渲染成图片（白底、带内边距）。
    static func renderText(_ text: NSAttributedString, settings: PinSettings) -> PinContent {
        let maxWidth = CGFloat(settings.textMaxWidth)
        let padding: CGFloat = 12
        let bounds = text.boundingRect(with: NSSize(width: maxWidth, height: 100_000),
                                       options: [.usesLineFragmentOrigin, .usesFontLeading])
        let size = NSSize(width: ceil(min(maxWidth, bounds.width)) + padding * 2,
                          height: ceil(bounds.height) + padding * 2)
        let scale: CGFloat = NSScreen.main?.backingScaleFactor ?? 2
        let image = NSImage(size: size, flipped: true) { rect in
            NSColor.white.setFill()
            rect.fill()
            text.draw(with: NSRect(x: padding, y: padding, width: size.width - padding * 2, height: size.height - padding * 2),
                      options: [.usesLineFragmentOrigin, .usesFontLeading])
            return true
        }
        var proposed = NSRect(origin: .zero, size: NSSize(width: size.width * scale, height: size.height * scale))
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        rep?.size = size
        if let rep {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            image.draw(in: NSRect(origin: .zero, size: size))
            NSGraphicsContext.restoreGraphicsState()
            if let cg = rep.cgImage { return .image(cg, pointSize: size) }
        }
        let cg = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil)!
        return .image(cg, pointSize: size)
    }
}

/// 色卡渲染：上方大色块，下方颜色值文本。
enum ColorCardRenderer {
    static let size = CGSize(width: 200, height: 140)

    static func render(_ color: RGBAColor, format: ColorFormat, scale: CGFloat) -> CGImage? {
        let w = Int(size.width * scale), h = Int(size.height * scale)
        guard let ctx = ImageEffects.makeContext(width: w, height: h) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        let full = CGRect(origin: .zero, size: size)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(full)
        let swatch = CGRect(x: 0, y: 36, width: size.width, height: size.height - 36)
        ctx.setFillColor(color.cgColor)
        ctx.fill(swatch)
        let text = format.string(for: color)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 14, weight: .medium),
            .foregroundColor: NSColor.black,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        let bounds = CTLineGetBoundsWithOptions(line, [])
        ctx.textPosition = CGPoint(x: (size.width - bounds.width) / 2, y: 12)
        CTLineDraw(line, ctx)
        return ctx.makeImage()
    }
}
