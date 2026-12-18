#if canImport(AppKit)
import AppKit

/// 一个拖拽项提供两种表示。文件接收区可以直接读取 URL，富文本编辑器也能提取 PNG。
@MainActor
public enum PNGTransfer {
    public static func temporaryFile(_ data: Data) throws -> URL {
        let fm = FileManager.default
        let dir = Paths.tempDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = dir.appendingPathComponent("kkpaste-\(UUID().uuidString.prefix(8)).png")
        do {
            try data.write(to: url, options: .withoutOverwriting)
            return url
        } catch {
            try? fm.removeItem(at: dir)
            throw error
        }
    }

    public static func item(for url: URL) throws -> NSPasteboardItem {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard url.isFileURL, info.isRegularFile == true, let size = info.fileSize, size > 0 else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let item = NSPasteboardItem()
        guard item.setString(url.absoluteString, forType: .fileURL) else { throw CocoaError(.fileWriteUnknown) }
        // 超大文件只传 URL，避免向 pasteboard 服务再发送整份内容。
        if size <= 32 * 1024 * 1024 {
            item.setData(try Data(contentsOf: url, options: .mappedIfSafe), forType: .png)
        }
        return item
    }

    public static func copy(_ url: URL) -> Bool {
        guard let item = try? item(for: url) else { return false }
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.writeObjects([item])
    }
}
#endif
