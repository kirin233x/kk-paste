import AppKit
import KKCore

/// 本 App 的菜单（菜单栏图标菜单）打开期间识别全局快捷键。
///
/// 原因：菜单处于跟踪状态时，系统把按键交给菜单自己的事件循环，Carbon 全局热键事件不会被派发，
/// 所以「打开菜单后按 F1 截下菜单」不起作用。菜单打开期间临时装一个只监听、不拦截的键盘事件
/// tap（需要辅助功能权限，kkpaste 本来就需要）；拿不到权限时退化为每 30 毫秒查询一次按键状态。
/// 菜单一关就全部卸载，平时没有任何开销。
@MainActor
final class MenuKeyWatcher {
    private let bindings: () -> [KeyCombo: AppAction]
    private let onAction: (AppAction) -> Void
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var pollTimer: Timer?
    private var pressed = Set<KeyCombo>()

    init(bindings: @escaping () -> [KeyCombo: AppAction], onAction: @escaping (AppAction) -> Void) {
        self.bindings = bindings
        self.onAction = onAction
    }

    var isRunning: Bool { tap != nil || pollTimer != nil }

    func start() {
        guard !isRunning, !bindings().isEmpty else { return }
        pressed.removeAll()
        if !startTap() { startPolling() }
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        pollTimer?.invalidate()
        pollTimer = nil
        pressed.removeAll()
    }

    // MARK: 事件 tap

    private func startTap() -> Bool {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                          eventsOfInterest: mask, callback: { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let watcher = Unmanaged<MenuKeyWatcher>.fromOpaque(refcon).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.handle(type: type, event: event) }
            return Unmanaged.passUnretained(event)
        }, userInfo: refcon) else {
            return false
        }
        let src = CFMachPortCreateRunLoopSource(nil, tap, 0)
        // commonModes 包含菜单跟踪用的 eventTracking 模式
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        source = src
        return true
    }

    private func handle(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        guard type == .keyDown, event.getIntegerValueField(.keyboardEventAutorepeat) == 0 else { return }
        let combo = KeyCombo(keyCode: UInt32(event.getIntegerValueField(.keyboardEventKeycode)),
                             modifiers: KeyModifiers(cgFlags: event.flags))
        if let action = bindings()[combo] { onAction(action) }
    }

    // MARK: 退化方案：轮询按键状态

    private func startPolling() {
        let t = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(t, forMode: .common)
        pollTimer = t
    }

    private func poll() {
        let mods = KeyModifiers(cgFlags: CGEventSource.flagsState(.combinedSessionState))
        for (combo, action) in bindings() {
            let down = CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(combo.keyCode)) && mods == combo.modifiers
            if down, !pressed.contains(combo) {
                pressed.insert(combo)
                onAction(action)
            } else if !down {
                pressed.remove(combo)
            }
        }
    }
}

extension KeyModifiers {
    init(cgFlags f: CGEventFlags) {
        var m: KeyModifiers = []
        if f.contains(.maskCommand) { m.insert(.command) }
        if f.contains(.maskAlternate) { m.insert(.option) }
        if f.contains(.maskControl) { m.insert(.control) }
        if f.contains(.maskShift) { m.insert(.shift) }
        self = m
    }
}
