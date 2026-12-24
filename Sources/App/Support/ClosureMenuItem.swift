import AppKit
import KKCore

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

    /// 分组标题（macOS 14 的菜单分区标题，灰色小字，不可点击）。
    func sectionHeader(_ title: String) {
        addItem(NSMenuItem.sectionHeader(title: title))
    }

    /// 打开时才构建内容的子菜单：主菜单打开时不做任何耗时工作（例如读取历史缩略图）。
    func lazySubmenu(_ title: String, icon: MenuIcon? = nil, build: @escaping (NSMenu) -> Void) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        if let icon { item.icon(icon) }
        let sub = LazyMenu(title: title, build: build)
        // 子菜单为空时 AppKit 不显示箭头，先放一个占位项，打开时替换
        sub.addItem(NSMenuItem(title: "…", action: nil, keyEquivalent: ""))
        item.submenu = sub
        addItem(item)
    }

    @discardableResult
    func submenu(_ title: String, icon: MenuIcon? = nil, build: (NSMenu) -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu(title: title)
        build(sub)
        item.submenu = sub
        if let icon { item.icon(icon) }
        addItem(item)
        return item
    }
}

extension NSMenuItem {
    /// 设置菜单图标：SF Symbol 单色模板图，系统按深色 / 浅色和高亮状态自动着色。
    @discardableResult
    func icon(_ icon: MenuIcon) -> NSMenuItem {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        let image = NSImage(systemSymbolName: icon.rawValue, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        image?.isTemplate = true
        self.image = image
        return self
    }
}

/// 每次打开时调用 build 重新生成内容的菜单。
final class LazyMenu: NSMenu, NSMenuDelegate {
    private let build: (NSMenu) -> Void

    init(title: String, build: @escaping (NSMenu) -> Void) {
        self.build = build
        super.init(title: title)
        delegate = self
        autoenablesItems = false
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        build(menu)
    }
}
