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
        // 菜单只在主线程构建；NSMenu 扩展本身未标注 actor，这里显式声明在主线程执行
        if let icon { MainActor.assumeIsolated { _ = item.icon(icon) } }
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
        MainActor.assumeIsolated {
            sub.delegate = MenuIconRenderer.highlighter
            if let icon { _ = item.icon(icon) }
        }
        build(sub)
        item.submenu = sub
        addItem(item)
        return item
    }
}

@MainActor
extension NSMenuItem {
    /// 设置菜单图标（彩色或单色由设置决定，见 MenuIconRenderer）。
    @discardableResult
    func icon(_ icon: MenuIcon) -> NSMenuItem {
        let images = MenuIconRenderer.images(for: icon)
        image = images.normal
        if let highlighted = images.highlighted {
            MenuIconRenderer.register(self, normal: images.normal, highlighted: highlighted)
        }
        return self
    }
}

/// 菜单图标的绘制：
/// - 所有图标装进同样大小的方框，按外形等比缩放居中（宽扁符号与圆形符号视觉大小一致）；
/// - 彩色模式按分区着色；菜单项高亮时背景是强调色，彩色图标会看不清，此时换成白色版本。
@MainActor
enum MenuIconRenderer {
    /// 是否使用彩色图标（由设置同步）。
    static var colored = true

    /// 图标方框大小（point）与符号最长边。
    private static let canvas = NSSize(width: 18, height: 16)
    private static let box = NSSize(width: 15, height: 15)

    static func color(for tint: MenuIconTint) -> NSColor {
        switch tint {
        case .capture: return .systemBlue
        case .record: return .systemRed
        case .pin: return .systemOrange
        case .history: return .systemPurple
        case .tools: return .systemGreen
        case .app: return .systemGray
        }
    }

    /// normal：平时显示；highlighted：高亮时显示（仅彩色模式需要，单色模板图由系统自动反白）。
    static func images(for icon: MenuIcon) -> (normal: NSImage?, highlighted: NSImage?) {
        guard let symbol = NSImage(systemSymbolName: icon.rawValue, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 30, weight: .medium)) else { return (nil, nil) }
        if !colored {
            return (draw(symbol, tint: nil), nil)
        }
        let c = color(for: icon.tint)
        return (draw(symbol, tint: c), draw(symbol, tint: .white))
    }

    /// 把符号按外形等比缩放画进统一方框。tint 为 nil 时生成模板图（系统着色）。
    private static func draw(_ symbol: NSImage, tint: NSColor?) -> NSImage {
        let fitted = IconFitting.fit(symbol.size, in: box)
        let rect = NSRect(x: (canvas.width - box.width) / 2 + fitted.minX,
                          y: (canvas.height - box.height) / 2 + fitted.minY,
                          width: fitted.width, height: fitted.height)
        let image = NSImage(size: canvas, flipped: false) { _ in
            symbol.draw(in: rect)
            if let tint {
                tint.set()
                rect.fill(using: .sourceAtop)
            }
            return true
        }
        image.isTemplate = tint == nil
        return image
    }

    // MARK: 高亮时换图

    private final class Pair {
        let normal: NSImage?
        let highlighted: NSImage
        init(normal: NSImage?, highlighted: NSImage) { self.normal = normal; self.highlighted = highlighted }
    }

    private static let pairs = NSMapTable<NSMenuItem, Pair>.weakToStrongObjects()
    private static weak var current: NSMenuItem?

    static func register(_ item: NSMenuItem, normal: NSImage?, highlighted: NSImage) {
        pairs.setObject(Pair(normal: normal, highlighted: highlighted), forKey: item)
    }

    /// 由各菜单的 delegate 在 menu(_:willHighlight:) 中调用。
    static func willHighlight(_ item: NSMenuItem?) {
        if let old = current, let pair = pairs.object(forKey: old) { old.image = pair.normal }
        current = item
        if let item, item.isEnabled, let pair = pairs.object(forKey: item) { item.image = pair.highlighted }
    }

    /// 普通子菜单的 delegate：只负责高亮换图。
    static let highlighter = Highlighter()

    final class Highlighter: NSObject, NSMenuDelegate {
        func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
            MainActor.assumeIsolated { MenuIconRenderer.willHighlight(item) }
        }
        func menuDidClose(_ menu: NSMenu) {
            MainActor.assumeIsolated { MenuIconRenderer.willHighlight(nil) }
        }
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

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        MainActor.assumeIsolated { MenuIconRenderer.willHighlight(item) }
    }

    func menuDidClose(_ menu: NSMenu) {
        MainActor.assumeIsolated { MenuIconRenderer.willHighlight(nil) }
    }
}
