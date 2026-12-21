import AppKit
import ImageIO
import KKCore

/// 截图历史：持久化在 ~/Library/Application Support/kkpaste/History/。
@MainActor
final class HistoryController {
    private(set) var store: HistoryStore
    private var generation = UUID()

    func clear() {
        generation = UUID()
        store.removeAll()
        NotificationCenter.default.post(name: .kkHistoryDidChange, object: nil)
    }

    init(limit: Int) {
        store = HistoryStore(root: Paths.historyDirectory, limit: limit)
    }

    func setLimit(_ n: Int) { store.setLimit(n) }

    var entries: [HistoryEntry] { store.entries }

    /// 记录一次截图（PNG 编码在后台进行）。
    func add(_ result: CaptureResult) {
        let finalImage = result.image
        let original = result.original
        let entry = HistoryEntry(date: result.date, pixelRect: result.pixelRect, displayID: result.display.id,
                                 displayFrame: result.display.frame, displayScale: result.display.scale,
                                 outputSize: CGSize(width: finalImage.width, height: finalImage.height))
        let current = generation
        Task.detached(priority: .utility) {
            let finalData = ImageCodec.png(finalImage)
            let originalData = original === finalImage ? finalData : ImageCodec.png(original)
            await MainActor.run {
                guard self.generation == current else { return }
                guard let finalData, let originalData else {
                    Log.app.error("历史记录编码失败")
                    return
                }
                do {
                    try self.store.add(finalPNG: finalData, originalPNG: originalData, entry: entry)
                    NotificationCenter.default.post(name: .kkHistoryDidChange, object: nil)
                } catch {
                    Log.app.error("写入历史记录失败：\(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    func image(at index: Int, original: Bool = false) -> CGImage? {
        guard let e = store.entry(at: index) else { return nil }
        return ImageCodec.load(original ? store.originalURL(for: e) : store.finalURL(for: e))
    }

    /// 缩略图缓存：菜单每次打开都要显示，不再每次从磁盘解码（历史条目内容不会变，按文件夹名缓存即可）。
    private let thumbCache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 200
        return c
    }()

    func thumbnail(at index: Int, maxPixel: Int) -> NSImage? {
        guard let e = store.entry(at: index) else { return nil }
        let key = "\(e.folder)|\(maxPixel)" as NSString
        if let cached = thumbCache.object(forKey: key) { return cached }
        guard let cg = ImageCodec.thumbnail(store.finalURL(for: e), maxPixel: maxPixel) else { return nil }
        let image = NSImage(cgImage: cg, size: NSSize(width: cg.width / 2, height: cg.height / 2))
        thumbCache.setObject(image, forKey: key)
        return image
    }

    /// 复制第 index 张（0 为最新）到剪贴板。
    @discardableResult
    func copy(at index: Int) -> Bool {
        guard let image = image(at: index) else {
            Toast.show("没有第 \(index + 1) 张截图历史")
            return false
        }
        if ImageOutput.copy(image) {
            Toast.show("已复制第 \(index + 1) 张截图")
            return true
        }
        return false
    }
}

extension Notification.Name {
    static let kkHistoryDidChange = Notification.Name("kkHistoryDidChange")
}

enum ImageCodec {
    static func png(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    static func load(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    static func load(_ data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    static func thumbnail(_ url: URL, maxPixel: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }
}
