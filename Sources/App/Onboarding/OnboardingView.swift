import AppKit
import SwiftUI
import Combine

struct OnboardingView: View {
    var onFinish: () -> Void

    @State private var states: [PermissionKind: PermissionState] = [:]
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("欢迎使用 kkpaste").font(.title2.bold())
            Text("kkpaste 常驻在菜单栏，主要通过全局快捷键使用。以下权限会逐项检查，状态每秒自动刷新。")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(PermissionKind.allCases) { kind in
                PermissionRow(kind: kind, state: states[kind] ?? .denied)
            }

            Text("kkpaste 使用临时（ad-hoc）签名：每次重新编译后系统会认为是新 App，需要重新授权。如果开关已打开但仍显示未授权，请在终端执行 tccutil reset ScreenCapture com.kk.snappin 与 tccutil reset Accessibility com.kk.snappin 后重新授权。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("功能键").font(.headline)
                Text("默认快捷键使用 F1–F4。Mac 上这些键默认是亮度、音量等媒体键，请在「系统设置 → 键盘 → 键盘快捷键 → 功能键」中开启「将 F1、F2 等键用作标准功能键」，或者按 fn + F 键。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("打开键盘设置") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
                }
            }

            Divider()

            HStack {
                Text("屏幕录制授权后需要重启 kkpaste 才生效。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("重启 kkpaste") { Relauncher.relaunch() }
                Button("完成") { onFinish() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 580)
        .onAppear { states = Permissions.snapshot() }
        .onReceive(timer) { _ in states = Permissions.snapshot() }
    }
}

private struct PermissionRow: View {
    let kind: PermissionKind
    let state: PermissionState

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: state == .granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(state == .granted ? Color.green : Color.orange)
                .font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title).font(.headline)
                Text(kind.purpose)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Text(state.title).foregroundStyle(.secondary)
            if state != .granted && kind != .microphone {
                Button("授权…") { Permissions.request(kind) }
            }
        }
    }
}
