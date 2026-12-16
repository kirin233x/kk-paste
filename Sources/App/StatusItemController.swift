import AppKit
import KKCore

/// 菜单栏图标与菜单。
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let router: ActionRouter
    private let loginItem = NSMenuItem(title: "登录时启动", action: nil, keyEquivalent: "")

    init(router: ActionRouter) {
        self.router = router
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "scissors", accessibilityDescription: "kkpaste")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "kkpaste"
        }
        statusItem.menu = buildMenu()
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(actionItem("截图", .captureScreen))
        menu.addItem(actionItem("截取全屏", .captureFullScreen))
        menu.addItem(.separator())
        menu.addItem(actionItem("设置…", .openSettings, key: ","))
        menu.addItem(actionItem("权限与引导…", .showOnboarding))
        menu.addItem(.separator())
        loginItem.target = self
        loginItem.action = #selector(toggleLaunchAtLogin)
        menu.addItem(loginItem)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出 kkpaste", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        return menu
    }

    private func actionItem(_ title: String, _ action: AppAction, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(performAction(_:)), keyEquivalent: key)
        item.target = self
        item.representedObject = action.rawValue
        return item
    }

    @objc private func performAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let action = AppAction(rawValue: raw) else { return }
        router.perform(action)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        loginItem.state = LaunchAtLogin.isOn ? .on : .off
    }

    @objc private func toggleLaunchAtLogin() {
        let target = !LaunchAtLogin.isOn
        do {
            try LaunchAtLogin.set(target)
        } catch {
            Alerts.show(title: target ? "开启开机自启失败" : "关闭开机自启失败",
                        message: "\(error.localizedDescription)\n当前状态：\(LaunchAtLogin.statusDescription)")
            return
        }
        if LaunchAtLogin.status == .requiresApproval {
            if Alerts.confirm(title: "需要在系统设置中允许",
                              message: LaunchAtLogin.statusDescription,
                              confirm: "打开登录项设置") {
                LaunchAtLogin.openSystemSettings()
            }
        }
    }
}
