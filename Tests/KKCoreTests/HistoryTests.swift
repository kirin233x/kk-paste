import XCTest
@testable import KKCore

final class RingBufferTests: XCTestCase {
    func testPushEvictsOldest() {
        var b = RingBuffer<Int>(capacity: 3)
        XCTAssertEqual(b.push(1), [])
        b.push(2)
        b.push(3)
        XCTAssertEqual(b.items, [3, 2, 1])
        XCTAssertEqual(b.push(4), [1])
        XCTAssertEqual(b.items, [4, 3, 2])
    }

    func testShrinkCapacityEvicts() {
        var b = RingBuffer<Int>(capacity: 5)
        (1...5).forEach { b.push($0) }
        XCTAssertEqual(b.setCapacity(2), [3, 2, 1])
        XCTAssertEqual(b.items, [5, 4])
        XCTAssertEqual(b.setCapacity(10), [])
    }

    func testCapacityAtLeastOne() {
        var b = RingBuffer<Int>(capacity: 0)
        b.push(1); b.push(2)
        XCTAssertEqual(b.items, [2])
    }

    func testRemoveAllWhere() {
        var b = RingBuffer<Int>(capacity: 5)
        (1...5).forEach { b.push($0) }
        XCTAssertEqual(b.removeAll { $0 % 2 == 0 }, [4, 2])
        XCTAssertEqual(b.items, [5, 3, 1])
        XCTAssertEqual(b.removeAll { $0 > 100 }, [])
    }

    func testSubscriptOutOfRange() {
        let b = RingBuffer<Int>(capacity: 3)
        XCTAssertNil(b[0])
    }
}

final class HistoryStoreTests: XCTestCase {
    private var root: URL!

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kkpaste-history-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    private func entry(_ offset: TimeInterval) -> HistoryEntry {
        HistoryEntry(date: Date(timeIntervalSince1970: 1_700_000_000 + offset),
                     pixelRect: CGRect(x: 10, y: 20, width: 300, height: 200),
                     displayID: 7, displayFrame: CGRect(x: 0, y: 0, width: 1440, height: 900), displayScale: 2)
    }

    private func folders() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).sorted()
    }

    func testLateEncodingCannotEvictNewerShot() throws {
        let store = HistoryStore(root: root, limit: 2)
        for i in [2, 3, 1] { try store.add(finalPNG: Data([1]), originalPNG: Data([2]), entry: entry(TimeInterval(i))) }
        XCTAssertEqual(store.entries.map(\.date), [entry(3).date, entry(2).date])
        XCTAssertEqual(folders().count, 2)
        XCTAssertEqual(HistoryStore(root: root, limit: 2).entries, store.entries)
    }

    func testLongImageHistoryKeepsOriginalSelectionAndActualSize() throws {
        let store = HistoryStore(root: root, limit: 2)
        let old = entry(1)
        var long = entry(2)
        long.outputSize = CGSize(width: 300, height: 4200)
        for e in [old, long] { try store.add(finalPNG: Data([1]), originalPNG: Data([1]), entry: e) }
        let loaded = HistoryStore(root: root, limit: 2).entries
        XCTAssertEqual(loaded.first?.pixelRect, old.pixelRect)
        XCTAssertEqual(loaded.first?.imageSize, long.outputSize)
        XCTAssertEqual(loaded.last?.imageSize, old.pixelRect.size)
    }

    func testAddPersistsAndEvicts() throws {
        let store = HistoryStore(root: root, limit: 3)
        var added: [HistoryEntry] = []
        for i in 0..<5 {
            added.append(try store.add(finalPNG: Data([UInt8(i)]), originalPNG: Data([0xFF]), entry: entry(TimeInterval(i))))
        }
        XCTAssertEqual(store.entries.map(\.id), added.reversed().prefix(3).map(\.id))
        XCTAssertEqual(folders().count, 3, "被淘汰的记录必须从磁盘删除")
        XCTAssertEqual(try Data(contentsOf: store.finalURL(for: store.entries[0])), Data([4]))
        XCTAssertEqual(try Data(contentsOf: store.originalURL(for: store.entries[0])), Data([0xFF]))
    }

    func testReloadFromDisk() throws {
        let a = HistoryStore(root: root, limit: 3)
        try a.add(finalPNG: Data([1]), originalPNG: Data([1]), entry: entry(1))
        let newest = try a.add(finalPNG: Data([2]), originalPNG: Data([2]), entry: entry(2))
        let b = HistoryStore(root: root, limit: 3)
        XCTAssertEqual(b.entries.count, 2)
        XCTAssertEqual(b.entries.first, newest)
        XCTAssertEqual(b.entries.first?.pixelRect, CGRect(x: 10, y: 20, width: 300, height: 200))
    }

    func testReloadWithSmallerLimitPrunes() throws {
        let a = HistoryStore(root: root, limit: 5)
        for i in 0..<5 { try a.add(finalPNG: Data([1]), originalPNG: Data([1]), entry: entry(TimeInterval(i))) }
        let b = HistoryStore(root: root, limit: 2)
        XCTAssertEqual(b.entries.count, 2)
        XCTAssertEqual(b.entries.first?.date, Date(timeIntervalSince1970: 1_700_000_004))
        XCTAssertEqual(folders().count, 2)
    }

    func testCorruptEntriesSkipped() throws {
        let a = HistoryStore(root: root, limit: 3)
        try a.add(finalPNG: Data([1]), originalPNG: Data([1]), entry: entry(1))
        let bad = root.appendingPathComponent("garbage")
        try FileManager.default.createDirectory(at: bad, withIntermediateDirectories: true)
        try Data("nope".utf8).write(to: bad.appendingPathComponent(HistoryStore.metaName))
        XCTAssertEqual(HistoryStore(root: root, limit: 3).entries.count, 1)
    }

    func testSetLimitAndRemove() throws {
        let store = HistoryStore(root: root, limit: 3)
        for i in 0..<3 { try store.add(finalPNG: Data([1]), originalPNG: Data([1]), entry: entry(TimeInterval(i))) }
        store.setLimit(1)
        XCTAssertEqual(store.entries.count, 1)
        XCTAssertEqual(folders().count, 1)
        store.remove(store.entries[0].id)
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertTrue(folders().isEmpty)
    }

    func testPurgeOlderThanDays() throws {
        let store = HistoryStore(root: root, limit: 10)
        let now = Date(timeIntervalSince1970: 1_700_000_000 + 10 * 86_400)
        // 1 天前、2.9 天前、3.1 天前、9 天前
        for daysAgo in [1.0, 2.9, 3.1, 9.0] {
            try store.add(finalPNG: Data([1]), originalPNG: Data([1]), entry: entry(10 * 86_400 - daysAgo * 86_400))
        }
        XCTAssertEqual(store.purge(olderThanDays: 3, now: now), 2)
        XCTAssertEqual(store.entries.count, 2)
        XCTAssertEqual(folders().count, 2, "过期记录必须从磁盘删除")
        XCTAssertEqual(store.purge(olderThanDays: 0, now: now), 0, "0 表示不按时间清理")
        XCTAssertEqual(store.entries.count, 2)
    }

    func testRemoveOrphans() throws {
        let store = HistoryStore(root: root, limit: 3)
        try store.add(finalPNG: Data([1]), originalPNG: Data([1]), entry: entry(1))
        let orphan = root.appendingPathComponent("half-written")
        try FileManager.default.createDirectory(at: orphan, withIntermediateDirectories: true)
        store.removeOrphans()
        XCTAssertEqual(folders(), [store.entries[0].folder])
    }
}

final class RetentionTests: XCTestCase {
    func testExpiry() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertFalse(Retention.isExpired(now.addingTimeInterval(-2 * 86_400), now: now, days: 3))
        XCTAssertTrue(Retention.isExpired(now.addingTimeInterval(-3 * 86_400 - 1), now: now, days: 3))
        XCTAssertFalse(Retention.isExpired(.distantPast, now: now, days: 0))
        XCTAssertNil(Retention.cutoff(now: now, days: -1))
    }
}

final class PanelDirectoryTests: XCTestCase {
    func testFallsBackWhenEmptyOrMissing() {
        let fallback = URL(fileURLWithPath: "/tmp/fallback-dir")
        XCTAssertEqual(PanelDirectory.resolve(last: "", fallback: fallback), fallback)
        XCTAssertEqual(PanelDirectory.resolve(last: "/nonexistent/\(UUID().uuidString)", fallback: fallback), fallback)
    }

    func testUsesExistingDirectory() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kkpaste-panel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let resolved = PanelDirectory.resolve(last: dir.path, fallback: URL(fileURLWithPath: "/"))
        XCTAssertEqual(resolved.standardizedFileURL.path, dir.standardizedFileURL.path)
    }

    func testLastPanelDirectoryRoundTrips() throws {
        var o = OutputSettings()
        o.lastPanelDirectory = "/Users/me/Desktop"
        let back = try JSONDecoder().decode(OutputSettings.self, from: JSONEncoder().encode(o))
        XCTAssertEqual(back.lastPanelDirectory, "/Users/me/Desktop")
        var r = RecordingSettings()
        r.lastPanelDirectory = "/Users/me/Movies"
        let rb = try JSONDecoder().decode(RecordingSettings.self, from: JSONEncoder().encode(r))
        XCTAssertEqual(rb.lastPanelDirectory, "/Users/me/Movies")
    }
}
