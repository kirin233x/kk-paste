import Foundation

/// 菜单栏菜单用到的图标（SF Symbols 名称）。集中放在这里，单元测试会逐个检查系统里确实存在，
/// 避免拼错名字导致某一项没有图标、整列文字错位。只选用 macOS 14 已有的符号。
public enum MenuIcon: String, CaseIterable {
    // 截图
    case capture = "camera.viewfinder"
    case fullScreen = "display"
    case activeWindow = "macwindow"
    case isolatedWindow = "square.on.square.dashed"
    case lastRegion = "arrow.counterclockwise"
    case whiteboard = "rectangle.and.pencil.and.ellipsis"
    case transparentWhiteboard = "pencil.tip.crop.circle"
    case moreCapture = "ellipsis.circle"
    case delayed = "timer"
    case fixedSize = "aspectratio"
    case scrollDown = "arrow.down.square"
    case scrollRight = "arrow.right.square"
    // 录制
    case recordRegion = "record.circle"
    case recordFullScreen = "video"
    case recordWindow = "macwindow.badge.plus"
    case gifAndVideo = "film"
    case videoToGIF = "photo.on.rectangle.angled"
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
    case previewLast = "rectangle.on.rectangle"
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
}
