import AppKit
import SwiftUI
import KKCore

extension SettingsModel {
    /// 直接绑定 AppSettings 中的某个字段。
    func binding<T>(_ kp: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(get: { self.settings[keyPath: kp] }, set: { v in self.update { $0[keyPath: kp] = v } })
    }

    /// Int 字段绑定为 Double（用于 Slider）。
    func doubleBinding(_ kp: WritableKeyPath<AppSettings, Int>) -> Binding<Double> {
        Binding(get: { Double(self.settings[keyPath: kp]) }, set: { v in self.update { $0[keyPath: kp] = Int(v.rounded()) } })
    }
}

extension RGBAColor {
    var swiftUIColor: Color { Color(nsColor: nsColor) }

    init(_ color: Color) {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .black
        self.init(r: UInt8(max(0, min(255, (ns.redComponent * 255).rounded()))),
                  g: UInt8(max(0, min(255, (ns.greenComponent * 255).rounded()))),
                  b: UInt8(max(0, min(255, (ns.blueComponent * 255).rounded()))),
                  a: UInt8(max(0, min(255, (ns.alphaComponent * 255).rounded()))))
    }
}

func colorBinding(_ b: Binding<RGBAColor>) -> Binding<Color> {
    Binding(get: { b.wrappedValue.swiftUIColor }, set: { b.wrappedValue = RGBAColor($0) })
}

/// 录制一个按键组合（用于截图模式 / 贴图模式的键位和自定义命令）。不注册全局热键。
struct ComboField: View {
    @Binding var combo: KeyCombo?
    var placeholder = "未设置"
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 4) {
            Button(action: toggle) {
                Text(recording ? "请按键…" : (combo?.displayString ?? placeholder))
                    .frame(minWidth: 80)
                    .foregroundStyle(combo == nil && !recording ? .secondary : .primary)
            }
            if combo != nil && !recording {
                Button { combo = nil } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .help("清除")
            }
        }
        .onDisappear(perform: stop)
    }

    private func toggle() {
        recording ? stop() : start()
    }

    private func start() {
        recording = true
        NotificationCenter.default.post(name: .kkShortcutRecordingDidBegin, object: nil)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(KeyCodes.escape) && event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty {
                stop()
                return nil
            }
            combo = KeyCombo(event: event)
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording {
            recording = false
            NotificationCenter.default.post(name: .kkShortcutRecordingDidEnd, object: nil)
        }
    }
}

/// 选择文件夹；空字符串表示使用默认目录。
struct FolderField: View {
    @Binding var path: String
    let defaultPath: String

    var body: some View {
        HStack {
            Text(path.isEmpty ? "\(defaultPath)（默认）" : path)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(path.isEmpty ? .secondary : .primary)
            Spacer()
            Button("选择…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.canCreateDirectories = true
                if panel.runModal() == .OK, let url = panel.url { path = url.path }
            }
            if !path.isEmpty {
                Button("恢复默认") { path = "" }
            }
        }
    }
}

/// 截图模式 / 贴图模式的键位编辑：每个命令一个主键位，可恢复默认。
struct ModeKeymapEditor<Command: RawRepresentable & CaseIterable & Hashable & Identifiable>: View where Command.RawValue == String {
    @Binding var overrides: [String: [KeyCombo]]
    let title: (Command) -> String
    let defaults: (Command) -> [KeyCombo]

    var body: some View {
        let keymap = ModeKeymap<Command>(overrides: overrides, defaults: defaults)
        let conflicts = keymap.conflicts()
        ForEach(Array(Command.allCases), id: \.self) { cmd in
            HStack {
                Text(title(cmd))
                Spacer()
                let combos = keymap.combos(for: cmd)
                if combos.contains(where: { conflicts[$0] != nil }) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help("与其他命令冲突")
                }
                if combos.count > 1 {
                    Text(combos.dropFirst().map(\.displayString).joined(separator: " "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                ComboField(combo: Binding(
                    get: { combos.first },
                    set: { new in
                        var rest = Array(combos.dropFirst())
                        if let new { rest.insert(new, at: 0) }
                        overrides[cmd.rawValue] = rest
                    }))
                if overrides[cmd.rawValue] != nil {
                    Button("默认") { overrides.removeValue(forKey: cmd.rawValue) }
                        .buttonStyle(.borderless)
                }
            }
        }
    }
}
