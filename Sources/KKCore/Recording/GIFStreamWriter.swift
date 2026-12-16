import Foundation

/// 流式写出多帧 GIF：每次接收一张「单帧 GIF」的完整数据（由 ImageIO 单独编码），
/// 取出其中的图像块直接追加到输出文件。
///
/// 为什么不直接用一个 CGImageDestination 加所有帧：ImageIO 在 Finalize 之前会持有每一帧的位图，
/// 长录屏导出时内存会涨到几 GB。这里每帧编码完就写盘，内存只占一帧。
///
/// 每帧的调色板作为该帧的局部颜色表写出（单帧 GIF 里的全局颜色表会被转成局部颜色表），
/// 因此逐帧独立调色板的画质不受影响。
public final class GIFStreamWriter {
    public enum WriterError: Error, LocalizedError, Equatable {
        case invalidFrame(String)
        case sizeMismatch
        case finished

        public var errorDescription: String? {
            switch self {
            case .invalidFrame(let why): return "GIF 帧数据无效：\(why)"
            case .sizeMismatch: return "GIF 各帧尺寸不一致"
            case .finished: return "GIF 已经写完，不能再追加帧"
            }
        }
    }

    private let sink: (Data) throws -> Void
    private let close: () throws -> Void
    private let loopCount: UInt16
    private var size: (w: UInt16, h: UInt16)?
    private var isFinished = false
    public private(set) var frameCount = 0

    /// 写入文件（已存在则覆盖）。loopCount 为 0 表示无限循环。
    public convenience init(url: URL, loopCount: UInt16 = 0) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 0)
        self.init(loopCount: loopCount, sink: { try handle.write(contentsOf: $0) }, close: { try handle.close() })
    }

    /// 自定义输出（测试用）。
    public init(loopCount: UInt16 = 0, sink: @escaping (Data) throws -> Void, close: @escaping () throws -> Void = {}) {
        self.loopCount = loopCount
        self.sink = sink
        self.close = close
    }

    /// 追加一帧。gifData 是只含一帧的完整 GIF 文件数据；delay 单位为厘秒（1/100 秒）。
    public func append(singleFrameGIF gifData: Data, delayCentiseconds: Int) throws {
        guard !isFinished else { throw WriterError.finished }
        let frame = try Self.parse(gifData)
        if let size {
            guard size.w == frame.width, size.h == frame.height else { throw WriterError.sizeMismatch }
        } else {
            size = (frame.width, frame.height)
            try sink(Self.header(width: frame.width, height: frame.height, loopCount: loopCount))
        }
        var out = Data()
        // 图形控制扩展：处置方式 1（保留），保留原帧的透明色设置
        let delay = UInt16(clamping: max(0, delayCentiseconds))
        var packed: UInt8 = 0b0000_0100
        if frame.transparentIndex != nil { packed |= 0x01 }
        out.append(contentsOf: [0x21, 0xF9, 0x04, packed, UInt8(delay & 0xFF), UInt8(delay >> 8), frame.transparentIndex ?? 0, 0x00])
        // 图像描述符（颜色表改为局部）
        out.append(0x2C)
        out.append(contentsOf: Self.le(frame.left))
        out.append(contentsOf: Self.le(frame.top))
        out.append(contentsOf: Self.le(frame.width))
        out.append(contentsOf: Self.le(frame.height))
        out.append(frame.descriptorPacked)
        out.append(frame.colorTable)
        out.append(frame.imageData)
        try sink(out)
        frameCount += 1
    }

    /// 写入结束符并关闭。没有任何帧时抛错。
    public func finish() throws {
        guard !isFinished else { return }
        isFinished = true
        guard frameCount > 0 else {
            try? close()
            throw WriterError.invalidFrame("没有任何帧")
        }
        try sink(Data([0x3B]))
        try close()
    }

    // MARK: - 解析

    struct Frame {
        var width: UInt16
        var height: UInt16
        var left: UInt16
        var top: UInt16
        /// 已设置「有局部颜色表」及其大小的描述符标志字节。
        var descriptorPacked: UInt8
        var colorTable: Data
        /// LZW 最小码长 + 全部数据子块（含结尾的 0 长度块）。
        var imageData: Data
        var transparentIndex: UInt8?
    }

    static func header(width: UInt16, height: UInt16, loopCount: UInt16) -> Data {
        var d = Data("GIF89a".utf8)
        d.append(contentsOf: le(width))
        d.append(contentsOf: le(height))
        d.append(contentsOf: [0x70, 0x00, 0x00]) // 无全局颜色表；颜色分辨率 8 位
        // NETSCAPE2.0 循环扩展
        d.append(contentsOf: [0x21, 0xFF, 0x0B])
        d.append(contentsOf: Array("NETSCAPE2.0".utf8))
        d.append(contentsOf: [0x03, 0x01, UInt8(loopCount & 0xFF), UInt8(loopCount >> 8), 0x00])
        return d
    }

    static func parse(_ data: Data) throws -> Frame {
        let b = [UInt8](data)
        guard b.count >= 13, b[0] == 0x47, b[1] == 0x49, b[2] == 0x46 else { throw WriterError.invalidFrame("不是 GIF 数据") }
        var i = 6
        func need(_ n: Int) throws {
            guard i + n <= b.count else { throw WriterError.invalidFrame("数据被截断") }
        }
        func u16(_ at: Int) -> UInt16 { UInt16(b[at]) | UInt16(b[at + 1]) << 8 }

        let lsdPacked = b[10]
        i = 13
        var globalTable = Data()
        var globalBits: UInt8 = 0
        if lsdPacked & 0x80 != 0 {
            globalBits = lsdPacked & 0x07
            let len = 3 << (Int(globalBits) + 1)
            try need(len)
            globalTable = Data(b[i..<i + len])
            i += len
        }

        var transparent: UInt8?
        while true {
            try need(1)
            let marker = b[i]
            i += 1
            switch marker {
            case 0x21: // 扩展
                try need(1)
                let label = b[i]
                i += 1
                if label == 0xF9 {
                    try need(6)
                    if b[i] == 4, b[i + 1] & 0x01 != 0 { transparent = b[i + 4] }
                }
                try skipSubBlocks(b, &i)
            case 0x2C: // 图像描述符
                try need(9)
                let left = u16(i), top = u16(i + 2), w = u16(i + 4), h = u16(i + 6)
                var packed = b[i + 8]
                i += 9
                var table: Data
                if packed & 0x80 != 0 {
                    let len = 3 << (Int(packed & 0x07) + 1)
                    try need(len)
                    table = Data(b[i..<i + len])
                    i += len
                } else {
                    guard !globalTable.isEmpty else { throw WriterError.invalidFrame("缺少颜色表") }
                    table = globalTable
                    // 保留交错标志，设为有局部颜色表，大小沿用全局表
                    packed = 0x80 | (packed & 0x40) | globalBits
                }
                try need(1)
                let dataStart = i
                i += 1 // LZW 最小码长
                try skipSubBlocks(b, &i)
                guard w > 0, h > 0 else { throw WriterError.invalidFrame("尺寸为 0") }
                return Frame(width: w, height: h, left: left, top: top, descriptorPacked: packed,
                             colorTable: table, imageData: Data(b[dataStart..<i]), transparentIndex: transparent)
            case 0x3B:
                throw WriterError.invalidFrame("没有图像块")
            default:
                throw WriterError.invalidFrame(String(format: "未知块 0x%02X", marker))
            }
        }
    }

    /// 跳过一串数据子块（含结尾的 0 长度块）。
    private static func skipSubBlocks(_ b: [UInt8], _ i: inout Int) throws {
        while true {
            guard i < b.count else { throw WriterError.invalidFrame("数据被截断") }
            let n = Int(b[i])
            i += 1
            if n == 0 { return }
            guard i + n <= b.count else { throw WriterError.invalidFrame("数据被截断") }
            i += n
        }
    }

    private static func le(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8)] }
}
