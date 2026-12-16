import AppKit

/// 屏幕中央下方短暂显示的提示（不抢焦点、鼠标可穿透）。
@MainActor
enum Toast {
    private static var window: NSPanel?
    private static var timer: Timer?

    static func show(_ text: String, duration: TimeInterval = 1.4) {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.textColor = .white
        label.alignment = .center
        label.sizeToFit()
        let size = NSSize(width: label.frame.width + 32, height: label.frame.height + 18)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let vf = screen?.visibleFrame ?? .zero
        let frame = NSRect(x: vf.midX - size.width / 2, y: vf.minY + 120, width: size.width, height: size.height)

        let panel = window ?? makePanel()
        panel.setFrame(frame, display: false)
        let content = NSView(frame: NSRect(origin: .zero, size: size))
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.78).cgColor
        content.layer?.cornerRadius = 10
        label.frame.origin = NSPoint(x: 16, y: 9)
        content.addSubview(label)
        panel.contentView = content
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        window = panel

        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { _ in
            MainActor.assumeIsolated {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.25
                    window?.animator().alphaValue = 0
                } completionHandler: {
                    MainActor.assumeIsolated { window?.orderOut(nil) }
                }
            }
        }
    }

    static func hide() {
        timer?.invalidate()
        window?.orderOut(nil)
    }

    private static func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.isReleasedWhenClosed = false
        return p
    }
}
