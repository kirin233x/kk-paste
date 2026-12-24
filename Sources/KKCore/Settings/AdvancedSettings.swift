import CoreGraphics
import Foundation

public enum ScreenCorner: String, Codable, CaseIterable, Identifiable {
    case topLeft, topRight, bottomLeft, bottomRight
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .topLeft: return "左上角"
        case .topRight: return "右上角"
        case .bottomLeft: return "左下角"
        case .bottomRight: return "右下角"
        }
    }
}

/// 菜单栏图标左键单击的行为。
public enum StatusClickBehavior: String, Codable, CaseIterable, Identifiable {
    case showMenu, performAction
    public var id: String { rawValue }
}

public struct AdvancedSettings: Codable, Equatable {
    public var hotCornersEnabled = false
    /// key 为 ScreenCorner.rawValue，value 为 AppAction.rawValue。
    public var hotCorners: [String: String] = [:]
    /// 光标在角落停留多久后触发（秒）。
    public var hotCornerDelay: Double = 0.35
    /// 前台为这些应用（Bundle ID）时暂停全局快捷键，按键交给该应用。
    public var ignoredBundleIDs: [String] = []
    public var statusLeftClick: StatusClickBehavior = .showMenu
    /// statusLeftClick 为 performAction 时执行的动作（AppAction.rawValue）。
    public var statusLeftClickAction: String = AppAction.captureScreen.rawValue
    /// 菜单栏菜单的图标使用彩色（按分区着色）；关闭则为系统单色图标。
    public var coloredMenuIcons = true

    public init() {}

    public func action(for corner: ScreenCorner) -> AppAction? {
        hotCorners[corner.rawValue].flatMap(AppAction.init(rawValue:))
    }

    public var leftClickAction: AppAction? {
        statusLeftClick == .performAction ? AppAction(rawValue: statusLeftClickAction) : nil
    }

    private enum CodingKeys: String, CodingKey {
        case hotCornersEnabled, hotCorners, hotCornerDelay, ignoredBundleIDs, statusLeftClick, statusLeftClickAction
        case coloredMenuIcons
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AdvancedSettings()
        hotCornersEnabled = c.value(.hotCornersEnabled, default: d.hotCornersEnabled)
        hotCorners = c.value(.hotCorners, default: d.hotCorners)
        hotCornerDelay = min(max(c.value(.hotCornerDelay, default: d.hotCornerDelay), 0), 3)
        ignoredBundleIDs = c.value(.ignoredBundleIDs, default: d.ignoredBundleIDs)
        statusLeftClick = c.value(.statusLeftClick, default: d.statusLeftClick)
        statusLeftClickAction = c.value(.statusLeftClickAction, default: d.statusLeftClickAction)
        coloredMenuIcons = c.value(.coloredMenuIcons, default: d.coloredMenuIcons)
    }
}

public enum HotCornerDetector {
    /// 光标（AppKit 全局坐标）位于哪块屏幕的哪个角；tolerance 为距角点的最大距离（point）。
    /// 只认屏幕的外侧角：相邻屏幕之间的拼接角不算（避免光标跨屏时误触）。
    public static func corner(at p: CGPoint, screens: [CGRect], tolerance: CGFloat = 2) -> ScreenCorner? {
        for s in screens where s.insetBy(dx: -0.5, dy: -0.5).contains(p) {
            let left = p.x - s.minX <= tolerance, right = s.maxX - p.x <= tolerance + 1
            let bottom = p.y - s.minY <= tolerance, top = s.maxY - p.y <= tolerance + 1
            var c: ScreenCorner?
            if top && left { c = .topLeft }
            else if top && right { c = .topRight }
            else if bottom && left { c = .bottomLeft }
            else if bottom && right { c = .bottomRight }
            guard let corner = c else { return nil }
            // 角点外侧若有其他屏幕，说明是拼接处
            let probe: CGPoint
            switch corner {
            case .topLeft: probe = CGPoint(x: s.minX - 2, y: s.maxY - 1)
            case .topRight: probe = CGPoint(x: s.maxX + 2, y: s.maxY - 1)
            case .bottomLeft: probe = CGPoint(x: s.minX - 2, y: s.minY + 1)
            case .bottomRight: probe = CGPoint(x: s.maxX + 2, y: s.minY + 1)
            }
            let probeV: CGPoint
            switch corner {
            case .topLeft, .topRight: probeV = CGPoint(x: p.x, y: s.maxY + 2)
            case .bottomLeft, .bottomRight: probeV = CGPoint(x: p.x, y: s.minY - 2)
            }
            if screens.contains(where: { $0 != s && ($0.contains(probe) || $0.contains(probeV)) }) { return nil }
            return corner
        }
        return nil
    }
}
