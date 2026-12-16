import ServiceManagement

/// 开机自启。状态始终从系统读取，不在本地另存，保证与「系统设置 → 登录项」一致。
enum LaunchAtLogin {
    static var status: SMAppService.Status { SMAppService.mainApp.status }

    /// 已启用或等待用户在系统设置中批准，都视为「开」。
    static var isOn: Bool {
        status == .enabled || status == .requiresApproval
    }

    static func set(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    static var statusDescription: String {
        switch status {
        case .enabled: return "已启用"
        case .notRegistered: return "未启用"
        case .requiresApproval: return "需要在「系统设置 → 通用 → 登录项」中允许 kkpaste"
        case .notFound: return "系统未找到本 App（建议把 kkpaste.app 放到「应用程序」文件夹后再开启）"
        @unknown default: return "未知状态"
        }
    }
}
