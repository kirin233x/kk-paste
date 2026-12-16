import AppKit
import Carbon.HIToolbox
import KKCore

extension Notification.Name {
    /// 设置界面开始录制快捷键时发出：此时要暂停全局热键，否则按下的组合会直接触发动作。
    static let kkShortcutRecordingDidBegin = Notification.Name("kkShortcutRecordingDidBegin")
    static let kkShortcutRecordingDidEnd = Notification.Name("kkShortcutRecordingDidEnd")
}

extension KeyModifiers {
    var carbonFlags: UInt32 {
        var flags: UInt32 = 0
        if contains(.command) { flags |= UInt32(cmdKey) }
        if contains(.option) { flags |= UInt32(optionKey) }
        if contains(.control) { flags |= UInt32(controlKey) }
        if contains(.shift) { flags |= UInt32(shiftKey) }
        return flags
    }

    init(eventFlags: NSEvent.ModifierFlags) {
        var m: KeyModifiers = []
        let f = eventFlags.intersection(.deviceIndependentFlagsMask)
        if f.contains(.command) { m.insert(.command) }
        if f.contains(.option) { m.insert(.option) }
        if f.contains(.control) { m.insert(.control) }
        if f.contains(.shift) { m.insert(.shift) }
        self = m
    }
}

extension KeyCombo {
    init(event: NSEvent) {
        self.init(keyCode: UInt32(event.keyCode), modifiers: KeyModifiers(eventFlags: event.modifierFlags))
    }
}

/// 基于 Carbon RegisterEventHotKey 的全局快捷键。
/// 回调在主线程上执行（Carbon 事件来自主 run loop）。
@MainActor
final class HotkeyCenter {
    nonisolated static let signature: OSType = 0x4B4B_5053 // 'KKPS'

    private struct Registration {
        let ref: EventHotKeyRef
        let action: AppAction
    }

    private var registrations: [UInt32: Registration] = [:]
    private var handlerRef: EventHandlerRef?
    private let onPress: (AppAction) -> Void
    /// 按键松开回调（例如长按 F5 持续刷新需要知道何时松开）。
    var onRelease: ((AppAction) -> Void)?

    init(onPress: @escaping (AppAction) -> Void) {
        self.onPress = onPress
        installHandler()
    }

    private func installHandler() {
        var types = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let userData = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, userData -> OSStatus in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let err = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                        EventParamType(typeEventHotKeyID), nil,
                                        MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard err == noErr, hotKeyID.signature == HotkeyCenter.signature else {
                return OSStatus(eventNotHandledErr)
            }
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            let id = hotKeyID.id
            MainActor.assumeIsolated {
                let center = Unmanaged<HotkeyCenter>.fromOpaque(userData).takeUnretainedValue()
                center.dispatch(id: id, pressed: pressed)
            }
            return noErr
        }, types.count, &types, userData, &handlerRef)
        if status != noErr {
            Log.hotkey.error("InstallEventHandler 失败：\(status)")
        }
    }

    private func dispatch(id: UInt32, pressed: Bool) {
        guard let reg = registrations[id] else { return }
        if pressed {
            onPress(reg.action)
        } else {
            onRelease?(reg.action)
        }
    }

    /// 用新的绑定替换全部注册，返回注册失败的动作及错误码（例如已被其他 App 占用）。
    @discardableResult
    func update(bindings: [AppAction: KeyCombo]) -> [AppAction: OSStatus] {
        unregisterAll()
        var failures: [AppAction: OSStatus] = [:]
        var nextID: UInt32 = 1
        for action in AppAction.allCases {
            guard let combo = bindings[action] else { continue }
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: Self.signature, id: nextID)
            let status = RegisterEventHotKey(combo.keyCode, combo.modifiers.carbonFlags, hotKeyID,
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref {
                registrations[nextID] = Registration(ref: ref, action: action)
                activeBindings[combo] = action
            } else {
                failures[action] = status
            }
            nextID += 1
        }
        Log.hotkey.info("已注册 \(self.registrations.count) 个全局快捷键")
        return failures
    }

    /// 当前已成功注册的快捷键（菜单打开期间由 MenuKeyWatcher 代为识别）。
    private(set) var activeBindings: [KeyCombo: AppAction] = [:]

    func unregisterAll() {
        for reg in registrations.values {
            UnregisterEventHotKey(reg.ref)
        }
        registrations.removeAll()
        activeBindings.removeAll()
    }
}
