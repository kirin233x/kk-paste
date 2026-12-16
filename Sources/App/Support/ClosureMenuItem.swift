import AppKit

/// 用闭包作为动作的菜单项。
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = [], state: Bool? = nil,
         enabled: Bool = true, image: NSImage? = nil, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        target = self
        keyEquivalentModifierMask = modifiers
        if let state { self.state = state ? .on : .off }
        isEnabled = enabled
        self.image = image
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    @objc private func run() { handler() }
}

extension NSMenu {
    @discardableResult
    func add(_ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = [], state: Bool? = nil,
             enabled: Bool = true, handler: @escaping () -> Void) -> NSMenuItem {
        let item = ClosureMenuItem(title, key: key, modifiers: modifiers, state: state, enabled: enabled, handler: handler)
        addItem(item)
        return item
    }

    func submenu(_ title: String, build: (NSMenu) -> Void) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu(title: title)
        build(sub)
        item.submenu = sub
        addItem(item)
    }
}
