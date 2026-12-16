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
        NSApp.activate()
        if !hasBeenShown {
            window?.center()
            hasBeenShown = true
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }
}
