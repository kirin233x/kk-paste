import SwiftUI
import KKCore

struct HotkeysPane: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var status: HotkeyStatusModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("提示：Mac 上 F1–F12 默认是亮度、音量等媒体键。请在「系统设置 → 键盘 → 键盘快捷键 → 功能键」中开启「将 F1、F2 等键用作标准功能键」，或按 fn + F 键。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            List {
                ForEach(ActionCategory.allCases) { category in
                    Section(category.title) {
                        ForEach(AppAction.allCases.filter { $0.category == category }) { action in
                            HotkeyRow(action: action, model: model, status: status)
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button("全部恢复默认") { model.resetAllHotkeys() }
            }
        }
        .padding()
    }
}

private struct HotkeyRow: View {
    let action: AppAction
    @ObservedObject var model: SettingsModel
    @ObservedObject var status: HotkeyStatusModel

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(action.title)
                if !status.handled.contains(action) {
                    Text("\(action.milestone) 起可用")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let err = status.failures[action] {
                    Text("注册失败（错误码 \(err)），可能已被其他应用占用")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            Spacer()
            ShortcutRecorder(action: action, model: model)
        }
    }
}
