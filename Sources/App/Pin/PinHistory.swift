import AppKit
import KKCore

/// 被关闭的贴图历史（可恢复）。目录：~/Library/Application Support/kkpaste/PinHistory/<id>/{image.png|image.gif, meta.json}
@MainActor
final class PinHistory {
    struct Meta: Codable {
        var id: UUID
        var date: Date
        var frame: CGRect
        var state: PinState
        var isGIF: Bool
        var pointSize: CGSize
        var color: RGBAColor?
        var colorFormat: ColorFormat?
    }

    private let root = Paths.pinHistoryDirectory
    private var buffer: RingBuffer<Meta>

    init(limit: Int) {
        self.limit = limit
        buffer = RingBuffer(capacity: limit)
        load()
    }

    var entries: [Meta] { buffer.items }

    /// 0 表示不记录贴图历史。
    private var limit: Int

    func setLimit(_ n: Int) {
        limit = n
        if n <= 0 { clear() } else { delete(buffer.setCapacity(n)) }
    }

    /// 删除超过保留天数的记录，返回删除条数。
    @discardableResult
    func purge(olderThanDays days: Int, now: Date = Date()) -> Int {
        let removed = buffer.removeAll { Retention.isExpired($0.date, now: now, days: days) }
        delete(removed)
        return removed.count
    }

    private func dir(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }

    private func load() {
        var metas: [Meta] = []
        let decoder = JSONDecoder()
        for d in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
            if let data = try? Data(contentsOf: d.appendingPathComponent("meta.json")),
               let m = try? decoder.decode(Meta.self, from: data) {
                metas.append(m)
            }
        }
        metas.sort { $0.date > $1.date }
        delete(buffer.restore(metas))
    }

    func record(_ pin: PinWindow) {
        guard limit > 0 else { return }
        var meta = Meta(id: UUID(), date: Date(), frame: pin.frame, state: pin.state, isGIF: false,
                        pointSize: pin.contentPointSize, color: nil, colorFormat: nil)
        meta.state.passthrough = false
        let folder = dir(meta.id)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            switch pin.content {
            case .color(let c, let f):
                meta.color = c
                meta.colorFormat = f
            case .animated:
                if let data = pin.sourceData {
                    meta.isGIF = true
                    try data.write(to: folder.appendingPathComponent("image.gif"))
                } else if let img = pin.content.staticImage, let png = ImageCodec.png(img) {
                    try png.write(to: folder.appendingPathComponent("image.png"))
                }
            case .image(let img, _):
                guard let png = ImageCodec.png(img) else { throw OutputError.encodeFailed("PNG") }
                try png.write(to: folder.appendingPathComponent("image.png"))
            }
            try JSONEncoder().encode(meta).write(to: folder.appendingPathComponent("meta.json"))
            delete(buffer.push(meta))
        } catch {
            try? FileManager.default.removeItem(at: folder)
            Log.app.error("保存贴图历史失败：\(error.localizedDescription, privacy: .public)")
        }
    }

    /// 取出（并从历史中移除）一条记录对应的内容。
    func take(_ id: UUID) -> (PinContent, Meta, Data?)? {
        guard let index = buffer.items.firstIndex(where: { $0.id == id }), let meta = buffer[index] else { return nil }
        let folder = dir(id)
        var content: PinContent?
        var data: Data?
        if let c = meta.color {
            content = .color(c, format: meta.colorFormat ?? .hex)
        } else if meta.isGIF, let d = try? Data(contentsOf: folder.appendingPathComponent("image.gif")) {
            data = d
            content = PinContentLoader.fromImageData(d)
        } else if let img = ImageCodec.load(folder.appendingPathComponent("image.png")) {
            content = .image(img, pointSize: meta.pointSize)
        }
        buffer.remove(at: index)
        try? FileManager.default.removeItem(at: folder)
        guard let content else { return nil }
        return (content, meta, data)
    }

    private let thumbCache: NSCache<NSUUID, NSImage> = {
        let c = NSCache<NSUUID, NSImage>()
        c.countLimit = 200
        return c
    }()

    /// 带缓存的缩略图（菜单每次打开都要用）。
    func thumbnail(_ meta: Meta) -> NSImage? {
        let key = meta.id as NSUUID
        if let cached = thumbCache.object(forKey: key) { return cached }
        let image = makeThumbnail(meta)
        if let image { thumbCache.setObject(image, forKey: key) }
        return image
    }

    private func makeThumbnail(_ meta: Meta) -> NSImage? {
        if let c = meta.color {
            let img = NSImage(size: NSSize(width: 32, height: 20))
            img.lockFocus()
            c.nsColor.setFill()
            NSRect(x: 0, y: 0, width: 32, height: 20).fill()
            img.unlockFocus()
            return img
        }
        let file = dir(meta.id).appendingPathComponent(meta.isGIF ? "image.gif" : "image.png")
        guard let cg = ImageCodec.thumbnail(file, maxPixel: 96) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width / 2, height: cg.height / 2))
    }

    func clear() {
        delete(buffer.items)
        buffer.restore([])
    }

    private func delete(_ metas: [Meta]) {
        for m in metas { try? FileManager.default.removeItem(at: dir(m.id)) }
    }
}
