import CoreGraphics
import Foundation

/// 标注几何（纯逻辑）：约束、外接矩形、命中测试、控制点。
public enum AnnotationGeometry {
    // MARK: 约束

    /// ⇧：把 end 约束到与 start 成水平 / 垂直 / 45°。
    public static func snap45(from start: CGPoint, to end: CGPoint) -> CGPoint {
        let dx = end.x - start.x, dy = end.y - start.y
        let len = hypot(dx, dy)
        guard len > 0 else { return end }
        let angle = atan2(dy, dx)
        let step = CGFloat.pi / 4
        let snapped = (angle / step).rounded() * step
        return CGPoint(x: start.x + len * cos(snapped), y: start.y + len * sin(snapped))
    }

    /// 矩形 / 椭圆的两点：⇧ 约束为正方形 / 正圆，⌥ 以 start 为中心。
    public static func constrainedRect(from start: CGPoint, to end: CGPoint, square: Bool, fromCenter: Bool) -> (CGPoint, CGPoint) {
        var dx = end.x - start.x, dy = end.y - start.y
        if square {
            let m = max(abs(dx), abs(dy))
            dx = dx < 0 ? -m : m
            dy = dy < 0 ? -m : m
        }
        if fromCenter {
            return (CGPoint(x: start.x - dx, y: start.y - dy), CGPoint(x: start.x + dx, y: start.y + dy))
        }
        return (start, CGPoint(x: start.x + dx, y: start.y + dy))
    }

    // MARK: 外接矩形

    /// 曲线控制点沿箭头法线偏移，命中测试与绘制共用。
    public static func arrowControl(_ a: Annotation) -> CGPoint? {
        guard a.tool == .arrow, a.points.count == 2, abs(a.style.bend) > 0.001 else { return nil }
        let p = a.points[0], q = a.points[1], k = CGFloat(a.style.bend)
        return CGPoint(x: (p.x + q.x) / 2 - (q.y - p.y) * k, y: (p.y + q.y) / 2 + (q.x - p.x) * k)
    }

    private static func arrowCurve(_ a: Annotation) -> [CGPoint] {
        guard let c = arrowControl(a) else { return a.points }
        let p = a.points[0], q = a.points[1]
        return (0...48).map { i in
            let t = CGFloat(i) / 48, u = 1 - t
            let x = u * u * p.x + 2 * t * u * c.x + t * t * q.x
            let y = u * u * p.y + 2 * t * u * c.y + t * t * q.y
            return CGPoint(x: x, y: y)
        }
    }

    /// 未旋转的几何外接矩形（不含线宽）。文本、序号需要外部提供尺寸。
    public static func baseBounds(_ a: Annotation, textSize: CGSize = .zero) -> CGRect {
        switch a.tool {
        case .arrow: return pointsBounds(arrowCurve(a))
        case .text:
            let p = a.points.first ?? .zero
            return CGRect(origin: p, size: textSize)
        case .counter:
            let r = counterRadius(a)
            let c = a.points.first ?? .zero
            var rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
            if a.points.count > 1 { rect = rect.union(CGRect(origin: a.points[1], size: .zero)) }
            return rect
        case .magnifier:
            guard a.points.count >= 3 else { return a.twoPointRect }
            let src = a.twoPointRect
            let r = magnifierRadius(a)
            let c = a.points[2]
            return src.union(CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        default:
            return pointsBounds(a.points)
        }
    }

    public static func pointsBounds(_ pts: [CGPoint]) -> CGRect {
        guard let first = pts.first else { return .zero }
        var minX = first.x, minY = first.y, maxX = first.x, maxY = first.y
        for p in pts.dropFirst() {
            minX = min(minX, p.x); minY = min(minY, p.y); maxX = max(maxX, p.x); maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    public static func counterRadius(_ a: Annotation) -> CGFloat {
        CGFloat(a.style.fontSize) * 0.85 + 4
    }

    public static func magnifierRadius(_ a: Annotation) -> CGFloat {
        let src = a.twoPointRect
        return max(src.width, src.height) / 2 * CGFloat(a.style.magnification)
    }

    /// 含线宽、考虑旋转的外接矩形（用于重绘区域与选择框）。
    public static func visualBounds(_ a: Annotation, textSize: CGSize = .zero) -> CGRect {
        var b = baseBounds(a, textSize: textSize)
        let pad = CGFloat(a.style.lineWidth) / 2 + (a.tool == .arrow ? CGFloat(a.style.lineWidth) * 3 : 0)
        b = b.insetBy(dx: -pad, dy: -pad)
        guard a.rotation != 0, a.supportsRotation else { return b }
        let c = CGPoint(x: b.midX, y: b.midY)
        let corners = [CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.maxX, y: b.minY),
                       CGPoint(x: b.maxX, y: b.maxY), CGPoint(x: b.minX, y: b.maxY)].map { rotate($0, around: c, by: a.rotation) }
        return pointsBounds(corners)
    }

    public static func rotate(_ p: CGPoint, around c: CGPoint, by angle: Double) -> CGPoint {
        let s = CGFloat(sin(angle)), co = CGFloat(cos(angle))
        let dx = p.x - c.x, dy = p.y - c.y
        return CGPoint(x: c.x + dx * co - dy * s, y: c.y + dx * s + dy * co)
    }

    // MARK: 命中测试

    public static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    /// 点是否命中标注（tolerance 为像素）。
    public static func hitTest(_ a: Annotation, point: CGPoint, tolerance: CGFloat, textSize: CGSize = .zero) -> Bool {
        let base = baseBounds(a, textSize: textSize)
        // 旋转的对象先把点逆旋转回对象坐标系
        var p = point
        if a.rotation != 0 && a.supportsRotation {
            p = rotate(point, around: CGPoint(x: base.midX, y: base.midY), by: -a.rotation)
        }
        let tol = tolerance + CGFloat(a.style.lineWidth) / 2
        switch a.tool {
        case .rect:
            if a.style.fill != nil { return base.insetBy(dx: -tol, dy: -tol).contains(p) }
            return base.insetBy(dx: -tol, dy: -tol).contains(p) && !base.insetBy(dx: tol, dy: tol).contains(p)
        case .ellipse:
            let rx = base.width / 2, ry = base.height / 2
            guard rx > 0, ry > 0 else { return base.insetBy(dx: -tol, dy: -tol).contains(p) }
            let nx = (p.x - base.midX), ny = (p.y - base.midY)
            let outer = pow(nx / (rx + tol), 2) + pow(ny / (ry + tol), 2) <= 1
            if a.style.fill != nil { return outer }
            let innerRx = max(0.1, rx - tol), innerRy = max(0.1, ry - tol)
            let inner = pow(nx / innerRx, 2) + pow(ny / innerRy, 2) < 1
            return outer && !inner
        case .arrow: return polylineHit(arrowCurve(a), p, tol)
        case .line, .polyline, .pen:
            return polylineHit(a.points, p, tol)
        case .marker, .mosaic, .blur, .eraser:
            if a.style.areaShape == .freehand { return polylineHit(a.points, p, tol) }
            return base.insetBy(dx: -tolerance, dy: -tolerance).contains(p)
        case .text, .counter, .spotlight, .blackout:
            return base.insetBy(dx: -tolerance, dy: -tolerance).contains(p)
        case .magnifier:
            guard a.points.count >= 3 else { return false }
            let r = magnifierRadius(a)
            return a.twoPointRect.insetBy(dx: -tol, dy: -tol).contains(p) || hypot(p.x - a.points[2].x, p.y - a.points[2].y) <= r + tol
        case .select:
            return false
        }
    }

    static func polylineHit(_ pts: [CGPoint], _ p: CGPoint, _ tol: CGFloat) -> Bool {
        if pts.count == 1 { return hypot(p.x - pts[0].x, p.y - pts[0].y) <= tol }
        for i in 0..<max(0, pts.count - 1) where distance(from: p, toSegment: pts[i], pts[i + 1]) <= tol {
            return true
        }
        return false
    }

    /// 框选：标注外接矩形与框相交即选中。
    public static func intersects(_ a: Annotation, rect: CGRect, textSize: CGSize = .zero) -> Bool {
        visualBounds(a, textSize: textSize).intersects(rect)
    }

    // MARK: 控制点

    public enum Handle: Equatable {
        case point(Int)            // 直接编辑某个几何点
        case corner(Int)           // 外接矩形角：0 左上，1 右上，2 右下，3 左下
        case rotation
    }

    /// 控制点及其位置（未旋转坐标，调用方按 rotation 绘制）。
    public static func handles(_ a: Annotation, textSize: CGSize = .zero) -> [(Handle, CGPoint)] {
        switch a.tool {
        case .line, .arrow, .polyline:
            return a.points.enumerated().map { (.point($0.offset), $0.element) }
        case .counter:
            return a.points.count > 1 ? [(.point(1), a.points[1])] : []
        case .magnifier:
            guard a.points.count >= 3 else { return [] }
            return [(.point(0), a.points[0]), (.point(1), a.points[1]), (.point(2), a.points[2])]
        case .pen, .text, .select:
            return rotationHandle(a, textSize: textSize)
        default:
            if a.isFreehandArea { return [] }
            let b = baseBounds(a, textSize: textSize)
            var hs: [(Handle, CGPoint)] = [
                (.corner(0), CGPoint(x: b.minX, y: b.minY)), (.corner(1), CGPoint(x: b.maxX, y: b.minY)),
                (.corner(2), CGPoint(x: b.maxX, y: b.maxY)), (.corner(3), CGPoint(x: b.minX, y: b.maxY)),
            ]
            hs += rotationHandle(a, textSize: textSize)
            return hs
        }
    }

    private static func rotationHandle(_ a: Annotation, textSize: CGSize) -> [(Handle, CGPoint)] {
        guard a.supportsRotation else { return [] }
        let b = baseBounds(a, textSize: textSize)
        return [(.rotation, CGPoint(x: b.midX, y: b.minY - 24))]
    }

    /// 拖动控制点：original 为拖动开始时的标注，to 为当前指针位置（像素）。
    public static func drag(_ handle: Handle, of original: Annotation, to target: CGPoint,
                            square: Bool = false, fromCenter: Bool = false, textSize: CGSize = .zero) -> Annotation {
        var a = original
        let base = baseBounds(original, textSize: textSize)
        let center = CGPoint(x: base.midX, y: base.midY)
        // 旋转对象：把指针转换回对象坐标
        var p = target
        if original.rotation != 0 && original.supportsRotation && handle != .rotation {
            p = rotate(target, around: center, by: -original.rotation)
        }
        switch handle {
        case .point(let i):
            guard a.points.indices.contains(i) else { return a }
            if square, (a.tool == .line || a.tool == .arrow || a.tool == .polyline), a.points.count >= 2 {
                let anchor = a.points[i == 0 ? 1 : i - 1]
                p = snap45(from: anchor, to: p)
            }
            a.points[i] = p
        case .corner(let i):
            let opposite: CGPoint
            switch i {
            case 0: opposite = CGPoint(x: base.maxX, y: base.maxY)
            case 1: opposite = CGPoint(x: base.minX, y: base.maxY)
            case 2: opposite = CGPoint(x: base.minX, y: base.minY)
            default: opposite = CGPoint(x: base.maxX, y: base.minY)
            }
            let anchor = fromCenter ? center : opposite
            let (p0, p1) = constrainedRect(from: anchor, to: p, square: square, fromCenter: fromCenter)
            a.points = [p0, p1]
            if original.tool == .magnifier, original.points.count >= 3 { a.points.append(original.points[2]) }
        case .rotation:
            let angle = atan2(target.y - center.y, target.x - center.x) + .pi / 2
            var deg = angle * 180 / .pi
            if square { deg = (deg / 15).rounded() * 15 }
            a.rotation = deg * .pi / 180
        }
        return a
    }

    public static func move(_ a: Annotation, by d: CGVector) -> Annotation {
        var b = a
        b.points = a.points.map { CGPoint(x: $0.x + d.dx, y: $0.y + d.dy) }
        return b
    }
}
