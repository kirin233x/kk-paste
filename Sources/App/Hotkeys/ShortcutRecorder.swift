import AppKit
import SwiftUI
import KKCore

/// 快捷键录制控件：点击后按下组合键即可绑定；Esc 取消，Delete 清除。
struct ShortcutRecorder: View {
    let action: AppAction
    @ObservedObject var model: SettingsModel

    @State private var isRecording = false
    @State private var monitor: Any?
    @State private var hint: String?
    @State private var pending: PendingBinding?

    struct PendingBinding: Identifiable {
        let id = UUID()
        let combo: KeyCombo
        let conflicts: [AppAction]
        let systemOwner: String?
    }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: toggle) {
                Text(label)
                    .frame(minWidth: 130)
                    .foregroundStyle(isRecording ? Color.accentColor : Color.primary)
            }
            Button {
                model.setCombo(nil, for: action)
            } label: {
                Image(systemName: "xmark.circle")
            }
            .buttonStyle(.borderless)
            .help("清除")
            .disabled(model.combo(for: action) == nil)
            Button {
                model.resetCombo(action)
            } label: {
                Image(systemName: "arrow.uturn.backward.circle")
            }
            .buttonStyle(.borderless)
            .help("恢复默认")
            .disabled(!model.isCustomized(action))
        }
        .onDisappear { stop() }
        .alert(item: $pending) { p in
            Alert(title: Text("快捷键 \(p.combo.displayString) 有冲突"),
                  message: Text(conflictMessage(p)),
                  primaryButton: .destructive(Text("仍然使用")) { apply(p) },
                  secondaryButton: .cancel(Text("取消")))
        }
    }

    private var label: String {
        if isRecording { return hint ?? "请按下快捷键…" }
        return model.combo(for: action)?.displayString ?? "未设置"
    }

    private func conflictMessage(_ p: PendingBinding) -> String {
        var lines: [String] = []
        if !p.conflicts.isEmpty {
            let names = p.conflicts.map { "「\($0.title)」" }.joined(separator: "、")
            lines.append("已被 \(names) 使用，继续将解除它的绑定。")
        }
        if let owner = p.systemOwner {
            lines.append("可能与系统快捷键「\(owner)」冲突。")
        }
        return lines.joined(separator: "\n")
    }

    private func toggle() {
        isRecording ? stop() : start()
    }

    private func start() {
        NotificationCenter.default.post(name: .kkShortcutRecordingDidBegin, object: nil)
        isRecording = true
        hint = nil
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handle(event)
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if isRecording {
            isRecording = false
            NotificationCenter.default.post(name: .kkShortcutRecordingDidEnd, object: nil)
        }
    }

    private func handle(_ event: NSEvent) {
        let combo = KeyCombo(event: event)
        if combo.modifiers.isEmpty && combo.keyCode == KeyCodes.escape {
            stop()
            return
        }
        if combo.modifiers.isEmpty && (combo.keyCode == KeyCodes.delete || combo.keyCode == KeyCodes.forwardDelete) {
            stop()
            model.setCombo(nil, for: action)
            return
        }
        guard combo.isValidGlobalHotkey else {
            hint = "需要修饰键（F 键除外）"
            return
        }
        stop()
        let conflicts = ConflictDetector.actions(using: combo, in: model.settings.hotkeys.resolved(), excluding: action)
        let owner = ConflictDetector.systemReservation(for: combo)
        if conflicts.isEmpty && owner == nil {
            model.setCombo(combo, for: action)
        } else {
            pending = PendingBinding(combo: combo, conflicts: conflicts, systemOwner: owner)
        }
    }

    private func apply(_ p: PendingBinding) {
        for other in p.conflicts { model.setCombo(nil, for: other) }
        model.setCombo(p.combo, for: action)
    }
}
