import AppKit
import KKCore

@MainActor
enum Alerts {
    static func show(title: String, message: String, style: NSAlert.Style = .warning) {
        NSApp.activate()
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }

    /// 返回 true 表示用户点了确认按钮。
    static func confirm(title: String, message: String, confirm: String, cancel: String = "取消") -> Bool {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: confirm)
        alert.addButton(withTitle: cancel)
        return alert.runModal() == .alertFirstButtonReturn
    }
}

@MainActor
enum ThemeApplier {
    static func apply(_ theme: Theme) {
        switch theme {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}
