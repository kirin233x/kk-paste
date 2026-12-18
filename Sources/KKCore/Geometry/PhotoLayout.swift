import Foundation
import CoreGraphics

/// 横排或竖排，保留每张图原始像素。比例通过扩展画布实现，不拉伸或裁切截图。
public struct PhotoLayout {
    public struct Options: Codable, Equatable {
        public var horizontal = false
        public var padding = 64
        public var gap = 28
        public var radius = 18
        public var shadow = true
        public var alignment = 1
        public var aspect = 0
        public var background = 1
        public var color = RGBAColor(r: 244, g: 245, b: 249)
        public init() {}
    }

    public let size: CGSize
    public let frames: [CGRect] // 左上原点
    public static let ratios = [(0, 0), (16, 9), (4, 3), (1, 1), (9, 16), (5, 4)]

    public init?(_ sizes: [CGSize], options o: Options) {
        guard !sizes.isEmpty, sizes.count <= 32, (0...512).contains(o.padding),
              (0...256).contains(o.gap), (0...128).contains(o.radius), (0...2).contains(o.alignment),
              Self.ratios.indices.contains(o.aspect),
              sizes.allSatisfy({ (1...32000).contains($0.width) && (1...32000).contains($0.height) }) else { return nil }
        let gap = CGFloat(o.gap), pad = CGFloat(o.padding)
        let run = sizes.reduce(CGFloat(0)) { $0 + (o.horizontal ? $1.width : $1.height) } + gap * CGFloat(sizes.count - 1)
        let cross = sizes.map { o.horizontal ? $0.height : $0.width }.max() ?? 0
        var w = (o.horizontal ? run : cross) + pad * 2
        var h = (o.horizontal ? cross : run) + pad * 2
        if o.aspect != 0 {
            let (x, y) = Self.ratios[o.aspect]
            let k = ceil(max(w / CGFloat(x), h / CGFloat(y)))
            w = k * CGFloat(x)
            h = k * CGFloat(y)
        }
        guard w <= 32000, h <= 32000, w * h <= 48_000_000 else { return nil }
        size = CGSize(width: w, height: h)
        var offset = floor(((o.horizontal ? w : h) - run) / 2)
        var rects = [CGRect]()
        for s in sizes {
            let free = o.horizontal ? h - s.height : w - s.width
            let align = pad + floor((free - 2 * pad) * CGFloat(o.alignment) / 2)
            let point = o.horizontal ? CGPoint(x: offset, y: align) : CGPoint(x: align, y: offset)
            rects.append(CGRect(origin: point, size: s))
            offset += (o.horizontal ? s.width : s.height) + gap
        }
        frames = rects
    }
}
