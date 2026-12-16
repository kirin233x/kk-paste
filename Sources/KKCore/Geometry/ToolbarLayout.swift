import CoreGraphics

/// 工具栏 / 信息标签的摆放（纯逻辑）。坐标为视图坐标：原点左上，y 向下。
public enum ToolbarLayout {
    /// 工具栏优先放在选区下方右对齐；下方放不下放上方；都放不下放在选区内部底部。最后限制在屏幕内。
    public static func frame(for size: CGSize, selection: CGRect, bounds: CGRect, gap: CGFloat = 6) -> CGRect {
        var origin = CGPoint(x: selection.maxX - size.width, y: selection.maxY + gap)
        if origin.y + size.height > bounds.maxY {
            let above = selection.minY - gap - size.height
            if above >= bounds.minY {
                origin.y = above
            } else {
                origin.y = selection.maxY - gap - size.height
            }
        }
        origin.x = min(max(origin.x, bounds.minX + gap), bounds.maxX - size.width - gap)
        origin.y = min(max(origin.y, bounds.minY + gap), bounds.maxY - size.height - gap)
        return CGRect(origin: origin, size: size)
    }

    /// 尺寸标签：放在选区左上角外侧；放不下时放在选区内侧左上。
    public static func labelFrame(for size: CGSize, selection: CGRect, bounds: CGRect, gap: CGFloat = 4) -> CGRect {
        var origin = CGPoint(x: selection.minX, y: selection.minY - gap - size.height)
        if origin.y < bounds.minY {
            origin.y = selection.minY + gap
            origin.x = selection.minX + gap
        }
        origin.x = min(max(origin.x, bounds.minX), bounds.maxX - size.width)
        return CGRect(origin: origin, size: size)
    }

    /// 跟随光标的浮层（如放大镜）：默认在光标右下，超出屏幕则翻到左侧 / 上方。
    public static func cursorAccessoryFrame(for size: CGSize, cursor: CGPoint, bounds: CGRect,
                                            offset: CGFloat = 20) -> CGRect {
        var origin = CGPoint(x: cursor.x + offset, y: cursor.y + offset)
        if origin.x + size.width > bounds.maxX { origin.x = cursor.x - offset - size.width }
        if origin.y + size.height > bounds.maxY { origin.y = cursor.y - offset - size.height }
        origin.x = max(origin.x, bounds.minX)
        origin.y = max(origin.y, bounds.minY)
        return CGRect(origin: origin, size: size)
    }
}
