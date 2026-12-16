import Foundation

public enum Theme: String, Codable, CaseIterable, Identifiable {
    case system, light, dark
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
}

/// 某个动作的用户绑定；combo 为 nil 表示用户主动清除了绑定。
public struct HotkeyBinding: Codable, Equatable {
    public var combo: KeyCombo?
    public init(combo: KeyCombo?) { self.combo = combo }
}

/// 快捷键设置：只保存与默认值不同的覆盖项，默认值变化时用户没改过的动作自动跟随。
public struct HotkeySettings: Codable, Equatable {
    /// key 为 AppAction.rawValue。未知的 key（例如旧版本的动作）在解析时会被忽略。
    public var overrides: [String: HotkeyBinding]

    public init(overrides: [String: HotkeyBinding] = [:]) {
        self.overrides = overrides
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        overrides = (try? c.decodeIfPresent([String: HotkeyBinding].self, forKey: .overrides)) ?? [:]
    }

    private enum CodingKeys: String, CodingKey { case overrides }

    public func combo(for action: AppAction) -> KeyCombo? {
        if let o = overrides[action.rawValue] { return o.combo }
        return action.defaultCombo
    }

    public func isCustomized(_ action: AppAction) -> Bool {
        overrides[action.rawValue] != nil
    }

    public mutating func set(_ combo: KeyCombo?, for action: AppAction) {
        if combo == action.defaultCombo {
            overrides.removeValue(forKey: action.rawValue)
        } else {
            overrides[action.rawValue] = HotkeyBinding(combo: combo)
        }
    }

    public mutating func reset(_ action: AppAction) {
        overrides.removeValue(forKey: action.rawValue)
    }

    public mutating func resetAll() {
        overrides.removeAll()
    }

    /// 当前所有生效的绑定。
    public func resolved() -> [AppAction: KeyCombo] {
        var result: [AppAction: KeyCombo] = [:]
        for action in AppAction.allCases {
            if let combo = combo(for: action) { result[action] = combo }
        }
        return result
    }
}

/// 全部用户设置。以 JSON 存储，解析时缺失或无法识别的字段回落到默认值，保证向前 / 向后兼容。
public struct AppSettings: Codable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var theme: Theme
    public var hotkeys: HotkeySettings
    public var hasCompletedOnboarding: Bool
    public var capture = CaptureSettings()
    public var history = HistorySettings()
    public var output = OutputSettings()
    public var pin = PinSettings()
    public var annotation = AnnotationSettings()
    public var recording = RecordingSettings()
    public var advanced = AdvancedSettings()

    public init(schemaVersion: Int = AppSettings.currentSchemaVersion,
                theme: Theme = .system,
                hotkeys: HotkeySettings = HotkeySettings(),
                hasCompletedOnboarding: Bool = false) {
        self.schemaVersion = schemaVersion
        self.theme = theme
        self.hotkeys = hotkeys
        self.hasCompletedOnboarding = hasCompletedOnboarding
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, theme, hotkeys, hasCompletedOnboarding, capture, history, output, pin, annotation, recording, advanced
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        schemaVersion = (try? c.decodeIfPresent(Int.self, forKey: .schemaVersion)) ?? d.schemaVersion
        theme = (try? c.decodeIfPresent(Theme.self, forKey: .theme)) ?? d.theme
        hotkeys = (try? c.decodeIfPresent(HotkeySettings.self, forKey: .hotkeys)) ?? d.hotkeys
        hasCompletedOnboarding = (try? c.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding))
            ?? d.hasCompletedOnboarding
        capture = c.value(.capture, default: d.capture)
        history = c.value(.history, default: d.history)
        output = c.value(.output, default: d.output)
        pin = c.value(.pin, default: d.pin)
        annotation = c.value(.annotation, default: d.annotation)
        recording = c.value(.recording, default: d.recording)
        advanced = c.value(.advanced, default: d.advanced)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(AppSettings.currentSchemaVersion, forKey: .schemaVersion)
        try c.encode(theme, forKey: .theme)
        try c.encode(hotkeys, forKey: .hotkeys)
        try c.encode(hasCompletedOnboarding, forKey: .hasCompletedOnboarding)
        try c.encode(capture, forKey: .capture)
        try c.encode(history, forKey: .history)
        try c.encode(output, forKey: .output)
        try c.encode(pin, forKey: .pin)
        try c.encode(annotation, forKey: .annotation)
        try c.encode(recording, forKey: .recording)
        try c.encode(advanced, forKey: .advanced)
    }
}
