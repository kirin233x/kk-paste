import AppKit
import SwiftUI
import UniformTypeIdentifiers
import KKCore

struct AdvancedPane: View {
    @ObservedObject var model: SettingsModel
    @State private var message: String?
    @State private var cliLink = CLIInstaller.installedLink()

    private var actions: [AppAction] { AppAction.allCases.filter { $0 != .toggleHotCorners } }

    var body: some View {
        Form {
            Section("屏幕触发角") {
                Toggle("启用触发角", isOn: model.binding(\.advanced.hotCornersEnabled))
                ForEach(ScreenCorner.allCases) { corner in
                    Picker(corner.title, selection: cornerBinding(corner)) {
                        Text("无").tag("")
                        ForEach(actions, id: \.self) { Text($0.title).tag($0.rawValue) }
                    }
                    .disabled(!model.settings.advanced.hotCornersEnabled)
                }
                HStack {
                    Text("停留时间")
                    Slider(value: model.binding(\.advanced.hotCornerDelay), in: 0...1.5, step: 0.05)
                    Text(String(format: "%.2f 秒", model.settings.advanced.hotCornerDelay)).monospacedDigit().frame(width: 60)
                }
                Text("只在屏幕外侧角落触发，多屏拼接处不会误触；按住鼠标拖动时不触发。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("在这些应用中暂停全局快捷键") {
                ForEach(model.settings.advanced.ignoredBundleIDs, id: \.self) { id in
                    HStack {
                        Text(appName(id)).frame(minWidth: 120, alignment: .leading)
                        Text(id).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button { model.update { $0.advanced.ignoredBundleIDs.removeAll { $0 == id } } } label: {
                            Image(systemName: "minus.circle")
                        }.buttonStyle(.borderless)
                    }
                }
                HStack {
                    Menu("从正在运行的应用添加") {
                        ForEach(runningApps()) { app in
                            Button(app.name) { add(app.id) }
                        }
                    }
                    Button("选择应用…", action: chooseApp)
                }
                Text("这些应用在前台时，kkpaste 会注销全局快捷键，按键直接交给该应用（例如虚拟机、远程桌面、游戏）。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("菜单栏图标") {
                Picker("左键单击", selection: model.binding(\.advanced.statusLeftClick)) {
                    Text("显示菜单").tag(StatusClickBehavior.showMenu)
                    Text("执行动作").tag(StatusClickBehavior.performAction)
                }
                if model.settings.advanced.statusLeftClick == .performAction {
                    Picker("动作", selection: model.binding(\.advanced.statusLeftClickAction)) {
                        ForEach(actions, id: \.self) { Text($0.title).tag($0.rawValue) }
                    }
                    Text("右键或按住 ⌃ 单击时显示菜单。").font(.caption).foregroundStyle(.secondary)
                }
                Toggle("菜单图标使用彩色（按分区着色）", isOn: model.binding(\.advanced.coloredMenuIcons))
            }
            Section("命令行工具") {
                if let link = cliLink {
                    Text("已安装：\(link.path)").font(.callout)
                } else {
                    Text("未安装").foregroundStyle(.secondary)
                }
                HStack {
                    Button("安装到 ~/.local/bin") { install(system: false) }
                    Button("安装到 /usr/local/bin（需要管理员密码）") { install(system: true) }
                }
                Text("安装后可在终端使用：kkpaste snip --full -o ~/Desktop/a.png、kkpaste ocr --clipboard、kkpaste record toggle 等，kkpaste help 查看全部命令。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("设置文件") {
                HStack {
                    Button("导出设置…", action: exportSettings)
                    Button("导入设置…", action: importSettings)
                    Button("恢复全部默认设置…", action: resetSettings)
                }
                Button("在 Finder 中打开数据目录") { NSWorkspace.shared.open(Paths.applicationSupport) }
            }
        }
        .formStyle(.grouped)
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好") { message = nil }
        }
    }

    private func cornerBinding(_ corner: ScreenCorner) -> Binding<String> {
        Binding(get: { model.settings.advanced.hotCorners[corner.rawValue] ?? "" },
                set: { v in model.update { $0.advanced.hotCorners[corner.rawValue] = v.isEmpty ? nil : v } })
    }

    private func appName(_ bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    private struct RunningApp: Identifiable {
        let id: String
        let name: String
    }

    private func runningApps() -> [RunningApp] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app in app.bundleIdentifier.map { RunningApp(id: $0, name: app.localizedName ?? $0) } }
            .filter { !model.settings.advanced.ignoredBundleIDs.contains($0.id) && $0.id != Bundle.main.bundleIdentifier }
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    private func add(_ id: String) {
        model.update { if !$0.advanced.ignoredBundleIDs.contains(id) { $0.advanced.ignoredBundleIDs.append(id) } }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let id = Bundle(url: url)?.bundleIdentifier else {
            message = "无法读取该应用的 Bundle ID"
            return
        }
        add(id)
    }

    private func install(system: Bool) {
        do {
            let link = system ? try CLIInstaller.installSystemWide() : try CLIInstaller.installForUser()
            cliLink = CLIInstaller.installedLink()
            if !system && !CLIInstaller.userBinInPath {
                message = "已安装到 \(link.path)。\n\n~/.local/bin 不在 PATH 中，请在 ~/.zshrc 中加入：\nexport PATH=\"$HOME/.local/bin:$PATH\""
            } else {
                message = "已安装到 \(link.path)"
            }
        } catch {
            message = error.localizedDescription
        }
    }

    private func exportSettings() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "kkpaste-settings.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(model.settings).write(to: url, options: .atomic)
            message = "设置已导出"
        } catch {
            message = "导出失败：\(error.localizedDescription)"
        }
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            var imported = try JSONDecoder().decode(AppSettings.self, from: Data(contentsOf: url))
            imported.hasCompletedOnboarding = model.settings.hasCompletedOnboarding
            model.replace(with: imported)
            message = "设置已导入（文件中缺失或无法识别的项使用默认值）"
        } catch {
            message = "导入失败：不是有效的 kkpaste 设置文件（\(error.localizedDescription)）"
        }
    }

    private func resetSettings() {
        guard Alerts.confirm(title: "恢复全部默认设置？", message: "快捷键、调色板、输出等所有设置都会被重置。", confirm: "恢复默认") else { return }
        var fresh = AppSettings()
        fresh.hasCompletedOnboarding = model.settings.hasCompletedOnboarding
        model.replace(with: fresh)
    }
}
