import CoreGraphics
import Foundation

/// 定长环形缓冲：最新的在前，超出容量时淘汰最旧的。
public struct RingBuffer<Element> {
    public private(set) var items: [Element] = []
    public private(set) var capacity: Int

    public init(capacity: Int) {
        self.capacity = max(1, capacity)
    }

    /// 插入到最前，返回被淘汰的元素。
    @discardableResult
    public mutating func push(_ e: Element) -> [Element] {
        items.insert(e, at: 0)
        return trim()
    }

    /// 修改容量，返回被淘汰的元素。
    @discardableResult
    public mutating func setCapacity(_ n: Int) -> [Element] {
        capacity = max(1, n)
        return trim()
    }

    /// 从已有（新→旧排序）的元素恢复。
    @discardableResult
    public mutating func restore(_ elements: [Element]) -> [Element] {
        items = elements
        return trim()
    }

    @discardableResult
    public mutating func remove(at index: Int) -> Element? {
        guard items.indices.contains(index) else { return nil }
        return items.remove(at: index)
    }

    /// 移除满足条件的元素，返回被移除的元素。
    @discardableResult
    public mutating func removeAll(where shouldRemove: (Element) -> Bool) -> [Element] {
        let removed = items.filter(shouldRemove)
        guard !removed.isEmpty else { return [] }
        items.removeAll(where: shouldRemove)
        return removed
    }

    private mutating func trim() -> [Element] {
        guard items.count > capacity else { return [] }
        let evicted = Array(items[capacity...])
        items.removeLast(items.count - capacity)
        return evicted
    }

    public var count: Int { items.count }
    public subscript(i: Int) -> Element? { items.indices.contains(i) ? items[i] : nil }
}

/// 按天数的保留策略。days <= 0 表示不按时间清理。
public enum Retention {
    /// 早于此时刻的记录视为过期；不按时间清理时返回 nil。
    public static func cutoff(now: Date, days: Int) -> Date? {
        guard days > 0 else { return nil }
        return now.addingTimeInterval(-Double(days) * 86_400)
    }

    public static func isExpired(_ date: Date, now: Date, days: Int) -> Bool {
        guard let c = cutoff(now: now, days: days) else { return false }
        return date < c
    }
}

/// 一条截图历史的元数据。
public struct HistoryEntry: Codable, Equatable, Identifiable {
    public var id: UUID
    public var date: Date
    /// 选区（所在显示器像素坐标，左上原点）。
    public var pixelRect: CGRect
    /// 长图和背景排版的成图尺寸可能与重截选区不同。旧记录沿用选区尺寸。
    public var outputSize: CGSize?
    public var imageSize: CGSize { outputSize ?? pixelRect.size }
    public var displayID: UInt32
    /// 当时显示器的 AppKit 全局 frame 与缩放。
    public var displayFrame: CGRect
    public var displayScale: CGFloat
    /// 文件夹名（相对于历史目录）。
    public var folder: String

    public init(id: UUID = UUID(), date: Date = Date(), pixelRect: CGRect, displayID: UInt32,
                displayFrame: CGRect, displayScale: CGFloat, folder: String? = nil, outputSize: CGSize? = nil) {
        self.id = id
        self.date = date
        self.pixelRect = pixelRect
        self.outputSize = outputSize
        self.displayID = displayID
        self.displayFrame = displayFrame
        self.displayScale = displayScale
        self.folder = folder ?? HistoryEntry.folderName(date: date, id: id)
    }

    static func folderName(date: Date, id: UUID) -> String {
        let ms = Int64((date.timeIntervalSince1970 * 1000).rounded())
        return "\(ms)-\(id.uuidString)"
    }
}

/// 截图历史的持久化存储。目录结构：
/// <root>/<毫秒时间戳>-<UUID>/{final.png, original.png, meta.json}
public final class HistoryStore {
    public static let finalName = "final.png"
    public static let originalName = "original.png"
    public static let metaName = "meta.json"

    public let root: URL
    private var buffer: RingBuffer<HistoryEntry>
    private let fileManager: FileManager

    public init(root: URL, limit: Int, fileManager: FileManager = .default) {
        self.root = root
        self.fileManager = fileManager
        buffer = RingBuffer(capacity: limit)
        load()
    }

    /// 最新的在前。
    public var entries: [HistoryEntry] { buffer.items }
    public var limit: Int { buffer.capacity }

    public func entry(at index: Int) -> HistoryEntry? { buffer[index] }

    public func finalURL(for e: HistoryEntry) -> URL {
        root.appendingPathComponent(e.folder).appendingPathComponent(Self.finalName)
    }

    public func originalURL(for e: HistoryEntry) -> URL {
        root.appendingPathComponent(e.folder).appendingPathComponent(Self.originalName)
    }

    /// 从磁盘加载，跳过损坏的条目，超出上限的删除。
    public func load() {
        var found: [HistoryEntry] = []
        let decoder = JSONDecoder()
        if let dirs = try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            for dir in dirs {
                let metaURL = dir.appendingPathComponent(Self.metaName)
                guard let data = try? Data(contentsOf: metaURL),
                      var entry = try? decoder.decode(HistoryEntry.self, from: data) else { continue }
                entry.folder = dir.lastPathComponent
                guard fileManager.fileExists(atPath: finalURL(for: entry).path) else { continue }
                found.append(entry)
            }
        }
        found.sort { $0.date > $1.date }
        let evicted = buffer.restore(found)
        delete(evicted)
    }

    /// 写入一条新记录，返回该记录。超过上限时自动删除最旧的。
    @discardableResult
    public func add(finalPNG: Data, originalPNG: Data, entry: HistoryEntry) throws -> HistoryEntry {
        let dir = root.appendingPathComponent(entry.folder, isDirectory: true)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            try finalPNG.write(to: dir.appendingPathComponent(Self.finalName), options: .atomic)
            try originalPNG.write(to: dir.appendingPathComponent(Self.originalName), options: .atomic)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(entry).write(to: dir.appendingPathComponent(Self.metaName), options: .atomic)
        } catch {
            try? fileManager.removeItem(at: dir)
            throw error
        }
        // PNG 在后台编码，大图可能晚于后截的小图完成。先按截图时间插入，再淘汰。
        var ordered = buffer.items
        let index = ordered.firstIndex { $0.date <= entry.date } ?? ordered.endIndex
        ordered.insert(entry, at: index)
        delete(buffer.restore(ordered))
        return entry
    }

    public func setLimit(_ n: Int) {
        delete(buffer.setCapacity(n))
    }

    /// 删除超过保留天数的记录（含磁盘文件），返回删除条数。
    @discardableResult
    public func purge(olderThanDays days: Int, now: Date = Date()) -> Int {
        let removed = buffer.removeAll { Retention.isExpired($0.date, now: now, days: days) }
        delete(removed)
        return removed.count
    }

    /// 历史目录中不属于任何记录的文件夹（写入中断、损坏的残留），一并删除。
    public func removeOrphans() {
        let known = Set(buffer.items.map(\.folder))
        for dir in (try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        where !known.contains(dir.lastPathComponent) {
            try? fileManager.removeItem(at: dir)
        }
    }

    public func remove(_ id: UUID) {
        guard let i = buffer.items.firstIndex(where: { $0.id == id }), let e = buffer.remove(at: i) else { return }
        delete([e])
    }

    public func removeAll() {
        let all = buffer.items
        buffer.restore([])
        delete(all)
    }

    private func delete(_ entries: [HistoryEntry]) {
        for e in entries {
            try? fileManager.removeItem(at: root.appendingPathComponent(e.folder))
        }
    }
}
