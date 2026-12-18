import Foundation
import zlib

/// 已确定接缝的像素块。大图用只读文件映射，立即取消目录项，最后一个持有者释放时回收。
struct ScrollPixels {
    let width: Int
    let height: Int
    let rgba: Data

    init(width: Int, height: Int, bytes: Data, spill: Bool) throws {
        guard bytes.count == width * height * 4 else { throw CocoaError(.fileReadCorruptFile) }
        self.width = width
        self.height = height
        if !spill { rgba = bytes; return }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        let url = dir.appendingPathComponent("pixels")
        try bytes.write(to: url, options: .withoutOverwriting)
        rgba = try Data(contentsOf: url, options: .alwaysMapped)
    }
}

/// PNG 只有一条 zlib 流。按行压缩并写入连续 IDAT 块，避免创建整图位图或 TIFF。
enum ScrollPNG {
    static func write(_ strips: [ScrollPixels], vertical: Bool, to url: URL) throws {
        guard let first = strips.first else { throw CocoaError(.fileWriteUnknown) }
        let width = vertical ? first.width : strips.reduce(0) { $0 + $1.width }
        let height = vertical ? strips.reduce(0) { $0 + $1.height } : first.height
        guard width > 0, height > 0, width <= Int32.max, height <= Int32.max,
              strips.allSatisfy({ vertical ? $0.width == width : $0.height == height }) else {
            throw CocoaError(.fileWriteOutOfSpace)
        }
        let fm = FileManager.default
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).partial")
        try Data().write(to: tmp, options: .withoutOverwriting)
        defer { try? fm.removeItem(at: tmp) }
        let file = try FileHandle(forWritingTo: tmp)
        defer { try? file.close() }
        func word(_ value: UInt32) -> Data {
            withUnsafeBytes(of: value.bigEndian) { Data($0) }
        }
        func chunk(_ name: String, _ payload: Data) throws {
            var data = word(UInt32(payload.count))
            data.append(contentsOf: name.utf8)
            data.append(payload)
            let checksum = data.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
                crc32(0, b.bindMemory(to: UInt8.self).baseAddress! + 4, uInt(b.count - 4))
            }
            data.append(word(UInt32(checksum)))
            try file.write(contentsOf: data)
        }
        try file.write(contentsOf: Data([137, 80, 78, 71, 13, 10, 26, 10]))
        try chunk("IHDR", word(UInt32(width)) + word(UInt32(height)) + Data([8, 6, 0, 0, 0]))
        try chunk("sRGB", Data([0]))

        var stream = z_stream()
        guard deflateInit_(&stream, 3, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw CocoaError(.fileWriteUnknown)
        }
        defer { deflateEnd(&stream) }
        var compressed = Data(count: 128 * 1024)
        func feed(_ input: Data, finish: Bool = false) throws {
            try input.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
                stream.next_in = UnsafeMutablePointer(mutating: src.bindMemory(to: UInt8.self).baseAddress)
                stream.avail_in = uInt(src.count)
                repeat {
                    try Task.checkCancellation()
                    let status = compressed.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) in
                        stream.next_out = out.bindMemory(to: UInt8.self).baseAddress
                        stream.avail_out = uInt(out.count)
                        return deflate(&stream, finish ? Z_FINISH : Z_NO_FLUSH)
                    }
                    guard status == Z_OK || status == Z_STREAM_END else { throw CocoaError(.fileWriteUnknown) }
                    let length = compressed.count - Int(stream.avail_out)
                    if length > 0 { try chunk("IDAT", compressed.prefix(length)) }
                    if status == Z_STREAM_END { break }
                } while stream.avail_in > 0 || finish
            }
        }

        // 写入每行的滤波字节 0，并将 Core Graphics 的预乘 RGBA 还原成 PNG 直通色。
        var block = Data()
        func append(_ strip: ScrollPixels, _ range: Range<Int>) throws {
            try strip.rgba.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
                var offset = range.lowerBound
                let end = range.upperBound
                while offset < end {
                    let count = min(256 * 1024, end - offset)
                    let start = block.count
                    block.append(src.bindMemory(to: UInt8.self).baseAddress! + offset, count: count)
                    block.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
                        let p = raw.bindMemory(to: UInt8.self).baseAddress!
                        var i = start
                        while i < start + count {
                            let alpha = Int(p[i + 3])
                            if alpha > 0 && alpha < 255 {
                                for c in i..<(i + 3) { p[c] = UInt8(clamping: (Int(p[c]) * 255 + alpha / 2) / alpha) }
                            }
                            i += 4
                        }
                    }
                    offset += count
                    if block.count >= 256 * 1024 {
                        try feed(block)
                        block.removeAll(keepingCapacity: true)
                    }
                }
            }
        }
        if vertical {
            for strip in strips {
                for row in 0..<strip.height {
                    block.append(0)
                    try append(strip, (row * width * 4)..<((row + 1) * width * 4))
                }
            }
        } else {
            for row in 0..<height {
                block.append(0)
                for strip in strips {
                    let stride = strip.width * 4
                    try append(strip, (row * stride)..<((row + 1) * stride))
                }
            }
        }
        try feed(block, finish: true)
        try chunk("IEND", Data())
        try file.synchronize()
        try file.close()
        try Task.checkCancellation()
        if fm.fileExists(atPath: url.path) { _ = try fm.replaceItemAt(url, withItemAt: tmp) }
        else { try fm.moveItem(at: tmp, to: url) }
    }
}
