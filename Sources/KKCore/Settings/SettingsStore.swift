import Foundation

/// 设置文件的读写。读失败（文件损坏）时备份原文件并回落到默认设置，不会静默丢弃。
public final class SettingsStore {
    public struct LoadResult {
        public let settings: AppSettings
        /// 文件存在但无法解析时的错误。
        public let error: Error?
        /// 损坏文件被移动到的位置。
        public let backupURL: URL?
    }

    public let fileURL: URL
    private let fileManager: FileManager

    public init(fileURL: URL, fileManager: FileManager = .default) {
        self.fileURL = fileURL
        self.fileManager = fileManager
    }

    public func load() -> LoadResult {
        guard fileManager.fileExists(atPath: fileURL.path) else {
            return LoadResult(settings: AppSettings(), error: nil, backupURL: nil)
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let settings = try JSONDecoder().decode(AppSettings.self, from: data)
            return LoadResult(settings: settings, error: nil, backupURL: nil)
        } catch {
            Log.settings.error("设置文件解析失败：\(error.localizedDescription, privacy: .public)")
            let stamp = Int(Date().timeIntervalSince1970)
            let backup = fileURL.deletingPathExtension()
                .appendingPathExtension("corrupt-\(stamp)")
                .appendingPathExtension(fileURL.pathExtension)
            var movedTo: URL?
            do {
                try fileManager.moveItem(at: fileURL, to: backup)
                movedTo = backup
            } catch {
                Log.settings.error("备份损坏的设置文件失败：\(error.localizedDescription, privacy: .public)")
            }
            return LoadResult(settings: AppSettings(), error: error, backupURL: movedTo)
        }
    }

    public func save(_ settings: AppSettings) throws {
        try fileManager.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(settings)
        try data.write(to: fileURL, options: .atomic)
    }
}
