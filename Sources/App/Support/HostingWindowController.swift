import AppKit
import SwiftUI

/// 承载 SwiftUI 视图的普通窗口。菜单栏 App 打开窗口前需要先激活自身。
@MainActor
class HostingWindowController<Content: View>: NSWindowController, NSWindowDelegate {
    private var hasBeenShown = false

    init(title: String, rootView: Content) {
        let host = NSHostingController(rootView: rootView)
        let window = NSWindow(contentViewController: host)
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func present() {
        guard let window else { return }
        if !hasBeenShown {
            window.center()
            hasBeenShown = true
        }
        WindowFront.bring(window)
    }
}

/// 把窗口可靠地带到最前。
///
/// macOS 14 起 `NSApp.activate()` 只是「请求」激活：用快捷键或从菜单打开时，若其他 App 正在前台，
/// 系统可能拒绝，窗口就会出现在别的窗口后面或其他桌面空间里，看起来像「点了没反应」。
/// 这里强制激活，并把窗口移到当前空间、取消最小化。
@MainActor
enum WindowFront {
    static func bring(_ window: NSWindow) {
        window.collectionBehavior.insert(.moveToActiveSpace)
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }
}
