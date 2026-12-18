import Foundation
import CoreGraphics

/// 只保留上一帧的灰度采样和每一帧实际新增的像素，避免每次都重绘整张长图。
public struct ScrollStitcher {
    public enum Axis { case down, right }
    public enum Failure: LocalizedError {
        case size, unchanged, mismatch, limit, memory
        public var errorDescription: String? {
            switch self {
            case .size: return "选区尺寸不同或小于 64 × 64 像素"
            case .unchanged: return "画面没有变化，请继续滚动"
            case .mismatch: return "未找到相同内容，请回滚一些，待页面停稳后重试"
            case .limit: return "图片超过 PNG 格式的尺寸范围"
            case .memory: return "无法创建图片，请减小选区"
            }
        }
    }

    public let axis: Axis
    private var strips: [ScrollPixels] = []
    private var tail: CGImage?
    private var previous: [UInt8] = []
    private var width = 0, height = 0
    public private(set) var length = 0
    public var count: Int { tail == nil ? 0 : strips.count + 1 }
    public var outputWidth: Int { axis == .down ? width : length }
    public var outputHeight: Int { axis == .down ? length : height }
    // 仅决定是否绕过整图位图、历史双份编码及 TIFF 剪贴板，不限制继续拼接。
    public var needsFileExport: Bool {
        max(outputWidth, outputHeight) > 32_000 || outputWidth * outputHeight > 48_000_000
    }

    public init(axis: Axis) { self.axis = axis }

    private static func bitmap(_ w: Int, _ h: Int) throws -> CGContext {
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Failure.memory }
        return context
    }

    public mutating func append(_ image: CGImage) throws {
        let w = image.width, h = image.height
        guard min(w, h) >= 64, count == 0 || (width == w && height == h) else { throw Failure.size }
        let n = axis == .down ? h : w, cross = axis == .down ? w : h
        guard cross <= Int32.max, n <= Int32.max else { throw Failure.limit }
        let sample = try signature(image)
        let match = count == 0 ? (delta: n, seam: 0) : try Self.shift(previous, sample, rows: n)
        let delta = match.delta
        guard length + delta <= Int32.max else { throw Failure.limit }

        // 接缝在新帧的 seam、旧帧的 seam + delta。只替换上一条带的末尾，
        // 小步滚动时也不回退到已确认的接缝之前。所有拷贝成功后才提交状态。
        var seam = match.seam
        var prefix: ScrollPixels?
        if let tail {
            let size = axis == .down ? tail.height : tail.width
            seam = max(seam, n - size - delta + 1)
            let keep = size - (n - seam - delta)
            let fixed = keep < size ? try copy(tail, from: 0, length: keep) : tail
            prefix = try pixels(fixed, spill: length * cross > 8_000_000)
        }
        let strip = try copy(image, from: seam, length: n - seam)
        if let prefix { strips.append(prefix) }
        tail = strip
        width = w
        height = h
        length += delta
        previous = sample
    }

    // cropping(to:) 会持有原始屏幕缓冲。按整数像素绘制，只保留需要的部分。
    private func copy(_ image: CGImage, from start: Int, length: Int) throws -> CGImage {
        let down = axis == .down
        let ctx = try Self.bitmap(down ? image.width : length, down ? length : image.height)
        let x = down ? 0 : -start
        let y = down ? start + length - image.height : 0
        ctx.draw(image, in: CGRect(x: x, y: y, width: image.width, height: image.height))
        guard let strip = ctx.makeImage() else { throw Failure.memory }
        return strip
    }

    private func pixels(_ image: CGImage, spill: Bool) throws -> ScrollPixels {
        guard let data = image.dataProvider?.data else { throw Failure.memory }
        return try ScrollPixels(width: image.width, height: image.height, bytes: data as Data, spill: spill)
    }

    public func exportPNG(to url: URL) throws {
        guard let tail else { throw Failure.size }
        let all = strips + [try pixels(tail, spill: false)]
        try ScrollPNG.write(all, vertical: axis == .down, to: url)
    }

    // 文件预览只取开头一段，所有复制和拖出操作仍使用完整 PNG。
    public func render(preview: Bool = false) throws -> CGImage {
        guard let tail else { throw Failure.size }
        guard preview || !needsFileExport else { throw Failure.memory }
        let extent = preview ? min(length, 1600) : length
        let ctx = try Self.bitmap(axis == .down ? width : extent, axis == .down ? extent : height)
        var offset = 0
        func draw(_ strip: CGImage) {
            let x = axis == .down ? 0 : offset
            let y = axis == .down ? extent - offset - strip.height : 0
            ctx.draw(strip, in: CGRect(x: x, y: y, width: strip.width, height: strip.height))
            offset += axis == .down ? strip.height : strip.width
        }
        for part in strips {
            if offset >= extent { break }
            guard let provider = CGDataProvider(data: part.rgba as CFData),
                  let image = CGImage(width: part.width, height: part.height, bitsPerComponent: 8, bitsPerPixel: 32,
                                      bytesPerRow: part.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: tail.bitmapInfo, provider: provider, decode: nil,
                                      shouldInterpolate: false, intent: .defaultIntent) else { throw Failure.memory }
            draw(image)
        }
        if offset < extent { draw(tail) }
        guard let image = ctx.makeImage() else { throw Failure.memory }
        return image
    }

    private static let samples = 96

    // 不缩放滚动轴。横向滚动时将列转为行，使两个方向共用匹配逻辑。
    private func signature(_ image: CGImage) throws -> [UInt8] {
        let w = axis == .down ? Self.samples : image.width
        let h = axis == .down ? image.height : Self.samples
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = ctx.data else { throw Failure.memory }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        if axis == .down { return Array(UnsafeBufferPointer(start: bytes, count: w * h)) }
        var result = [UInt8](repeating: 0, count: w * h)
        for x in 0..<w {
            for y in 0..<h { result[x * h + y] = bytes[y * w + x] }
        }
        return result
    }

    private static func shift(_ a: [UInt8], _ b: [UInt8], rows: Int) throws -> (delta: Int, seam: Int) {
        // 先定位真正变化的区域。固定栏、IDE 侧栏和边缘滚动条不应参与位移评分。
        var changes = [Int](repeating: 0, count: samples)
        var first = rows, last = 0
        for y in 0..<rows {
            var changed = 0
            for x in 3..<(samples - 3) {
                let i = y * samples + x
                if abs(Int(a[i]) - Int(b[i])) >= 4 {
                    changes[x] += 1
                    changed += 1
                }
            }
            if changed >= 2 { first = min(first, y); last = y }
        }
        let columns = changes.indices.filter { changes[$0] >= 3 }
        guard columns.count >= 2, last > first else { throw Failure.unchanged }
        // 两侧各保留一行作为梯度采样，避开固定栏边界处的强边缘。
        let start = first + 1, end = last
        let maxDelta = end - start - max(20, (end - start) / 12)
        guard maxDelta > 0 else { throw Failure.mismatch }

        // 比较沿滚动轴的有向亮度变化。空白不贡献分数，限制单个高对比度像素的权重。
        func edges(_ image: [UInt8]) -> [Int8] {
            var result = [Int8](repeating: 0, count: image.count)
            for y in start..<end {
                for x in columns {
                    let i = y * samples + x
                    let g = Int(image[i + samples]) - Int(image[i - samples])
                    if abs(g) >= 3 { result[i] = Int8(max(-64, min(64, g))) }
                }
            }
            return result
        }
        let left = edges(a), right = edges(b)
        func similarity(_ delta: Int, coarse: Bool) -> Double {
            let overlap = end - start - delta
            let steps = coarse ? min(overlap, 112) : overlap
            var energy = 0, error = 0, matches = 0
            for k in 0..<steps {
                let y = start + k * overlap / steps
                let base = y * samples
                var shared = 0
                for x in columns {
                    let i = base + x, j = i + delta * samples
                    let p = Int(left[j]), q = Int(right[i])
                    if p == 0 && q == 0 { continue }
                    let total = abs(p) + abs(q)
                    let difference = abs(p - q)
                    energy += total
                    error += difference
                    shared += total - difference
                }
                if shared >= 12 { matches += 1 }
            }
            guard matches >= (coarse ? 3 : 6), energy > 0 else { return 0 }
            return 1 - Double(error) / Double(energy)
        }

        var candidates = [(delta: Int, score: Double)]()
        for d in 1...maxDelta {
            let score = similarity(d, coarse: true)
            if score >= 0.45 { candidates.append((d, score)) }
        }
        candidates.sort { $0.score > $1.score }
        let matches = candidates.prefix(12).map { (delta: $0.delta, score: similarity($0.delta, coarse: false)) }
            .sorted { $0.score > $1.score }
        guard let best = matches.first, best.score >= 0.70,
              !matches.dropFirst().contains(where: { best.score - $0.score < (best.score >= 0.92 ? 0.01 : 0.08) }) else {
            throw Failure.mismatch
        }
        // 从重叠正文中间寻找低误差接缝，使首屏只保留一次顶栏，末屏只保留一次底栏。
        let overlap = end - start - best.delta
        let middle = start + overlap / 2
        var seam = middle, lowest = Int.max
        for y in (middle - overlap / 4)...(middle + overlap / 4) {
            var cost = abs(y - middle)
            for x in columns {
                let i = y * samples + x
                cost += abs(Int(a[i + best.delta * samples]) - Int(b[i]))
            }
            if cost < lowest { lowest = cost; seam = y }
        }
        return (best.delta, seam)
    }
}
