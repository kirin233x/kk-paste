import AppKit
import UniformTypeIdentifiers
import KKCore

enum OutputError: LocalizedError {
    case encodeFailed(String)
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .encodeFailed(let f): return "图像编码为 \(f) 失败。"
        case .writeFailed(let m): return "写入文件失败：\(m)"
        }
    }
}

/// 剪贴板与文件输出（基础版）。
@MainActor
enum ImageOutput {
    static func pngData(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    /// 复制图像到剪贴板：同时放 PNG 与 TIFF，兼容各种 App。
    @discardableResult
    static func copy(_ image: CGImage, scale: CGFloat = 1) -> Bool {
        guard let png = pngData(image) else {
            Alerts.show(title: "复制失败", message: OutputError.encodeFailed("PNG").localizedDescription)
            return false
        }
        let pb = NSPasteboard.general
        let item = NSPasteboardItem()
        guard item.setData(png, forType: .png) else { return false }
        // 大图的 TIFF 通常接近原始位图大小，保留无损 PNG 即可。
        if image.width * image.height <= 12_000_000,
           let tiff = NSBitmapImageRep(cgImage: image).tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
        pb.clearContents()
        return pb.writeObjects([item])
    }

    static func defaultFileName(ext: String = "png", date: Date = Date()) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd_HHmmss"
        return "kkpaste_\(f.string(from: date)).\(ext)"
    }

    /// 弹出保存对话框保存 PNG。
    static func saveWithPanel(_ image: CGImage, suggestedName: String? = nil) {
        NSApp.activate()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = suggestedName ?? defaultFileName()
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        write(image, to: url)
    }

    @discardableResult
    static func write(_ image: CGImage, to url: URL) -> Bool {
        guard let data = pngData(image) else {
            Alerts.show(title: "保存失败", message: OutputError.encodeFailed("PNG").localizedDescription)
            return false
        }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            Alerts.show(title: "保存失败", message: error.localizedDescription)
            return false
        }
    }
}
