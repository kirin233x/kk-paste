import AppKit

/// 每块屏幕一个的无边框全屏窗口，层级盖过菜单栏和 Dock。
final class OverlayWindow: NSPanel {
    weak var keyHandler: OverlayKeyHandling?

    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func keyDown(with event: NSEvent) {
        if keyHandler?.overlayKeyDown(event) != true {
            super.keyDown(with: event)
        }
    }

    override func keyUp(with event: NSEvent) {
        keyHandler?.overlayKeyUp(event)
    }

    override func flagsChanged(with event: NSEvent) {
        keyHandler?.overlayFlagsChanged(event)
    }

    // 防止 Esc 触发 NSPanel 默认的关闭行为
    override func cancelOperation(_ sender: Any?) {}
}

@MainActor
protocol OverlayKeyHandling: AnyObject {
    func overlayKeyDown(_ event: NSEvent) -> Bool
    func overlayKeyUp(_ event: NSEvent)
    func overlayFlagsChanged(_ event: NSEvent)
}
