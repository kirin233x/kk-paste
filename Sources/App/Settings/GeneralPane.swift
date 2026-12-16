import AppKit
import SwiftUI
import KKCore

struct GeneralPane: View {
    @ObservedObject var model: SettingsModel
    @State private var loginOn = LaunchAtLogin.isOn
    @State private var loginStatusText = LaunchAtLogin.statusDescription
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section("启动") {
                Toggle("登录时自动启动 kkpaste", isOn: Binding(get: { loginOn }, set: { setLogin($0) }))
                Text("当前状态：\(loginStatusText)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if LaunchAtLogin.status == .requiresApproval {
                    Button("打开「登录项」设置") { LaunchAtLogin.openSystemSettings() }
                }
            }
            Section("外观") {
                Picker("主题", selection: Binding(get: { model.settings.theme },
                                                set: { v in model.update { $0.theme = v } })) {
                    ForEach(Theme.allCases) { Text($0.title).tag($0) }
                }
            }
            Section("权限") {
                Button("打开权限与引导…") {
                    NSApp.sendAction(#selector(AppDelegate.showOnboardingFromMenu), to: nil, from: nil)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
        .alert("开机自启设置失败", isPresented: Binding(get: { errorMessage != nil },
                                                set: { if !$0 { errorMessage = nil } })) {
            Button("好") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func refresh() {
        loginOn = LaunchAtLogin.isOn
        loginStatusText = LaunchAtLogin.statusDescription
    }

    private func setLogin(_ on: Bool) {
        do {
            try LaunchAtLogin.set(on)
        } catch {
            errorMessage = error.localizedDescription
        }
        refresh()
    }
}
