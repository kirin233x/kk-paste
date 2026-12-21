import CoreGraphics

/// 浮动控制条（滚动截图等）的摆放：不能盖住正在截取的区域。
/// 坐标为 AppKit 全局坐标（左下原点）。
public enum FloatingPanelLayout {
    /// 优先屏幕底部居中，其次区域下方 / 上方，都放不下时放在屏幕顶部（此时区域几乎占满屏幕，只能尽量靠边）。
    public static func rect(size: CGSize, avoiding region: CGRect, in screen: CGRect) -> CGRect {
        let margin: CGFloat = 16
        let x = min(max(screen.minX + 8, region.midX - size.width / 2), screen.maxX - size.width - 8)
        let guarded = region.insetBy(dx: -8, dy: -8)
        let candidates = [
            CGRect(x: screen.midX - size.width / 2, y: screen.minY + 24, width: size.width, height: size.height),
            CGRect(x: x, y: region.minY - margin - size.height, width: size.width, height: size.height),
            CGRect(x: x, y: region.maxY + margin, width: size.width, height: size.height),
            CGRect(x: screen.midX - size.width / 2, y: screen.maxY - size.height - 8, width: size.width, height: size.height),
        ]
        return candidates.first { screen.contains($0) && !$0.intersects(guarded) } ?? candidates[3]
    }
}
