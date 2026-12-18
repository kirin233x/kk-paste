import Foundation
import CoreGraphics

/// 横划时找离笔迹最近的连续高对比度像素行。无文字、照片或斜画时回退到原笔迹。
public enum Highlighter {
    public static func line(in rows: [Int], near center: Int, tolerance: Int) -> Range<Int>? {
        var best: Range<Int>?
        var start: Int?, last = 0
        for i in 0..<(rows.count + 3) {
            if i < rows.count && rows[i] >= 2 {
                if start == nil { start = i }
                last = i
            } else if let first = start, i - last > 2 {
                let line = first..<(last + 1)
                let distance = abs((first + last) / 2 - center)
                if first > 0, last < rows.count - 1, line.count >= 5, line.count <= tolerance * 3,
                   distance <= tolerance, distance < (best.map { abs(($0.lowerBound + $0.upperBound - 1) / 2 - center) } ?? Int.max) {
                    best = line
                }
                start = nil
            }
        }
        return best
    }

    public static func aligned(_ annotation: Annotation, image: CGImage, bounds: CGRect) -> Annotation {
        let a = annotation
        guard let start = a.points.first, let end = a.points.last, a.isFreehandArea else { return a }
        let stroke = AnnotationGeometry.pointsBounds(a.points)
        let tolerance = min(60, max(10, Int(a.style.lineWidth)))
        guard stroke.width >= 20, stroke.height <= min(stroke.width / 5, CGFloat(tolerance)),
              abs(start.x - end.x) >= stroke.width * 0.8 else { return a }
        let search = CGRect(x: stroke.minX, y: stroke.midY - CGFloat(2 * tolerance),
                            width: stroke.width, height: CGFloat(4 * tolerance)).integral.intersection(bounds)
        guard !search.isNull, let crop = image.cropping(to: search) else { return a }
        let width = min(640, crop.width)
        guard let ctx = CGContext(data: nil, width: width, height: crop.height, bitsPerComponent: 8, bytesPerRow: width,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = ctx.data else { return a }
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: crop.height))
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        var rows = [Int](repeating: 0, count: crop.height)
        for y in rows.indices {
            let base = y * width
            for x in 1..<width where abs(Int(pixels[base + x]) - Int(pixels[base + x - 1])) > 28 { rows[y] += 1 }
        }
        guard let line = line(in: rows, near: Int(stroke.midY - search.minY), tolerance: tolerance) else { return a }
        let padding = max(2, CGFloat(line.count) * 0.12)
        var result = a
        result.style.areaShape = .rect
        result.points = [CGPoint(x: stroke.minX, y: max(bounds.minY, search.minY + CGFloat(line.lowerBound) - padding)),
                         CGPoint(x: stroke.maxX, y: min(bounds.maxY, search.minY + CGFloat(line.upperBound) + padding))]
        return result
    }
}
