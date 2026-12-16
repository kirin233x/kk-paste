import CoreGraphics

public enum SelectionHandle: CaseIterable, Equatable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left, move
}

public enum Direction: CaseIterable {
    case left, right, up, down

    /// 像素坐标（y 向下）中的单位向量。
    public var vector: CGVector {
        switch self {
        case .left: return CGVector(dx: -1, dy: 0)
        case .right: return CGVector(dx: 1, dy: 0)
        case .up: return CGVector(dx: 0, dy: -1)
        case .down: return CGVector(dx: 0, dy: 1)
        }
    }
}

/// 选区编辑（纯逻辑）。全部使用像素坐标：原点左上，y 向下，取值为整数像素网格。
public struct SelectionEditor: Equatable {
    public let bounds: CGRect
    public private(set) var rect: CGRect?
    /// 固定宽高比（宽 / 高），nil 表示自由。
    public var aspectRatio: CGFloat?

    public init(bounds: CGRect, rect: CGRect? = nil) {
        self.bounds = bounds
        self.rect = rect.map { PixelMath.integral($0, clampedTo: bounds) }
    }

    public var hasSelection: Bool { (rect?.width ?? 0) >= 1 && (rect?.height ?? 0) >= 1 }

    public mutating func set(_ r: CGRect?) {
        rect = r.map { PixelMath.integral($0.standardized, clampedTo: bounds) }
    }

    public mutating func clear() { rect = nil }

    // MARK: 拖拽创建

    /// 从 anchor 拖到 current（都是像素网格点）。shift 约束为正方形（若设置了宽高比则用宽高比）。
    public mutating func create(from anchor: CGPoint, to current: CGPoint, square: Bool = false) {
        var dx = current.x - anchor.x
        var dy = current.y - anchor.y
        if let ratio = aspectRatio ?? (square ? 1 : nil) {
            let w = abs(dx), h = abs(dy)
            if w / ratio > h {
                dy = (dy < 0 ? -1 : 1) * (w / ratio).rounded()
            } else {
                dx = (dx < 0 ? -1 : 1) * (h * ratio).rounded()
            }
        }
        set(CGRect(x: anchor.x, y: anchor.y, width: dx, height: dy).standardized)
    }

    // MARK: 命中测试

    public static func hitTest(rect: CGRect, point p: CGPoint, tolerance t: CGFloat) -> SelectionHandle? {
        let outer = rect.insetBy(dx: -t, dy: -t)
        guard outer.contains(p) else { return nil }
        let nearLeft = abs(p.x - rect.minX) <= t
        let nearRight = abs(p.x - rect.maxX) <= t
        let nearTop = abs(p.y - rect.minY) <= t
        let nearBottom = abs(p.y - rect.maxY) <= t
        switch (nearLeft, nearRight, nearTop, nearBottom) {
        case (true, _, true, _): return .topLeft
        case (_, true, true, _): return .topRight
        case (true, _, _, true): return .bottomLeft
        case (_, true, _, true): return .bottomRight
        case (true, _, _, _): return .left
        case (_, true, _, _): return .right
        case (_, _, true, _): return .top
        case (_, _, _, true): return .bottom
        default: return rect.contains(p) ? .move : nil
        }
    }

    // MARK: 调整

    /// 以拖拽开始时的 original 为基准，按 handle 应用 delta（像素）。越过对边时自动翻转。
    public mutating func resize(original: CGRect, handle: SelectionHandle, delta: CGVector) {
        if handle == .move {
            move(original: original, delta: delta)
            return
        }
        var minX = original.minX, maxX = original.maxX, minY = original.minY, maxY = original.maxY
        switch handle {
        case .topLeft: minX += delta.dx; minY += delta.dy
        case .top: minY += delta.dy
        case .topRight: maxX += delta.dx; minY += delta.dy
        case .right: maxX += delta.dx
        case .bottomRight: maxX += delta.dx; maxY += delta.dy
        case .bottom: maxY += delta.dy
        case .bottomLeft: minX += delta.dx; maxY += delta.dy
        case .left: minX += delta.dx
        case .move: break
        }
        var r = CGRect(x: min(minX, maxX), y: min(minY, maxY), width: abs(maxX - minX), height: abs(maxY - minY))
        if let ratio = aspectRatio, r.height > 0 {
            let horizontalHandle = handle == .left || handle == .right
            if horizontalHandle {
                r.size.height = (r.width / ratio).rounded()
            } else {
                r.size.width = (r.height * ratio).rounded()
                if handle == .topLeft || handle == .bottomLeft || handle == .left {
                    r.origin.x = original.maxX - r.width
                }
            }
        }
        set(r)
    }

    /// 整体平移，限制在 bounds 内且尺寸不变。
    public mutating func move(original: CGRect, delta: CGVector) {
        var r = original.offsetBy(dx: delta.dx.rounded(), dy: delta.dy.rounded())
        r.origin.x = min(max(r.minX, bounds.minX), bounds.maxX - r.width)
        r.origin.y = min(max(r.minY, bounds.minY), bounds.maxY - r.height)
        set(r)
    }

    /// 在选区外点击：选区扩展到包含该点。
    public mutating func extend(toInclude p: CGPoint) {
        guard let r = rect else { return }
        let minX = min(r.minX, p.x), minY = min(r.minY, p.y)
        let maxX = max(r.maxX, p.x), maxY = max(r.maxY, p.y)
        set(CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY))
    }

    // MARK: 键盘微调

    /// 该方向的边向外扩展 amount 像素。
    public mutating func expand(_ dir: Direction, by amount: CGFloat = 1) {
        guard var r = rect else { return }
        switch dir {
        case .left: r.origin.x -= amount; r.size.width += amount
        case .right: r.size.width += amount
        case .up: r.origin.y -= amount; r.size.height += amount
        case .down: r.size.height += amount
        }
        set(r)
    }

    /// 该方向的边向内收缩 amount 像素（不小于 1 像素）。
    public mutating func shrink(_ dir: Direction, by amount: CGFloat = 1) {
        guard var r = rect else { return }
        switch dir {
        case .left:
            guard r.width > amount else { return }
            r.origin.x += amount; r.size.width -= amount
        case .right:
            guard r.width > amount else { return }
            r.size.width -= amount
        case .up:
            guard r.height > amount else { return }
            r.origin.y += amount; r.size.height -= amount
        case .down:
            guard r.height > amount else { return }
            r.size.height -= amount
        }
        set(r)
    }

    public mutating func nudge(_ dir: Direction, by amount: CGFloat = 1) {
        guard let r = rect else { return }
        move(original: r, delta: CGVector(dx: dir.vector.dx * amount, dy: dir.vector.dy * amount))
    }

    /// 精确设置尺寸（保持左上角），超出边界时向左上移动。
    public mutating func setSize(width: CGFloat, height: CGFloat) {
        let origin = rect?.origin ?? bounds.origin
        var r = CGRect(x: origin.x, y: origin.y, width: min(width, bounds.width), height: min(height, bounds.height))
        if r.maxX > bounds.maxX { r.origin.x = bounds.maxX - r.width }
        if r.maxY > bounds.maxY { r.origin.y = bounds.maxY - r.height }
        set(r)
    }
}

/// 比例预设解析："16:9"、"4/3"、"1.5" → 宽 / 高。
public enum AspectRatioPreset {
    public static func parse(_ text: String) -> CGFloat? {
        let t = text.trimmingCharacters(in: .whitespaces)
        for sep in [":", "/", "x", "×"] where t.contains(sep) {
            let parts = t.components(separatedBy: sep).map { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count == 2, let w = parts[0], let h = parts[1], w > 0, h > 0 else { return nil }
            return CGFloat(w / h)
        }
        guard let v = Double(t), v > 0 else { return nil }
        return CGFloat(v)
    }

    /// 循环顺序：不锁定 → 各个预设 → 不锁定。
    public static func next(after current: Int?, count: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let c = current else { return 0 }
        return c + 1 < count ? c + 1 : nil
    }
}
