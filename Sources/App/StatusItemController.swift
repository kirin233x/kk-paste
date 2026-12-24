import AppKit
import KKCore

/// 菜单栏图标与菜单（菜单在每次打开时重建，以反映历史、贴图组等最新状态）。
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private unowned let app: AppController
    private let menu = NSMenu()
    private lazy var keyWatcher = MenuKeyWatcher(
        bindings: { [unowned self] in self.app.activeHotkeyBindings },
        onAction: { [weak self] action in self?.performWhileMenuOpen(action) }
    )
    private var menuIsOpen = false

    init(app: AppController) {
        self.app = app
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        setIdleIcon()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        applyClickBehavior()
    }

    func setIdleIcon() {
        guard let button = statusItem.button else { return }
        // 彩色菜单栏图标（来自 Assets.xcassets，深色 / 浅色菜单栏都清晰）
        let image = NSImage(named: "StatusIcon") ?? NSImage(systemSymbolName: "scissors", accessibilityDescription: "kkpaste")
        image?.size = NSSize(width: 18, height: 18)
        image?.isTemplate = false
        button.image = image
        button.title = ""
        button.imagePosition = .imageOnly
        button.toolTip = "kkpaste"
    }

    /// 录屏中：红点 + 计时。
    func setRecordingIcon(elapsed: TimeInterval, paused: Bool) {
        guard let button = statusItem.button else { return }
        let image = NSImage(systemSymbolName: paused ? "pause.circle.fill" : "record.circle.fill",
                            accessibilityDescription: "录制中")?
            .withSymbolConfiguration(.init(paletteColors: [.systemRed]))
        image?.isTemplate = false
        button.image = image
        let s = Int(elapsed)
        button.title = String(format: " %02d:%02d", s / 60, s % 60)
        button.imagePosition = .imageLeading
        button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    }

    var button: NSStatusBarButton? { statusItem.button }

    // MARK: 点击行为

    /// 左键单击：显示菜单（默认）或直接执行动作；右键 / ⌃ 单击始终显示菜单。
    func applyClickBehavior() {
        if app.settings.settings.advanced.leftClickAction != nil {
            statusItem.menu = nil
            statusItem.button?.target = self
            statusItem.button?.action = #selector(buttonClicked)
            statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        } else {
            statusItem.button?.action = nil
            statusItem.menu = menu
        }
    }

    @objc private func buttonClicked() {
        let event = NSApp.currentEvent
        let wantsMenu = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
            || app.statusMenuOverride != nil
        if !wantsMenu, let action = app.settings.settings.advanced.leftClickAction, app.router.canPerform(action) {
            app.router.perform(action)
            return
        }
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    // MARK: 菜单打开期间的快捷键

    func menuWillOpen(_ menu: NSMenu) {
        menuIsOpen = true
        keyWatcher.start()
    }

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        MenuIconRenderer.willHighlight(item)
    }

    func menuDidClose(_ menu: NSMenu) {
        MenuIconRenderer.willHighlight(nil)
        menuIsOpen = false
        keyWatcher.stop()
        // 截图界面是在菜单还开着时出现的，菜单关闭后把键盘焦点交回截图界面
        if let session = app.capture.session { session.refocus() }
    }

    /// 菜单开着时按下了全局快捷键：先执行动作（截图会先把带着菜单的屏幕画面冻结下来），
    /// 截图界面出现后再关掉菜单；其他动作直接关菜单后执行。
    private func performWhileMenuOpen(_ action: AppAction) {
        guard menuIsOpen, app.router.canPerform(action) else { return }
        app.router.perform(action)
        guard app.capture.isActive else {
            menu.cancelTracking()
            return
        }
        let deadline = Date().addingTimeInterval(3)
        func waitForSession() {
            guard menuIsOpen else { return }
            if app.capture.session != nil || !app.capture.isActive || Date() > deadline {
                menu.cancelTracking()
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { MainActor.assumeIsolated { waitForSession() } }
        }
        waitForSession()
    }

    // MARK: 菜单

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        MenuIconRenderer.colored = app.settings.settings.advanced.coloredMenuIcons
        if let custom = app.statusMenuOverride?() {
            custom.forEach { menu.addItem($0) }
            return
        }
        // 截图
        menu.sectionHeader("截图")
        addAction(menu, "截图", .captureScreen, icon: .capture)
        addAction(menu, "截取全屏", .captureFullScreen, icon: .fullScreen)
        addAction(menu, "截取活动窗口", .captureActiveWindow, icon: .activeWindow)
        addAction(menu, "单独截取活动窗口（透明背景）", .captureIsolatedWindow, icon: .isolatedWindow)
        addAction(menu, "截取上一次的区域", .captureLastRegion, icon: .lastRegion)
        addAction(menu, "白板", .whiteboard, icon: .whiteboard)
        addAction(menu, "透明白板", .transparentWhiteboard, icon: .transparentWhiteboard)
        menu.submenu("更多截图方式", icon: .moreCapture) { sub in
            addAction(sub, "延时截图（\(app.settings.settings.capture.delaySeconds) 秒）", .captureDelayed, icon: .delayed)
            addAction(sub, "指定尺寸截图…", .captureFixedSize, icon: .fixedSize)
            sub.addItem(.separator())
            addAction(sub, "滚动截图（向下）", .scrollDown, icon: .scrollDown)
            addAction(sub, "滚动截图（向右）", .scrollRight, icon: .scrollRight)
        }

        // 录制
        menu.addItem(.separator())
        menu.sectionHeader("录制")
        addAction(menu, "录制区域…", .recordToggle, icon: .recordRegion)
        if app.router.canPerform(.recordToggle) {
            menu.add("录制全屏") { [weak self] in self?.app.recording.beginFullScreen() }.icon(.recordFullScreen)
            menu.add("录制当前窗口") { [weak self] in self?.app.recording.beginFrontWindow() }.icon(.recordWindow)
        }
        menu.submenu("GIF 与视频", icon: .gifAndVideo) { sub in
            addAction(sub, "视频转 GIF…", .convertVideoToGIF, icon: .videoToGIF)
            sub.add("打开剪贴板视频…") { [weak self] in
                guard let self else { return }
                let urls = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
                guard let url = urls?.first, ["mov", "mp4", "m4v"].contains(url.pathExtension.lowercased()) else {
                    Toast.show("请先在 Finder 中复制一个视频文件")
                    return
                }
                VideoPreviewWindowController.show(url: url, settings: self.app.settings)
            }.icon(.clipboardVideo)
        }

        // 贴图
        menu.addItem(.separator())
        menu.sectionHeader("贴图")
        addAction(menu, "剪贴板贴为贴图", .pinClipboard, icon: .pin)
        let hidden = app.pins.allHidden
        addAction(menu, hidden ? "显示所有贴图" : "隐藏所有贴图", .togglePinsVisibility, icon: hidden ? .showPins : .hidePins)
        menu.submenu("管理贴图", icon: .managePins) { sub in
            addAction(sub, "取消所有贴图的鼠标穿透", .disablePinPassthrough, icon: .passthroughOff)
            addAction(sub, "关闭所有贴图", .closeAllPins, icon: .closeAll)
        }
        buildPinGroupMenu(menu)
        buildPinHistoryMenu(menu)

        // 历史
        menu.addItem(.separator())
        menu.sectionHeader("历史")
        buildHistoryMenu(menu)
        menu.add("预览最近截图") { [weak self] in self?.app.preview.restore() }.icon(.previewLast)
        addAction(menu, "标注最近截图", .annotateLastCapture, icon: .annotateLast)
        menu.add("管理截图历史…") { [weak self] in
            if let self { HistoryBrowser.show(app: self.app) }
        }.icon(.historyBrowser)

        // 工具
        menu.addItem(.separator())
        menu.sectionHeader("工具")
        menu.add("背景与拼图…") { [weak self] in self?.app.chooseLayoutImages() }.icon(.layout)
        addAction(menu, "全局取色器", .colorPicker, icon: .colorPicker)
        menu.submenu("识别文字 / 二维码", icon: .recognize) { sub in
            addAction(sub, "截图并识别文字", .captureAndOCR, icon: .recognize)
            addAction(sub, "识别剪贴板图片中的文字", .ocrClipboardImage, icon: .ocrClipboard)
            addAction(sub, "识别剪贴板中的二维码 / 条码", .decodeBarcodeInClipboard, icon: .barcode)
        }
        menu.add("打开截图工程…") { [weak self] in
            if let self { ShotProjectIO.open(in: self.app.pins) }
        }.icon(.openProject)

        menu.addItem(.separator())
        addAction(menu, "设置…", .openSettings, key: ",", icon: .settings)
        addAction(menu, "权限与引导…", .showOnboarding, icon: .onboarding)
        menu.add("登录时启动", state: LaunchAtLogin.isOn) { [weak self] in self?.toggleLaunchAtLogin() }.icon(.launchAtLogin)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "退出 kkpaste", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").icon(.quit))
    }

    private func addAction(_ menu: NSMenu, _ title: String, _ action: AppAction, key: String = "", icon: MenuIcon? = nil) {
        guard app.router.canPerform(action) else { return }
        let item = menu.add(title, key: key) { [weak self] in self?.app.router.perform(action) }
        if let icon { item.icon(icon) }
        if key.isEmpty, let combo = app.settings.combo(for: action) {
            KeyEquivalent.apply(combo, to: item)
        }
    }

    private func buildHistoryMenu(_ menu: NSMenu) {
        menu.lazySubmenu("最近截图（点击复制，⌥ 点击贴出）", icon: .recentCaptures) { [weak self] sub in
            guard let self else { return }
            let app = self.app
            let entries = app.history.entries
            if entries.isEmpty {
                sub.add("暂无", enabled: false) {}
            }
            let f = DateFormatter()
            f.dateFormat = "MM-dd HH:mm:ss"
            for (i, e) in entries.enumerated() {
                let title = "\(i + 1).  \(Int(e.imageSize.width))×\(Int(e.imageSize.height))   \(f.string(from: e.date))"
                let thumb = app.history.thumbnail(at: i, maxPixel: 160)
                let copyItem = ClosureMenuItem(title, image: thumb) { [weak self] in
                    guard let app = self?.app, let index = app.history.entries.firstIndex(where: { $0.id == e.id }) else { return }
                    app.history.copy(at: index)
                }
                sub.addItem(copyItem)
                let pinItem = ClosureMenuItem("贴出 " + title, modifiers: .option, image: thumb) { [weak self] in
                    guard let app = self?.app, let index = app.history.entries.firstIndex(where: { $0.id == e.id }) else { return }
                    app.pinHistory(at: index)
                }
                pinItem.isAlternate = true
                sub.addItem(pinItem)
            }
            if !entries.isEmpty {
                sub.addItem(.separator())
                sub.add("在 Finder 中显示") { NSWorkspace.shared.open(Paths.historyDirectory) }
                sub.add("清空截图历史") { [weak self] in
                    if Alerts.confirm(title: "清空截图历史？", message: "将删除磁盘上保存的全部历史截图。", confirm: "清空") {
                        self?.app.history.clear()
                    }
                }
            }
        }
    }

    private func buildPinHistoryMenu(_ menu: NSMenu) {
        let pins = app.pins
        menu.lazySubmenu("贴图历史（恢复已关闭的贴图）", icon: .pinHistory) { sub in
            if pins.history.entries.isEmpty { sub.add("暂无", enabled: false) {} }
            let f = DateFormatter()
            f.dateFormat = "MM-dd HH:mm:ss"
            for meta in pins.history.entries {
                let item = ClosureMenuItem("关闭于 \(f.string(from: meta.date))", image: pins.history.thumbnail(meta)) {
                    pins.restore(meta.id)
                }
                sub.addItem(item)
            }
            if !pins.history.entries.isEmpty {
                sub.addItem(.separator())
                sub.add("清空贴图历史") { pins.history.clear() }
            }
        }
    }

    private func buildPinGroupMenu(_ menu: NSMenu) {
        let pins = app.pins
        menu.submenu("贴图组：\(pins.currentGroup)", icon: .pinGroups) { sub in
            for g in pins.groups {
                let count = pins.pins.filter { $0.state.group == g }.count
                sub.add("\(g)（\(count)）", state: g == pins.currentGroup) { pins.switchGroup(to: g) }
            }
            sub.addItem(.separator())
            sub.add("新建分组…") {
                if let name = pins.promptGroupName(title: "新建贴图分组"), pins.createGroup(name) {
                    pins.switchGroup(to: name)
                }
            }
            sub.add("重命名当前分组…", enabled: pins.currentGroup != PinManager.defaultGroup) {
                if let name = pins.promptGroupName(title: "重命名分组", initial: pins.currentGroup) {
                    pins.renameGroup(pins.currentGroup, to: name)
                }
            }
            sub.add("删除当前分组", enabled: pins.currentGroup != PinManager.defaultGroup) {
                if Alerts.confirm(title: "删除分组「\(pins.currentGroup)」？", message: "组内的贴图会移到默认组。", confirm: "删除") {
                    pins.deleteGroup(pins.currentGroup)
                }
            }
            if pins.hasTemporarilyHidden {
                sub.addItem(.separator())
                sub.add("显示被暂时隐藏的贴图") { pins.showTemporarilyHidden() }
            }
        }
    }

    private func toggleLaunchAtLogin() {
        let target = !LaunchAtLogin.isOn
        do {
            try LaunchAtLogin.set(target)
        } catch {
            Alerts.show(title: target ? "开启开机自启失败" : "关闭开机自启失败",
                        message: "\(error.localizedDescription)\n当前状态：\(LaunchAtLogin.statusDescription)")
            return
        }
        if LaunchAtLogin.status == .requiresApproval {
            if Alerts.confirm(title: "需要在系统设置中允许", message: LaunchAtLogin.statusDescription, confirm: "打开登录项设置") {
                LaunchAtLogin.openSystemSettings()
            }
        }
    }
}

/// 把 KeyCombo 显示为菜单项的快捷键提示。
enum KeyEquivalent {
    static func apply(_ combo: KeyCombo, to item: NSMenuItem) {
        guard let ch = character(for: combo.keyCode) else { return }
        item.keyEquivalent = ch
        var mask: NSEvent.ModifierFlags = []
        if combo.modifiers.contains(.command) { mask.insert(.command) }
        if combo.modifiers.contains(.option) { mask.insert(.option) }
        if combo.modifiers.contains(.control) { mask.insert(.control) }
        if combo.modifiers.contains(.shift) { mask.insert(.shift) }
        item.keyEquivalentModifierMask = mask
    }

    static func character(for keyCode: UInt32) -> String? {
        if let n = KeyCodes.functionKeyNumbers[keyCode], let scalar = UnicodeScalar(NSF1FunctionKey + n - 1) {
            return String(Character(scalar))
        }
        let name = KeyCodes.name(for: keyCode)
        if name.count == 1 { return name.lowercased() }
        return nil
    }
}
