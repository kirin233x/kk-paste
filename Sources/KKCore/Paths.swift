import Foundation

/// 应用的数据目录。所有持久化文件都放在 ~/Library/Application Support/kkpaste/ 下。
public enum Paths {
    public static let appFolderName = "kkpaste"

    public static var applicationSupport: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(appFolderName, isDirectory: true)
    }

    public static var historyDirectory: URL {
        applicationSupport.appendingPathComponent("History", isDirectory: true)
    }

    public static var pinHistoryDirectory: URL {
        applicationSupport.appendingPathComponent("PinHistory", isDirectory: true)
    }

    /// 截图工程（.kkshot）的默认目录；与历史一样按保留天数自动清理。
    public static var projectsDirectory: URL {
        applicationSupport.appendingPathComponent("Projects", isDirectory: true)
    }

    public static var tempDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("kkpaste", isDirectory: true)
    }

    public static var settingsFile: URL {
        applicationSupport.appendingPathComponent("settings.json", isDirectory: false)
    }
}
