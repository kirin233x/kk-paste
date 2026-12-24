import CoreGraphics
import Foundation

/// 图标的颜色分组（按菜单分区）。具体颜色在 App 层映射为系统颜色，自动适配深色 / 浅色模式。
public enum MenuIconTint: String, CaseIterable {
    case capture, record, pin, history, tools, app
}

/// 菜单栏菜单用到的图标（SF Symbols 名称）。集中放在这里，单元测试会逐个检查系统里确实存在，
/// 避免拼错名字导致某一项没有图标、整列文字错位。只选用 macOS 14 已有的符号。
public enum MenuIcon: String, CaseIterable {
    // 截图
    case capture = "camera.viewfinder"
    case fullScreen = "display"
    case activeWindow = "macwindow"
    case isolatedWindow = "square.on.square.dashed"
    case lastRegion = "arrow.counterclockwise"
    case whiteboard = "scribble.variable"
    case transparentWhiteboard = "pencil.tip"
    case moreCapture = "ellipsis.circle"
    case delayed = "timer"
    case fixedSize = "crop"
    case scrollDown = "arrow.down.square"
    case scrollRight = "arrow.right.square"
    // 录制
    case recordRegion = "record.circle"
    case recordFullScreen = "video.circle"
    case recordWindow = "rectangle.dashed.badge.record"
    case gifAndVideo = "film"
    case videoToGIF = "sparkles.rectangle.stack"
    case clipboardVideo = "doc.on.clipboard"
    // 贴图
    case pin = "pin"
    case showPins = "eye"
    case hidePins = "eye.slash"
    case managePins = "pin.circle"
    case passthroughOff = "cursorarrow.click"
    case closeAll = "xmark.circle"
    case pinGroups = "square.stack.3d.up"
    case pinHistory = "clock.arrow.circlepath"
    // 历史
    case recentCaptures = "photo.on.rectangle"
    case previewLast = "eye.square"
    case annotateLast = "pencil.and.outline"
    case historyBrowser = "clock"
    // 工具
    case layout = "square.grid.2x2"
    case colorPicker = "eyedropper"
    case recognize = "text.viewfinder"
    case ocrClipboard = "doc.text.viewfinder"
    case barcode = "qrcode.viewfinder"
    case openProject = "folder"
    // 应用
    case settings = "gearshape"
    case onboarding = "lock.shield"
    case launchAtLogin = "arrow.up.forward.app"
    case quit = "power"

    /// 所属分区的颜色。
    public var tint: MenuIconTint {
        switch self {
        case .capture, .fullScreen, .activeWindow, .isolatedWindow, .lastRegion, .whiteboard, .transparentWhiteboard,
             .moreCapture, .delayed, .fixedSize, .scrollDown, .scrollRight:
            return .capture
        case .recordRegion, .recordFullScreen, .recordWindow, .gifAndVideo, .videoToGIF, .clipboardVideo:
            return .record
        case .pin, .showPins, .hidePins, .managePins, .passthroughOff, .closeAll, .pinGroups, .pinHistory:
            return .pin
        case .recentCaptures, .previewLast, .annotateLast, .historyBrowser:
            return .history
        case .layout, .colorPicker, .recognize, .ocrClipboard, .barcode, .openProject:
            return .tools
        case .settings, .onboarding, .launchAtLogin, .quit:
            return .app
        }
    }
}

/// 把任意宽高比的图标装进统一大小的方框：按外形等比缩放、居中。
/// 宽扁的符号和圆形的符号按同一字号绘制时视觉大小差很多，统一按「最长边」适配后才协调。
public enum IconFitting {
    public static func fit(_ size: CGSize, in box: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0 else { return CGRect(origin: .zero, size: box) }
        let k = min(box.width / size.width, box.height / size.height)
        let w = size.width * k, h = size.height * k
        return CGRect(x: (box.width - w) / 2, y: (box.height - h) / 2, width: w, height: h)
    }
}
