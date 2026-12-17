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
            case .mismatch: return "无法可靠拼接，请往回滚一点并保留至少 1/3 重叠"
            case .limit: return "已达长图尺寸上限，请完成本次截图"
            case .memory: return "无法创建图片，请减小选区"
            }
        }
    }

    public let axis: Axis
    private var strips: [CGImage] = []
    private var previous: [UInt8] = []
    private var width = 0, height = 0
    public private(set) var length = 0
    public var count: Int { strips.count }

    public init(axis: Axis) { self.axis = axis }

    private static func bitmap(_ w: Int, _ h: Int) throws -> CGContext {
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Failure.memory }
        return context
    }

    public mutating func append(_ image: CGImage) throws {
        let w = image.width, h = image.height
        guard min(w, h) >= 64, count == 0 || (width == w && height == h) else { throw Failure.size }
        let n = axis == .down ? h : w, cross = axis == .down ? w : h
        guard n <= 32000, cross <= 32000, n * cross <= 48_000_000 else { throw Failure.limit }
        let sample = try signature(image)
        let delta = count == 0 ? n : try Self.shift(previous, sample, rows: n)
        guard length + delta <= 32000, (length + delta) * cross <= 48_000_000 else { throw Failure.limit }
        let sw = axis == .down ? w : delta, sh = axis == .down ? delta : h
        // cropping(to:) 可能持有整块屏幕缓冲，拷贝一次以释放源图。
        let ctx = try Self.bitmap(sw, sh)
        ctx.draw(image, in: CGRect(x: sw - w, y: 0, width: w, height: h))
        guard let strip = ctx.makeImage() else { throw Failure.memory }
        strips.append(strip)
        width = w
        height = h
        length += delta
        previous = sample
    }

    public func render() throws -> CGImage {
        guard count > 0 else { throw Failure.size }
        let ctx = try Self.bitmap(axis == .down ? width : length, axis == .down ? length : height)
        var offset = 0
        for strip in strips {
            let x = axis == .down ? 0 : offset
            let y = axis == .down ? length - offset - strip.height : 0
            ctx.draw(strip, in: CGRect(x: x, y: y, width: strip.width, height: strip.height))
            offset += axis == .down ? strip.height : strip.width
        }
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

    private static func shift(_ a: [UInt8], _ b: [UInt8], rows: Int) throws -> Int {
        // 先稀疏筛选，再用完整重叠区复核。跳过两端滚动条，拒绝纯色和周期性重复内容。
        func error(_ delta: Int, coarse: Bool) -> Double {
            let step = coarse ? max(1, (rows - delta) / 64) : 1
            var sum = 0, count = 0
            for y in stride(from: 0, to: rows - delta, by: step) {
                let start = y * samples
                for x in stride(from: 3, to: samples - 3, by: coarse ? 3 : 1) {
                    let i = start + x
                    sum += abs(Int(a[i + delta * samples]) - Int(b[i]))
                    count += 1
                }
            }
            return Double(sum) / Double(count)
        }
        let stationary = error(0, coarse: false)
        guard stationary > 0.15 else { throw Failure.unchanged }
        var candidates = [(delta: Int, score: Double)]()
        for d in 1...(rows * 2 / 3) {
            let score = error(d, coarse: true)
            if score <= 4 { candidates.append((d, score)) }
        }
        candidates.sort { $0.score < $1.score }
        let matches = candidates.prefix(12).map { (delta: $0.delta, score: error($0.delta, coarse: false)) }
            .sorted { $0.score < $1.score }
        guard let best = matches.first, best.score < min(2.5, stationary * 0.35),
              !matches.dropFirst().contains(where: { $0.score <= best.score * 1.15 + 0.02 }) else {
            throw Failure.mismatch
        }
        return best.delta
    }
}
