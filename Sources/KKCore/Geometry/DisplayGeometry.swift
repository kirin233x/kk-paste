import CoreGraphics
import Foundation

/// 一块显示器的几何信息。
/// - frame：AppKit 全局坐标（单位 point，原点在主屏左下角，y 轴向上）。
/// - scale：backingScaleFactor（1 pixel = 1/scale point）。
public struct DisplayInfo: Equatable, Hashable {
    public var id: UInt32
    public var frame: CGRect
    public var scale: CGFloat

    public init(id: UInt32, frame: CGRect, scale: CGFloat) {
        self.id = id
        self.frame = frame
        self.scale = scale
    }

    /// 该屏截图的像素尺寸。
    public var pixelSize: CGSize {
        CGSize(width: (frame.width * scale).rounded(), height: (frame.height * scale).rounded())
    }
}

/// 所有坐标换算集中在这里。约定四种坐标系：
/// 1. AppKit 全局：point，原点主屏左下，y 向上（NSWindow / NSScreen / NSEvent.mouseLocation）。
/// 2. CG 全局：point，原点主屏左上，y 向下（CGWindowList、AX、CGEvent、SCWindow.frame、CGWarpMouseCursorPosition）。
/// 3. 显示器本地视图：point，原点该屏左上，y 向下（overlay 中 isFlipped 的视图）。
/// 4. 显示器像素：pixel，原点该屏左上，y 向下（截图 CGImage 的坐标）。
public struct CoordinateSpace {
    /// 主屏（frame.origin == .zero 的那块）的高度，用于 AppKit ↔ CG 翻转。
    public let primaryHeight: CGFloat

    public init(primaryHeight: CGFloat) {
        self.primaryHeight = primaryHeight
    }

    public init(displays: [DisplayInfo]) {
        let primary = displays.first { $0.frame.origin == .zero } ?? displays.first
        primaryHeight = primary?.frame.height ?? 0
    }

    // MARK: AppKit 全局 ↔ CG 全局（互为逆运算）

    public func cgPoint(fromAppKit p: CGPoint) -> CGPoint {
        CGPoint(x: p.x, y: primaryHeight - p.y)
    }

    public func appKitPoint(fromCG p: CGPoint) -> CGPoint {
        CGPoint(x: p.x, y: primaryHeight - p.y)
    }

    public func cgRect(fromAppKit r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }

    public func appKitRect(fromCG r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }

    // MARK: 全局 ↔ 显示器本地（视图坐标，左上原点）

    public func localPoint(fromAppKit p: CGPoint, in display: DisplayInfo) -> CGPoint {
        CGPoint(x: p.x - display.frame.minX, y: display.frame.maxY - p.y)
    }

    public func appKitPoint(fromLocal p: CGPoint, in display: DisplayInfo) -> CGPoint {
        CGPoint(x: p.x + display.frame.minX, y: display.frame.maxY - p.y)
    }

    public func localRect(fromAppKit r: CGRect, in display: DisplayInfo) -> CGRect {
        CGRect(x: r.minX - display.frame.minX, y: display.frame.maxY - r.maxY, width: r.width, height: r.height)
    }

    public func appKitRect(fromLocal r: CGRect, in display: DisplayInfo) -> CGRect {
        CGRect(x: r.minX + display.frame.minX, y: display.frame.maxY - r.maxY, width: r.width, height: r.height)
    }

    public func localRect(fromCG r: CGRect, in display: DisplayInfo) -> CGRect {
        localRect(fromAppKit: appKitRect(fromCG: r), in: display)
    }

    public func cgRect(fromLocal r: CGRect, in display: DisplayInfo) -> CGRect {
        cgRect(fromAppKit: appKitRect(fromLocal: r, in: display))
    }

    public func display(containingAppKit p: CGPoint, in displays: [DisplayInfo]) -> DisplayInfo? {
        // NSRect.contains 不含上 / 右边界；最右侧一列 / 最上一行也要归到这块屏
        displays.first { $0.frame.contains(p) }
            ?? displays.first { p.x >= $0.frame.minX && p.x <= $0.frame.maxX && p.y >= $0.frame.minY && p.y <= $0.frame.maxY }
    }
}

/// 显示器本地 point ↔ 像素。
public enum PixelMath {
    /// 视图 point → 所在像素（向下取整），并限制在像素范围内。
    public static func pixel(fromLocal p: CGPoint, scale: CGFloat, pixelSize: CGSize) -> CGPoint {
        let x = min(max(floor(p.x * scale), 0), pixelSize.width - 1)
        let y = min(max(floor(p.y * scale), 0), pixelSize.height - 1)
        return CGPoint(x: x, y: y)
    }

    /// 视图 point → 最近的像素网格线（用于选区边缘，取值 0...pixelSize）。
    public static func gridPoint(fromLocal p: CGPoint, scale: CGFloat, pixelSize: CGSize) -> CGPoint {
        let x = min(max((p.x * scale).rounded(), 0), pixelSize.width)
        let y = min(max((p.y * scale).rounded(), 0), pixelSize.height)
        return CGPoint(x: x, y: y)
    }

    public static func localRect(fromPixel r: CGRect, scale: CGFloat) -> CGRect {
        CGRect(x: r.minX / scale, y: r.minY / scale, width: r.width / scale, height: r.height / scale)
    }

    public static func pixelRect(fromLocal r: CGRect, scale: CGFloat) -> CGRect {
        let minX = (r.minX * scale).rounded()
        let minY = (r.minY * scale).rounded()
        let maxX = (r.maxX * scale).rounded()
        let maxY = (r.maxY * scale).rounded()
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// 把任意矩形规整到整数像素，并限制在 bounds 内。
    public static func integral(_ r: CGRect, clampedTo bounds: CGRect) -> CGRect {
        let minX = max(r.minX.rounded(), bounds.minX)
        let minY = max(r.minY.rounded(), bounds.minY)
        let maxX = min(r.maxX.rounded(), bounds.maxX)
        let maxY = min(r.maxY.rounded(), bounds.maxY)
        return CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
    }

    /// 选区在点与像素单位之间换算（用于精确尺寸输入 px / pt）。
    public static func points(fromPixels px: CGFloat, scale: CGFloat) -> CGFloat { px / scale }
    public static func pixels(fromPoints pt: CGFloat, scale: CGFloat) -> CGFloat { (pt * scale).rounded() }
}
