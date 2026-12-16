import CoreGraphics
import Foundation

/// 一段识别出的文字及其包围盒（图像坐标，y 向下，单位不限）。
public struct TextFragment: Equatable {
    public var text: String
    public var box: CGRect
    public init(text: String, box: CGRect) {
        self.text = text
        self.box = box
    }
}

/// 把 OCR 片段排成阅读顺序的文本：按垂直重叠分行，行内从左到右，
/// 中日韩字符之间不加空格，西文之间加空格；行距明显变大时插入空行。
public enum TextLayout {
    public static func lines(_ fragments: [TextFragment]) -> [[TextFragment]] {
        let sorted = fragments.filter { !$0.text.isEmpty }.sorted { $0.box.midY < $1.box.midY }
        var lines: [[TextFragment]] = []
        var lineBoxes: [CGRect] = []
        for f in sorted {
            if let i = lineBoxes.indices.last, overlapRatio(lineBoxes[i], f.box) > 0.5 {
                lines[i].append(f)
                lineBoxes[i] = lineBoxes[i].union(f.box)
            } else {
                lines.append([f])
                lineBoxes.append(f.box)
            }
        }
        return lines.map { $0.sorted { $0.box.minX < $1.box.minX } }
    }

    public static func text(_ fragments: [TextFragment]) -> String {
        let ls = lines(fragments)
        guard !ls.isEmpty else { return "" }
        let boxes = ls.map { $0.map(\.box).reduce($0[0].box) { $0.union($1) } }
        let heights = boxes.map(\.height).sorted()
        let medianHeight = heights[heights.count / 2]
        var out = ""
        for (i, line) in ls.enumerated() {
            if i > 0 {
                let gap = boxes[i].minY - boxes[i - 1].maxY
                out += gap > medianHeight * 1.2 ? "\n\n" : "\n"
            }
            out += join(line.map(\.text))
        }
        return out
    }

    /// 合并为一段：去掉行尾换行（中文直接连接，西文用空格）。
    public static func unwrap(_ text: String) -> String {
        let paragraphs = text.components(separatedBy: "\n\n")
        return paragraphs.map { join($0.components(separatedBy: "\n")) }.joined(separator: "\n\n")
    }

    static func join(_ parts: [String]) -> String {
        var out = ""
        for p in parts {
            let t = p.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty else { continue }
            if let last = out.unicodeScalars.last, let first = t.unicodeScalars.first,
               !(isCJK(last) || isCJK(first)) {
                out += " "
            }
            out += t
        }
        return out
    }

    static func isCJK(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x3000...0x303F, 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF,
             0xF900...0xFAFF, 0xFF00...0xFFEF, 0xAC00...0xD7AF, 0x20000...0x2FA1F:
            return true
        default:
            return false
        }
    }

    static func overlapRatio(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let overlap = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        let base = min(a.height, b.height)
        return base > 0 ? overlap / base : 0
    }
}

/// 条码内容分类：可点击的链接等。
public enum BarcodePayload {
    /// 内容是 http(s) 链接时返回 URL。
    public static func url(from payload: String) -> URL? {
        let t = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let comps = URLComponents(string: t), let scheme = comps.scheme?.lowercased(),
              ["http", "https"].contains(scheme), comps.host?.isEmpty == false else { return nil }
        return comps.url
    }
}
