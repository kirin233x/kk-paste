import CoreGraphics

/// 长图文字识别的分块：Vision 处理很高的图片时又慢又容易漏字（内部会把整张图缩小）。
/// 把长图切成彼此重叠的横条分别识别，再按「归属区间」去掉重叠部分的重复行。
public enum OCRTiling {
    public struct Tile: Equatable {
        /// 在原图中的像素区域（左上原点）。
        public let rect: CGRect
        /// 归属区间：识别结果的中心 y（原图坐标）落在 [ownMinY, ownMaxY) 内才保留，避免重叠区重复。
        public let ownMinY: CGFloat
        public let ownMaxY: CGFloat

        public func owns(midY: CGFloat) -> Bool { midY >= ownMinY && midY < ownMaxY }
    }

    /// - Parameters:
    ///   - maxAspect: 每块最高为宽度的多少倍（不低于 minTileHeight）。
    ///   - overlap: 相邻两块的重叠像素；单行文字高度不超过 overlap / 2 时一定完整出现在某一块里。
    public static func tiles(width: Int, height: Int, maxAspect: CGFloat = 1.5,
                             minTileHeight: Int = 1200, overlap: Int = 200) -> [Tile] {
        let w = CGFloat(max(1, width)), h = CGFloat(max(1, height))
        let tileH = max(CGFloat(minTileHeight), (w * maxAspect).rounded(.down))
        guard h > tileH * 1.15 else {
            return [Tile(rect: CGRect(x: 0, y: 0, width: w, height: h), ownMinY: 0, ownMaxY: .infinity)]
        }
        let ov = min(CGFloat(overlap), tileH / 3)
        let step = tileH - ov
        var starts: [CGFloat] = []
        var y: CGFloat = 0
        while y + tileH < h {
            starts.append(y)
            y += step
        }
        // 最后一块贴齐底边
        starts.append(max(0, h - tileH))
        var tiles: [Tile] = []
        for (i, start) in starts.enumerated() {
            let end = min(h, start + tileH)
            let ownMin: CGFloat = i == 0 ? 0 : (start + min(h, starts[i - 1] + tileH)) / 2
            let ownMax: CGFloat = i == starts.count - 1 ? .infinity : (starts[i + 1] + end) / 2
            tiles.append(Tile(rect: CGRect(x: 0, y: start, width: w, height: end - start), ownMinY: ownMin, ownMaxY: ownMax))
        }
        return tiles
    }
}
