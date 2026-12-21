import AppKit
import ScreenCaptureKit
import KKCore

/// 一块显示器的冻结画面。
struct FrozenDisplay {
    let info: DisplayInfo
    let screen: NSScreen
    var image: CGImage
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    var displayInfo: DisplayInfo {
        DisplayInfo(id: displayID, frame: frame, scale: backingScaleFactor)
    }
}

enum CaptureError: LocalizedError {
    case noPermission
    case displayNotFound(CGDirectDisplayID)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .noPermission: return "没有屏幕录制权限。"
        case .displayNotFound(let id): return "找不到显示器 \(id)。"
        case .failed(let msg): return "截屏失败：\(msg)"
        }
    }
}

/// 用 ScreenCaptureKit 抓取屏幕（禁止使用已废弃的 CGWindowListCreateImage）。
@MainActor
final class ScreenCapturer {
    /// 最近一次获取的可共享内容（窗口列表也在里面，供窗口检测使用）。
    private(set) var lastContent: SCShareableContent?

    func shareableContent() async throws -> SCShareableContent {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        lastContent = content
        return content
    }

    /// 仅取目标窗口的合成层，去掉背景和系统阴影，输出设置仍可添加自定义阴影。
    func isolatedWindow(_ snapshot: WindowSnapshot) async throws -> CaptureResult {
        let content = try await shareableContent()
        guard let window = content.windows.first(where: {
            $0.windowID == snapshot.windowID && $0.owningApplication?.processID == snapshot.pid
        }) else { throw CaptureError.failed("原窗口已关闭") }
        guard window.frame.width >= 1, window.frame.height >= 1, window.frame.width.isFinite, window.frame.height.isFinite else {
            throw CaptureError.failed("活动窗口尺寸无效（可能已最小化或在其他桌面空间）")
        }
        let displays = NSScreen.screens.map(\.displayInfo)
        let space = CoordinateSpace(displays: displays)
        let center = space.appKitPoint(fromCG: CGPoint(x: window.frame.midX, y: window.frame.midY))
        guard let info = displays.first(where: { $0.frame.contains(center) }) ?? displays.first else {
            throw CaptureError.failed("找不到窗口所在的屏幕")
        }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = CGFloat(filter.pointPixelScale)
        let config = SCStreamConfiguration()
        config.width = max(1, Int((window.frame.width * scale).rounded()))
        config.height = max(1, Int((window.frame.height * scale).rounded()))
        config.ignoreShadowsSingleWindow = true
        config.shouldBeOpaque = false
        // backgroundColor 是 assign 属性（不持有颜色）。传临时创建的 CGColor 会在赋值后立即释放，
        // ScreenCaptureKit 复制配置时访问到已释放的颜色导致闪退（EXC_BAD_ACCESS）。
        // CGColor.clear 是系统常量，永不释放。
        config.backgroundColor = CGColor.clear
        config.showsCursor = false
        config.captureResolution = .best
        config.colorSpaceName = CGColorSpace.sRGB
        let image = try await withExtendedLifetime(config) {
            try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        }
        let local = space.localRect(fromCG: window.frame, in: info)
        var rect = PixelMath.pixelRect(fromLocal: local, scale: info.scale)
        if !rect.width.isFinite || !rect.height.isFinite || rect.isNull { rect = CGRect(x: 0, y: 0, width: image.width, height: image.height) }
        var result = CaptureResult(image: image, original: image, pixelRect: rect, display: info)
        result.appName = snapshot.ownerName
        return result
    }

    /// 并行抓取所有显示器，每块屏按自身像素尺寸抓取，保证像素准确。
    func captureAllDisplays(showsCursor: Bool, excludingOwnWindows: Bool = false) async throws -> [FrozenDisplay] {
        guard CGPreflightScreenCaptureAccess() else { throw CaptureError.noPermission }
        let content = try await shareableContent()
        let screens = NSScreen.screens
        let ownApp = content.applications.first { $0.processID == ProcessInfo.processInfo.processIdentifier }

        var jobs: [(NSScreen, SCDisplay)] = []
        for screen in screens {
            guard let display = content.displays.first(where: { $0.displayID == screen.displayID }) else {
                throw CaptureError.displayNotFound(screen.displayID)
            }
            jobs.append((screen, display))
        }

        return try await withThrowingTaskGroup(of: (Int, CGImage).self) { group in
            for (index, job) in jobs.enumerated() {
                let (screen, display) = job
                let info = screen.displayInfo
                let filter: SCContentFilter
                if excludingOwnWindows, let ownApp {
                    filter = SCContentFilter(display: display, excludingApplications: [ownApp], exceptingWindows: [])
                } else {
                    filter = SCContentFilter(display: display, excludingWindows: [])
                }
                let config = SCStreamConfiguration()
                config.width = Int(info.pixelSize.width)
                config.height = Int(info.pixelSize.height)
                config.showsCursor = showsCursor
                config.scalesToFit = false
                config.captureResolution = .best
                config.colorSpaceName = CGColorSpace.sRGB
                group.addTask {
                    let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                    return (index, image)
                }
            }
            var results = [CGImage?](repeating: nil, count: jobs.count)
            for try await (index, image) in group {
                results[index] = image
            }
            return try jobs.enumerated().map { index, job in
                guard let image = results[index] else { throw CaptureError.failed("显示器 \(job.0.displayID) 未返回图像") }
                return FrozenDisplay(info: job.0.displayInfo, screen: job.0, image: image)
            }
        }
    }

    /// 只抓一块显示器（刷新截图 F5 时使用，排除本 App 的 overlay 窗口）。
    func capture(display info: DisplayInfo, showsCursor: Bool, excludingOwnWindows: Bool) async throws -> CGImage {
        let content = try await shareableContent()
        guard let display = content.displays.first(where: { $0.displayID == info.id }) else {
            throw CaptureError.displayNotFound(info.id)
        }
        let ownApp = content.applications.first { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter: SCContentFilter
        if excludingOwnWindows, let ownApp {
            filter = SCContentFilter(display: display, excludingApplications: [ownApp], exceptingWindows: [])
        } else {
            filter = SCContentFilter(display: display, excludingWindows: [])
        }
        let config = SCStreamConfiguration()
        config.width = Int(info.pixelSize.width)
        config.height = Int(info.pixelSize.height)
        config.showsCursor = showsCursor
        config.scalesToFit = false
        config.captureResolution = .best
        config.colorSpaceName = CGColorSpace.sRGB
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}

enum PixelSampler {
    /// 读取 CGImage 中某个像素的 sRGB 颜色。
    static func color(in image: CGImage, at pixel: CGPoint) -> RGBAColor? {
        let x = Int(pixel.x), y = Int(pixel.y)
        guard x >= 0, y >= 0, x < image.width, y < image.height,
              let cropped = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else { return nil }
        var data = [UInt8](repeating: 0, count: 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let ok: Bool = data.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard ok else { return nil }
        let a = data[3]
        guard a > 0 else { return RGBAColor(r: 0, g: 0, b: 0, a: 0) }
        func un(_ v: UInt8) -> UInt8 { a == 255 ? v : UInt8(min(255, Int(v) * 255 / Int(a))) }
        return RGBAColor(r: un(data[0]), g: un(data[1]), b: un(data[2]), a: a)
    }
}
