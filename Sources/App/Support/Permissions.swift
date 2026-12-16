import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import KKCore

enum PermissionKind: String, CaseIterable, Identifiable {
    case screenRecording, accessibility, microphone
    var id: String { rawValue }

    var title: String {
        switch self {
        case .screenRecording: return "屏幕录制"
        case .accessibility: return "辅助功能"
        case .microphone: return "麦克风"
        }
    }

    var purpose: String {
        switch self {
        case .screenRecording: return "截图、录屏、取色都需要。授权后需要重启 kkpaste 才生效。"
        case .accessibility: return "UI 元素检测、截图模式下的部分键盘操作需要。"
        case .microphone: return "仅在开启「录屏时录制麦克风」时才会申请。"
        }
    }

    var settingsURL: URL {
        let anchor: String
        switch self {
        case .screenRecording: anchor = "Privacy_ScreenCapture"
        case .accessibility: anchor = "Privacy_Accessibility"
        case .microphone: anchor = "Privacy_Microphone"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!
    }
}

enum PermissionState {
    case granted, denied, notDetermined

    var title: String {
        switch self {
        case .granted: return "已授权"
        case .denied: return "未授权"
        case .notDetermined: return "尚未申请"
        }
    }
}

@MainActor
enum Permissions {
    static func state(_ kind: PermissionKind) -> PermissionState {
        switch kind {
        case .screenRecording:
            return CGPreflightScreenCaptureAccess() ? .granted : .denied
        case .accessibility:
            return AXIsProcessTrusted() ? .granted : .denied
        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: return .granted
            case .notDetermined: return .notDetermined
            default: return .denied
            }
        }
    }

    static func snapshot() -> [PermissionKind: PermissionState] {
        Dictionary(uniqueKeysWithValues: PermissionKind.allCases.map { ($0, state($0)) })
    }

    static var requiredPermissionsGranted: Bool {
        state(.screenRecording) == .granted && state(.accessibility) == .granted
    }

    static func request(_ kind: PermissionKind) {
        Log.permissions.info("请求权限：\(kind.rawValue, privacy: .public)")
        switch kind {
        case .screenRecording:
            // 第一次调用会弹出系统对话框；之后不会再弹，直接打开系统设置。
            if !CGRequestScreenCaptureAccess() {
                openSettings(kind)
            }
        case .accessibility:
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            if !AXIsProcessTrustedWithOptions(options) {
                openSettings(kind)
            }
        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .audio) { _ in }
            default:
                openSettings(kind)
            }
        }
    }

    static func openSettings(_ kind: PermissionKind) {
        NSWorkspace.shared.open(kind.settingsURL)
    }

    /// 缺少屏幕录制权限时给出明确提示，返回是否已授权。
    @discardableResult
    static func ensureScreenRecording() -> Bool {
        if state(.screenRecording) == .granted { return true }
        let open = Alerts.confirm(title: "需要屏幕录制权限",
                                  message: "请在「系统设置 → 隐私与安全性 → 屏幕与系统音频录制」中允许 kkpaste，然后重启 kkpaste。\n注意：kkpaste 使用临时签名，每次重新编译后都需要重新授权（可先执行 tccutil reset ScreenCapture com.kk.snappin）。",
                                  confirm: "打开系统设置")
        if open { request(.screenRecording) }
        return false
    }

    @discardableResult
    static func ensureAccessibility() -> Bool {
        if state(.accessibility) == .granted { return true }
        let open = Alerts.confirm(title: "需要辅助功能权限",
                                  message: "UI 元素检测需要辅助功能权限。请在「系统设置 → 隐私与安全性 → 辅助功能」中允许 kkpaste。",
                                  confirm: "打开系统设置")
        if open { request(.accessibility) }
        return false
    }
}

enum Relauncher {
    @MainActor
    static func relaunch() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 0.5; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        do {
            try process.run()
            NSApp.terminate(nil)
        } catch {
            Alerts.show(title: "重启失败", message: error.localizedDescription)
        }
    }
}
