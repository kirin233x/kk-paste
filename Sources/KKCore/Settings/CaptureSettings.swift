import Foundation

/// 放大镜样式。
public struct MagnifierSettings: Codable, Equatable {
    public var enabled: Bool = true
    /// 采样区域边长（像素，奇数）。
    public var samplePixels: Int = 15
    /// 每个像素放大成几个 point。
    public var zoom: Int = 8
    public var showCoordinates: Bool = true
    public var showColor: Bool = true

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = MagnifierSettings()
        enabled = c.value(.enabled, default: d.enabled)
        samplePixels = c.value(.samplePixels, default: d.samplePixels)
        zoom = c.value(.zoom, default: d.zoom)
        showCoordinates = c.value(.showCoordinates, default: d.showCoordinates)
        showColor = c.value(.showColor, default: d.showColor)
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, samplePixels, zoom, showCoordinates, showColor
    }
}

public enum DetectionMode: String, Codable, CaseIterable, Identifiable {
    case windows, elements, off
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .windows: return "窗口检测"
        case .elements: return "元素检测"
        case .off: return "关闭检测"
        }
    }
    public var next: DetectionMode {
        switch self {
        case .windows: return .elements
        case .elements: return .off
        case .off: return .windows
        }
    }
}

public struct CaptureSettings: Codable, Equatable {
    public var showsCursor: Bool = false
    public var magnifier = MagnifierSettings()
    public var colorFormat: ColorFormat = .hex
    public var defaultDetectionMode: DetectionMode = .windows
    public var delaySeconds: Int = 3
    /// 截图后自动复制到剪贴板（按 Space / Enter 时总会复制）。
    public var dimOpacity: Double = 0.45
    /// 模式内快捷键覆盖项。
    public var overlayKeyOverrides: [String: [KeyCombo]] = [:]
    /// 圆角截图半径（像素），0 表示直角。
    public var cornerRadius: Double = 0
    /// 固定宽高比预设，如 "16:9"。
    public var aspectPresets: [String] = ["16:9", "4:3", "1:1", "3:2", "9:16", "5:4"]
    public var sizePresets: [String] = ["1280x720", "1920x1080", "800x600"]

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = CaptureSettings()
        showsCursor = c.value(.showsCursor, default: d.showsCursor)
        magnifier = c.value(.magnifier, default: d.magnifier)
        colorFormat = c.value(.colorFormat, default: d.colorFormat)
        defaultDetectionMode = c.value(.defaultDetectionMode, default: d.defaultDetectionMode)
        delaySeconds = c.value(.delaySeconds, default: d.delaySeconds)
        dimOpacity = c.value(.dimOpacity, default: d.dimOpacity)
        overlayKeyOverrides = c.value(.overlayKeyOverrides, default: d.overlayKeyOverrides)
        cornerRadius = c.value(.cornerRadius, default: d.cornerRadius)
        aspectPresets = c.value(.aspectPresets, default: d.aspectPresets)
        sizePresets = c.value(.sizePresets, default: d.sizePresets)
    }

    private enum CodingKeys: String, CodingKey {
        case showsCursor, magnifier, colorFormat, defaultDetectionMode, delaySeconds, dimOpacity
        case overlayKeyOverrides, cornerRadius, aspectPresets, sizePresets
    }

    public var overlayKeymap: ModeKeymap<OverlayCommand> { .overlay(overlayKeyOverrides) }
}
