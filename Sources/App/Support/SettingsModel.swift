import Foundation
import Combine
import KKCore

/// 设置的可观察包装：所有修改通过 update(_:) 进行，自动保存并通知变化。
@MainActor
final class SettingsModel: ObservableObject {
    @Published private(set) var settings: AppSettings
    private(set) var loadError: String?
    var onChange: ((AppSettings, AppSettings) -> Void)?

    private let store: SettingsStore

    init(store: SettingsStore = SettingsStore(fileURL: Paths.settingsFile)) {
        self.store = store
        let result = store.load()
        settings = result.settings
        if let error = result.error {
            var message = error.localizedDescription
            if let backup = result.backupURL { message += "\n原文件已备份到：\(backup.path)" }
            loadError = message
        }
    }

    func update(_ body: (inout AppSettings) -> Void) {
        let old = settings
        var new = settings
        body(&new)
        guard new != old else { return }
        settings = new
        do {
            try store.save(new)
        } catch {
            Log.settings.error("保存设置失败：\(error.localizedDescription, privacy: .public)")
            Alerts.show(title: "保存设置失败", message: error.localizedDescription)
        }
        onChange?(old, new)
    }

    /// 整体替换（用于导入）。
    func replace(with new: AppSettings) {
        update { $0 = new }
    }

    // MARK: 快捷键便捷方法

    func combo(for action: AppAction) -> KeyCombo? { settings.hotkeys.combo(for: action) }
    func isCustomized(_ action: AppAction) -> Bool { settings.hotkeys.isCustomized(action) }
    func setCombo(_ combo: KeyCombo?, for action: AppAction) { update { $0.hotkeys.set(combo, for: action) } }
    func resetCombo(_ action: AppAction) { update { $0.hotkeys.reset(action) } }
    func resetAllHotkeys() { update { $0.hotkeys.resetAll() } }
}

/// 快捷键注册状态，供设置界面显示。
@MainActor
final class HotkeyStatusModel: ObservableObject {
    @Published var handled: Set<AppAction> = []
    @Published var failures: [AppAction: OSStatus] = [:]
}
