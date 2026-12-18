import Foundation

/// 动作分类，仅用于设置界面分组显示。
public enum ActionCategory: String, CaseIterable, Identifiable {
    case capture, recording, pin, history, tools, app
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .capture: return "截图"
        case .recording: return "录屏与 GIF"
        case .pin: return "贴图"
        case .history: return "截图历史"
        case .tools: return "工具"
        case .app: return "应用"
        }
    }
}

/// App 中所有可以绑定全局快捷键的动作。
/// 快捷键、菜单栏、屏幕触发角、CLI 都通过同一个 ActionRouter 分发这些动作。
/// 新增 case 时只能追加，rawValue 会写进设置文件，不能改名。
public enum AppAction: String, CaseIterable, Codable, Identifiable {
    // 截图
    case captureScreen
    case captureLastRegion
    case captureAndOCR
    case captureActiveWindow
    case captureFullScreen
    case captureDelayed
    case captureFixedSize
    case whiteboard
    case transparentWhiteboard
    // 录屏
    case recordToggle
    case recordPauseResume
    case convertVideoToGIF
    // 贴图
    case pinClipboard
    case togglePinsVisibility
    case disablePinPassthrough
    case closeAllPins
    case restoreClosedPin
    case nextPinGroup
    case previousPinGroup
    // 历史
    case copyHistory1
    case copyHistory2
    case copyHistory3
    case pinHistory1
    case pinHistory2
    case pinHistory3
    case quickSaveLastCapture
    // 工具
    case colorPicker
    case ocrClipboardImage
    case decodeBarcodeInClipboard
    case toggleHotCorners
    // 应用
    case openSettings
    case showOnboarding
    case scrollDown, scrollRight, captureIsolatedWindow, annotateLastCapture

    public var id: String { rawValue }

    public var category: ActionCategory {
        switch self {
        case .captureIsolatedWindow, .scrollDown, .scrollRight, .captureScreen, .captureLastRegion, .captureAndOCR, .captureActiveWindow, .captureFullScreen,
             .captureDelayed, .captureFixedSize, .whiteboard, .transparentWhiteboard:
            return .capture
        case .recordToggle, .recordPauseResume, .convertVideoToGIF:
            return .recording
        case .pinClipboard, .togglePinsVisibility, .disablePinPassthrough, .closeAllPins, .restoreClosedPin,
             .nextPinGroup, .previousPinGroup:
            return .pin
        case .annotateLastCapture, .copyHistory1, .copyHistory2, .copyHistory3, .pinHistory1, .pinHistory2, .pinHistory3,
             .quickSaveLastCapture:
            return .history
        case .colorPicker, .ocrClipboardImage, .decodeBarcodeInClipboard, .toggleHotCorners:
            return .tools
        case .openSettings, .showOnboarding:
            return .app
        }
    }

    public var title: String {
        switch self {
        case .captureScreen: return "开始截图"
        case .captureLastRegion: return "截取上一次的区域"
        case .captureAndOCR: return "截图并识别文字（OCR）"
        case .captureActiveWindow: return "截取当前活动窗口"
        case .captureFullScreen: return "截取全屏"
        case .captureDelayed: return "延时截图"
        case .captureIsolatedWindow: return "单独截取活动窗口（透明背景）"
        case .annotateLastCapture: return "标注最近截图"
        case .scrollDown: return "滚动截图（向下）"
        case .scrollRight: return "滚动截图（向右）"
        case .captureFixedSize: return "指定尺寸截图"
        case .whiteboard: return "白板"
        case .transparentWhiteboard: return "透明白板"
        case .recordToggle: return "开始 / 停止录屏"
        case .recordPauseResume: return "暂停 / 继续录屏"
        case .convertVideoToGIF: return "视频转 GIF…"
        case .pinClipboard: return "剪贴板内容贴为贴图"
        case .togglePinsVisibility: return "隐藏 / 显示所有贴图"
        case .disablePinPassthrough: return "取消所有贴图的鼠标穿透"
        case .closeAllPins: return "关闭所有贴图"
        case .restoreClosedPin: return "恢复最近关闭的贴图"
        case .nextPinGroup: return "切换到下一个贴图组"
        case .previousPinGroup: return "切换到上一个贴图组"
        case .copyHistory1: return "复制第 1 张最近截图"
        case .copyHistory2: return "复制第 2 张最近截图"
        case .copyHistory3: return "复制第 3 张最近截图"
        case .pinHistory1: return "贴出第 1 张最近截图"
        case .pinHistory2: return "贴出第 2 张最近截图"
        case .pinHistory3: return "贴出第 3 张最近截图"
        case .quickSaveLastCapture: return "快速保存最近一张截图"
        case .colorPicker: return "全局取色器"
        case .ocrClipboardImage: return "识别剪贴板图片中的文字"
        case .decodeBarcodeInClipboard: return "识别剪贴板图片中的二维码 / 条码"
        case .toggleHotCorners: return "启用 / 停用屏幕触发角"
        case .openSettings: return "打开设置"
        case .showOnboarding: return "显示权限与引导"
        }
    }

    /// 计划在哪个里程碑实现，设置界面中对尚未实现的动作显示。
    public var milestone: String {
        switch self {
        case .captureScreen, .captureFullScreen: return "M1"
        case .captureLastRegion, .captureDelayed, .captureActiveWindow, .copyHistory1, .copyHistory2, .copyHistory3,
             .pinHistory1, .pinHistory2, .pinHistory3, .quickSaveLastCapture:
            return "M2"
        case .pinClipboard, .togglePinsVisibility, .disablePinPassthrough, .closeAllPins, .restoreClosedPin,
             .nextPinGroup, .previousPinGroup:
            return "M3"
        case .whiteboard: return "M4"
        case .captureFixedSize, .transparentWhiteboard: return "M5"
        case .captureAndOCR, .colorPicker, .ocrClipboardImage, .decodeBarcodeInClipboard: return "M6"
        case .recordToggle, .recordPauseResume, .convertVideoToGIF: return "M7"
        case .annotateLastCapture, .captureIsolatedWindow, .scrollDown, .scrollRight: return "M9"
        case .toggleHotCorners: return "M8"
        case .openSettings, .showOnboarding: return "M0"
        }
    }

    /// 默认快捷键（需求文档第 2 节）。nil 表示默认不绑定。
    public var defaultCombo: KeyCombo? {
        switch self {
        case .captureScreen: return KeyCombo(keyCode: KeyCodes.f1)
        case .captureLastRegion: return KeyCombo(keyCode: KeyCodes.f1, modifiers: .shift)
        case .captureAndOCR: return KeyCombo(keyCode: KeyCodes.f1, modifiers: .option)
        case .recordToggle: return KeyCombo(keyCode: KeyCodes.f2)
        case .recordPauseResume: return KeyCombo(keyCode: KeyCodes.f2, modifiers: .shift)
        case .pinClipboard: return KeyCombo(keyCode: KeyCodes.f3)
        case .togglePinsVisibility: return KeyCombo(keyCode: KeyCodes.f3, modifiers: .shift)
        case .colorPicker: return KeyCombo(keyCode: KeyCodes.f4)
        case .disablePinPassthrough: return KeyCombo(keyCode: KeyCodes.f4, modifiers: .shift)
        case .copyHistory1: return KeyCombo(keyCode: KeyCodes.digit1, modifiers: [.option, .command])
        case .copyHistory2: return KeyCombo(keyCode: KeyCodes.digit2, modifiers: [.option, .command])
        case .copyHistory3: return KeyCombo(keyCode: KeyCodes.digit3, modifiers: [.option, .command])
        case .pinHistory1: return KeyCombo(keyCode: KeyCodes.digit1, modifiers: [.option, .shift, .command])
        case .pinHistory2: return KeyCombo(keyCode: KeyCodes.digit2, modifiers: [.option, .shift, .command])
        case .pinHistory3: return KeyCombo(keyCode: KeyCodes.digit3, modifiers: [.option, .shift, .command])
        default: return nil
        }
    }
}
