import CoreGraphics
import Foundation

/// 贴图几何（纯逻辑）。
public enum PinGeometry {
    /// 尺寸 size 旋转 degrees 后的外接矩形尺寸。
    public static func rotatedBoundingSize(_ size: CGSize, degrees: Double) -> CGSize {
        let r = degrees * .pi / 180
        let c = abs(cos(r)), s = abs(sin(r))
        let w = size.width * c + size.height * s
        let h = size.width * s + size.height * c
        // 消除浮点误差（90° 的倍数时应为精确值）
        return CGSize(width: (w * 1000).rounded() / 1000, height: (h * 1000).rounded() / 1000)
    }

    /// 以 anchor（屏幕坐标）为不动点，把 frame 缩放到 newSize。
    public static func zoom(frame: CGRect, to newSize: CGSize, anchor: CGPoint) -> CGRect {
        let fx = frame.width > 0 ? (anchor.x - frame.minX) / frame.width : 0.5
        let fy = frame.height > 0 ? (anchor.y - frame.minY) / frame.height : 0.5
        let x = anchor.x - fx * newSize.width
        let y = anchor.y - fy * newSize.height
        return CGRect(x: x, y: y, width: newSize.width, height: newSize.height)
    }

    /// 滚轮缩放的下一档比例：小于 1 时按 10% 步进，大于 1 时按 25% 步进。限制在 [0.05, 10]。
    public static func nextZoom(_ current: Double, zoomIn: Bool) -> Double {
        let step = current < 1 || (current == 1 && !zoomIn) ? 0.1 : 0.25
        var next = zoomIn ? current + step : current - step
        next = (next * 100).rounded() / 100
        return min(10, max(0.05, next))
    }

    /// 角度规整到 [0, 360)。
    public static func normalize(degrees: Double) -> Double {
        var d = degrees.truncatingRemainder(dividingBy: 360)
        if d < 0 { d += 360 }
        return d
    }
}

public enum PinBackground: String, Codable, CaseIterable, Identifiable {
    case checkerboard, solid, transparent
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .checkerboard: return "棋盘格"
        case .solid: return "纯色"
        case .transparent: return "透明"
        }
    }
}

public enum PinEscapeAction: String, Codable, CaseIterable, Identifiable {
    case close, destroy, nothing
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .close: return "关闭（可从贴图历史恢复）"
        case .destroy: return "彻底销毁"
        case .nothing: return "无操作"
        }
    }
}

public struct PinSettings: Codable, Equatable {
    public var joinAllSpaces: Bool = true
    public var showShadow: Bool = true
    public var defaultOpacity: Double = 1
    public var background: PinBackground = .checkerboard
    public var solidBackground = RGBAColor(r: 255, g: 255, b: 255)
    public var escAction: PinEscapeAction = .close
    public var shiftEscAction: PinEscapeAction = .destroy
    public var doubleClickCloses: Bool = true
    public var thumbnailSize: Double = 64
    public var keyOverrides: [String: [KeyCombo]] = [:]
    /// 文本贴图的最大宽度（point）与字号。
    public var textMaxWidth: Double = 560
    public var textFontSize: Double = 15

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PinSettings()
        joinAllSpaces = c.value(.joinAllSpaces, default: d.joinAllSpaces)
        showShadow = c.value(.showShadow, default: d.showShadow)
        defaultOpacity = c.value(.defaultOpacity, default: d.defaultOpacity)
        background = c.value(.background, default: d.background)
        solidBackground = c.value(.solidBackground, default: d.solidBackground)
        escAction = c.value(.escAction, default: d.escAction)
        shiftEscAction = c.value(.shiftEscAction, default: d.shiftEscAction)
        doubleClickCloses = c.value(.doubleClickCloses, default: d.doubleClickCloses)
        thumbnailSize = c.value(.thumbnailSize, default: d.thumbnailSize)
        keyOverrides = c.value(.keyOverrides, default: d.keyOverrides)
        textMaxWidth = c.value(.textMaxWidth, default: d.textMaxWidth)
        textFontSize = c.value(.textFontSize, default: d.textFontSize)
    }

    private enum CodingKeys: String, CodingKey {
        case joinAllSpaces, showShadow, defaultOpacity, background, solidBackground, escAction, shiftEscAction
        case doubleClickCloses, thumbnailSize, keyOverrides, textMaxWidth, textFontSize
    }

    public var keymap: ModeKeymap<PinCommand> { .pin(keyOverrides) }
}
