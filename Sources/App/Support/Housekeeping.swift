import Foundation
import KKCore

/// 定期清理磁盘上的数据：
/// - 截图历史、贴图历史：超过保留天数的删除；
/// - 截图工程默认目录（Projects）：超过保留天数的删除；
/// - 临时目录（复制为文件、分享、自定义命令、GIF 中间文件）：超过 1 天的删除。
/// 启动时清理一次，之后每小时一次。只删 kkpaste 自己的数据目录，不碰用户保存的文件和录屏。
@MainActor
final class Housekeeping {
    private let settings: SettingsModel
    private let history: HistoryController
    private let pinHistory: PinHistory
    private var timer: Timer?

    /// 临时文件保留时长。复制为文件后剪贴板引用的就是这些文件，留足一天以免粘贴时文件已不在。
    static let tempMaxAge: TimeInterval = 86_400

    init(settings: SettingsModel, history: HistoryController, pinHistory: PinHistory) {
        self.settings = settings
        self.history = history
        self.pinHistory = pinHistory
    }

    func start() {
        run()
        history.store.removeOrphans()
        let t = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.run() }
        }
        t.tolerance = 300
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func run() {
        let days = settings.settings.history.retentionDays
        let removed = history.store.purge(olderThanDays: days)
        if removed > 0 {
            Log.app.info("已清理 \(removed) 条过期截图历史")
            NotificationCenter.default.post(name: .kkHistoryDidChange, object: nil)
        }
        let pinRemoved = pinHistory.purge(olderThanDays: days)
        if pinRemoved > 0 { Log.app.info("已清理 \(pinRemoved) 条过期贴图历史") }
        let dir = Paths.tempDirectory
        let projects = Paths.projectsDirectory
        Task.detached(priority: .background) {
            Self.cleanTemp(dir, maxAge: Self.tempMaxAge)
            // 截图工程目录与历史同样按保留天数清理（0 = 不按时间清理）
            if days > 0 { Self.cleanTemp(projects, maxAge: Double(days) * 86_400) }
        }
    }

    /// 删除目录下修改时间早于 maxAge 的顶层条目。
    nonisolated static func cleanTemp(_ dir: URL, maxAge: TimeInterval, now: Date = Date()) {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys) else { return }
        for url in items {
            let date = (try? url.resourceValues(forKeys: Set(keys)))?.contentModificationDate ?? .distantPast
            if now.timeIntervalSince(date) > maxAge {
                try? fm.removeItem(at: url)
            }
        }
    }
}
