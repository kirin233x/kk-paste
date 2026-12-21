import Foundation

public struct HistorySettings: Codable, Equatable {
    /// 截图历史保留数量（1–50）。
    public var limit: Int = 3
    /// 贴图历史保留数量。
    public var pinHistoryLimit: Int = 20
    /// 截图历史与贴图历史的保留天数，过期自动删除（0 = 不按时间清理）。
    public var retentionDays: Int = 3

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = HistorySettings()
        limit = min(50, max(1, c.value(.limit, default: d.limit)))
        pinHistoryLimit = min(200, max(0, c.value(.pinHistoryLimit, default: d.pinHistoryLimit)))
        retentionDays = min(365, max(0, c.value(.retentionDays, default: d.retentionDays)))
    }

    private enum CodingKeys: String, CodingKey { case limit, pinHistoryLimit, retentionDays }
}

public enum ImageFormat: String, Codable, CaseIterable, Identifiable {
    case png, jpeg, tiff, heic, gif, webp
    public var id: String { rawValue }
    public var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        case .tiff: return "tiff"
        case .heic: return "heic"
        case .webp: return "webp"
        case .gif: return "gif"
        }
    }
    public var title: String {
        switch self {
        case .png: return "PNG"
        case .jpeg: return "JPEG"
        case .tiff: return "TIFF"
        case .heic: return "HEIC"
        case .webp: return "WebP（静态）"
        case .gif: return "GIF（静态）"
        }
    }
    /// 是否支持透明通道。
    public var supportsAlpha: Bool { self != .jpeg }

    /// 由文件扩展名推断格式（不区分大小写）。
    public init?(fileExtension ext: String) {
        switch ext.lowercased() {
        case "png": self = .png
        case "jpg", "jpeg": self = .jpeg
        case "tif", "tiff": self = .tiff
        case "heic": self = .heic
        case "webp": self = .webp
        case "gif": self = .gif
        default: return nil
        }
    }
}

public struct OutputSettings: Codable, Equatable {
    public var format: ImageFormat = .png
    /// JPEG / HEIC 质量 1–100。
    public var quality: Int = 90
    public var fileNameTemplate: String = FileNameTemplate.defaultPattern
    /// 快速保存 / 自动保存目录（空表示 ~/Pictures/kkpaste）。
    public var saveDirectory: String = ""
    public var autoSave: Bool = false
    public var applyLayout = false
    public var layoutPreset: PhotoLayout.Options?
    public var showPreview = true
    public var previewOnLeft = false
    public var previewSeconds = 6
    /// 截图确认（Space / Enter）时复制为文件而不是图像数据。
    public var copyAsFile: Bool = false
    public var counter: Int = 1
    public var addBorder: Bool = false
    public var border = BorderStyle()
    public var addShadow: Bool = false
    public var shadow = ShadowStyle()
    /// 自定义命令：{file} 会被替换为图片路径。
    public var customCommands: [CustomCommand] = []
    /// 上一次在保存对话框里选的目录（下次另存为时从这里开始）。
    public var lastPanelDirectory: String = ""

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = OutputSettings()
        format = c.value(.format, default: d.format)
        quality = min(100, max(1, c.value(.quality, default: d.quality)))
        fileNameTemplate = c.value(.fileNameTemplate, default: d.fileNameTemplate)
        saveDirectory = c.value(.saveDirectory, default: d.saveDirectory)
        applyLayout = c.value(.applyLayout, default: d.applyLayout)
        layoutPreset = c.value(.layoutPreset, default: d.layoutPreset)
        showPreview = c.value(.showPreview, default: d.showPreview)
        previewOnLeft = c.value(.previewOnLeft, default: d.previewOnLeft)
        previewSeconds = min(60, max(0, c.value(.previewSeconds, default: d.previewSeconds)))
        autoSave = c.value(.autoSave, default: d.autoSave)
        copyAsFile = c.value(.copyAsFile, default: d.copyAsFile)
        counter = c.value(.counter, default: d.counter)
        addBorder = c.value(.addBorder, default: d.addBorder)
        border = c.value(.border, default: d.border)
        addShadow = c.value(.addShadow, default: d.addShadow)
        shadow = c.value(.shadow, default: d.shadow)
        customCommands = c.value(.customCommands, default: d.customCommands)
        lastPanelDirectory = c.value(.lastPanelDirectory, default: d.lastPanelDirectory)
    }

    private enum CodingKeys: String, CodingKey {
        case format, quality, fileNameTemplate, saveDirectory, autoSave, copyAsFile, counter
        case showPreview, previewOnLeft, previewSeconds, layoutPreset, applyLayout
        case addBorder, border, addShadow, shadow, customCommands, lastPanelDirectory
    }

    /// 另存为对话框的起始目录：上一次选的目录（仍存在时），否则为保存目录。
    public var panelDirectory: URL {
        PanelDirectory.resolve(last: lastPanelDirectory, fallback: resolvedSaveDirectory)
    }

    public var resolvedSaveDirectory: URL {
        if saveDirectory.isEmpty {
            let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
            return pictures.appendingPathComponent("kkpaste", isDirectory: true)
        }
        return URL(fileURLWithPath: (saveDirectory as NSString).expandingTildeInPath, isDirectory: true)
    }
}

public struct CustomCommand: Codable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    /// shell 命令，{file} 替换为（已加引号的）图片路径。
    public var command: String
    public var hotkey: KeyCombo?

    public init(id: UUID = UUID(), name: String, command: String, hotkey: KeyCombo? = nil) {
        self.id = id
        self.name = name
        self.command = command
        self.hotkey = hotkey
    }

    /// 生成要执行的 shell 命令，文件路径用单引号安全转义。
    public func shellCommand(file: String) -> String {
        let quoted = "'" + file.replacingOccurrences(of: "'", with: "'\\''") + "'"
        if command.contains("{file}") {
            return command.replacingOccurrences(of: "{file}", with: quoted)
        }
        return command + " " + quoted
    }
}

/// 「记住上一次保存位置」的判定。
public enum PanelDirectory {
    public static func resolve(last: String, fallback: URL, fileManager: FileManager = .default) -> URL {
        guard !last.isEmpty else { return fallback }
        let url = URL(fileURLWithPath: (last as NSString).expandingTildeInPath, isDirectory: true)
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return fallback }
        return url
    }
}
