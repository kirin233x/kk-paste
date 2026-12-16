import Foundation

public struct AnnotationSettings: Codable, Equatable {
    public static let defaultPalette: [RGBAColor] = [
        RGBAColor(r: 255, g: 59, b: 48), RGBAColor(r: 255, g: 149, b: 0), RGBAColor(r: 255, g: 204, b: 0),
        RGBAColor(r: 52, g: 199, b: 89), RGBAColor(r: 0, g: 122, b: 255), RGBAColor(r: 175, g: 82, b: 222),
        RGBAColor(r: 0, g: 0, b: 0), RGBAColor(r: 255, g: 255, b: 255),
    ]

    /// 调色板（可自定义数量与顺序，可导入导出）。
    public var palette: [RGBAColor] = AnnotationSettings.defaultPalette
    /// 画笔笔尖预设（线宽，2–5 个）。
    public var penPresets: [Double] = [2, 4, 8]
    /// 每种工具上次使用的样式（key 为 AnnotationTool.rawValue）。
    public var toolStyles: [String: AnnotationStyle] = [:]
    /// 序号起始值。
    public var counterStart: Int = 1

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AnnotationSettings()
        palette = c.value(.palette, default: d.palette)
        if palette.isEmpty { palette = d.palette }
        penPresets = c.value(.penPresets, default: d.penPresets)
        if penPresets.count < 2 { penPresets = d.penPresets }
        if penPresets.count > 5 { penPresets = Array(penPresets.prefix(5)) }
        toolStyles = c.value(.toolStyles, default: d.toolStyles)
        counterStart = c.value(.counterStart, default: d.counterStart)
    }

    private enum CodingKeys: String, CodingKey { case palette, penPresets, toolStyles, counterStart }
}

/// 配色方案的导入 / 导出格式：每行一个颜色值（#RRGGBB 或 #RRGGBBAA），# 开头的注释行和空行被忽略。
public enum PaletteFile {
    public static func export(_ colors: [RGBAColor]) -> String {
        "# kkpaste palette\n" + colors.map { ColorFormat.hex.string(for: $0) }.joined(separator: "\n") + "\n"
    }

    public static func parse(_ text: String) -> [RGBAColor] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let s = line.trimmingCharacters(in: .whitespaces)
            if s.isEmpty || (s.hasPrefix("#") && s.contains(" ")) || s.hasPrefix("//") { return nil }
            return ColorParser.parse(s)
        }
    }
}
