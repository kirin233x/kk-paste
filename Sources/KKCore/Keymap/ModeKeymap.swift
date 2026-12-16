import Foundation

/// 截图模式内的命令。
public enum OverlayCommand: String, CaseIterable, Codable, Identifiable {
    case moveCursorLeft, moveCursorRight, moveCursorUp, moveCursorDown
    case expandLeft, expandRight, expandUp, expandDown
    case shrinkLeft, shrinkRight, shrinkUp, shrinkDown
    case moveLeft, moveRight, moveUp, moveDown
    case previousHistory, nextHistory
    case cycleDetectionMode
    case copyColor
    case confirm
    case copy
    case save
    case pin
    case undo, redo
    case escape
    case refresh
    case ocr
    case cycleAspectRatio

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .moveCursorLeft: return "光标左移 1 像素"
        case .moveCursorRight: return "光标右移 1 像素"
        case .moveCursorUp: return "光标上移 1 像素"
        case .moveCursorDown: return "光标下移 1 像素"
        case .expandLeft: return "选区左边扩展 1 像素"
        case .expandRight: return "选区右边扩展 1 像素"
        case .expandUp: return "选区上边扩展 1 像素"
        case .expandDown: return "选区下边扩展 1 像素"
        case .shrinkLeft: return "选区左边收缩 1 像素"
        case .shrinkRight: return "选区右边收缩 1 像素"
        case .shrinkUp: return "选区上边收缩 1 像素"
        case .shrinkDown: return "选区下边收缩 1 像素"
        case .moveLeft: return "选区左移 1 像素"
        case .moveRight: return "选区右移 1 像素"
        case .moveUp: return "选区上移 1 像素"
        case .moveDown: return "选区下移 1 像素"
        case .previousHistory: return "上一个历史截图"
        case .nextHistory: return "下一个历史截图"
        case .cycleDetectionMode: return "切换检测模式"
        case .copyColor: return "复制放大镜处颜色"
        case .confirm: return "确认并复制"
        case .copy: return "复制"
        case .save: return "保存"
        case .pin: return "贴到屏幕"
        case .undo: return "撤销"
        case .redo: return "重做"
        case .escape: return "撤销上一步 / 退出"
        case .refresh: return "刷新截图"
        case .ocr: return "识别文字"
        case .cycleAspectRatio: return "切换选区比例锁定"
        }
    }

    public var defaultCombos: [KeyCombo] {
        let left: UInt32 = 123, right: UInt32 = 124, down: UInt32 = 125, up: UInt32 = 126
        let a: UInt32 = 0, s: UInt32 = 1, d: UInt32 = 2, w: UInt32 = 13
        switch self {
        case .moveCursorLeft: return [KeyCombo(keyCode: left), KeyCombo(keyCode: a)]
        case .moveCursorRight: return [KeyCombo(keyCode: right), KeyCombo(keyCode: d)]
        case .moveCursorUp: return [KeyCombo(keyCode: up), KeyCombo(keyCode: w)]
        case .moveCursorDown: return [KeyCombo(keyCode: down), KeyCombo(keyCode: s)]
        case .expandLeft: return [KeyCombo(keyCode: left, modifiers: .shift)]
        case .expandRight: return [KeyCombo(keyCode: right, modifiers: .shift)]
        case .expandUp: return [KeyCombo(keyCode: up, modifiers: .shift)]
        case .expandDown: return [KeyCombo(keyCode: down, modifiers: .shift)]
        case .shrinkLeft: return [KeyCombo(keyCode: left, modifiers: .option)]
        case .shrinkRight: return [KeyCombo(keyCode: right, modifiers: .option)]
        case .shrinkUp: return [KeyCombo(keyCode: up, modifiers: .option)]
        case .shrinkDown: return [KeyCombo(keyCode: down, modifiers: .option)]
        case .moveLeft: return [KeyCombo(keyCode: left, modifiers: .command)]
        case .moveRight: return [KeyCombo(keyCode: right, modifiers: .command)]
        case .moveUp: return [KeyCombo(keyCode: up, modifiers: .command)]
        case .moveDown: return [KeyCombo(keyCode: down, modifiers: .command)]
        case .previousHistory: return [KeyCombo(keyCode: 43)]
        case .nextHistory: return [KeyCombo(keyCode: 47)]
        case .cycleDetectionMode: return [KeyCombo(keyCode: KeyCodes.tab)]
        case .copyColor: return [KeyCombo(keyCode: 8)]
        case .confirm: return [KeyCombo(keyCode: KeyCodes.space), KeyCombo(keyCode: KeyCodes.returnKey), KeyCombo(keyCode: 76)]
        case .copy: return [KeyCombo(keyCode: 8, modifiers: .command)]
        case .save: return [KeyCombo(keyCode: 1, modifiers: .command)]
        case .pin: return [KeyCombo(keyCode: KeyCodes.f3)]
        case .undo: return [KeyCombo(keyCode: 6, modifiers: .command)]
        case .redo: return [KeyCombo(keyCode: 6, modifiers: [.shift, .command])]
        case .escape: return [KeyCombo(keyCode: KeyCodes.escape)]
        case .refresh: return [KeyCombo(keyCode: KeyCodes.f5)]
        case .ocr: return [KeyCombo(keyCode: 31, modifiers: .command)]
        case .cycleAspectRatio: return [KeyCombo(keyCode: 15)]
        }
    }
}

/// 贴图窗口内的命令。
public enum PinCommand: String, CaseIterable, Codable, Identifiable {
    case rotateLeft, rotateRight, rotateLeftFine, rotateRightFine
    case flipHorizontal, flipVertical
    case annotate
    case togglePassthrough
    case copy, save
    case close, destroy
    case selectAll
    case zoomIn, zoomOut, resetZoom
    case toggleThumbnail

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .rotateLeft: return "逆时针旋转 90°"
        case .rotateRight: return "顺时针旋转 90°"
        case .rotateLeftFine: return "逆时针旋转 1°"
        case .rotateRightFine: return "顺时针旋转 1°"
        case .flipHorizontal: return "水平翻转"
        case .flipVertical: return "垂直翻转"
        case .annotate: return "进入标注模式"
        case .togglePassthrough: return "开启鼠标穿透"
        case .copy: return "复制"
        case .save: return "保存"
        case .close: return "关闭贴图"
        case .destroy: return "彻底销毁贴图"
        case .selectAll: return "选中所有贴图"
        case .zoomIn: return "放大"
        case .zoomOut: return "缩小"
        case .resetZoom: return "恢复 100%"
        case .toggleThumbnail: return "缩略图模式"
        }
    }

    public var defaultCombos: [KeyCombo] {
        switch self {
        case .rotateLeft: return [KeyCombo(keyCode: 18)]
        case .rotateRight: return [KeyCombo(keyCode: 19)]
        case .rotateLeftFine: return [KeyCombo(keyCode: 18, modifiers: .shift)]
        case .rotateRightFine: return [KeyCombo(keyCode: 19, modifiers: .shift)]
        case .flipHorizontal: return [KeyCombo(keyCode: 20)]
        case .flipVertical: return [KeyCombo(keyCode: 21)]
        case .annotate: return [KeyCombo(keyCode: KeyCodes.space)]
        case .togglePassthrough: return [KeyCombo(keyCode: 7)]
        case .copy: return [KeyCombo(keyCode: 8, modifiers: .command)]
        case .save: return [KeyCombo(keyCode: 1, modifiers: .command)]
        case .close: return [KeyCombo(keyCode: KeyCodes.escape)]
        case .destroy: return [KeyCombo(keyCode: KeyCodes.escape, modifiers: .shift)]
        case .selectAll: return [KeyCombo(keyCode: 0, modifiers: .command)]
        case .zoomIn: return [KeyCombo(keyCode: 24, modifiers: .command)]
        case .zoomOut: return [KeyCombo(keyCode: 27, modifiers: .command)]
        case .resetZoom: return [KeyCombo(keyCode: 29, modifiers: .command)]
        case .toggleThumbnail: return [KeyCombo(keyCode: 17)]
        }
    }
}

/// 模式内快捷键表：保存与默认值不同的覆盖项。
public struct ModeKeymap<Command: RawRepresentable & CaseIterable & Hashable>: Equatable where Command.RawValue == String {
    public var overrides: [String: [KeyCombo]]
    private let defaults: (Command) -> [KeyCombo]

    public init(overrides: [String: [KeyCombo]] = [:], defaults: @escaping (Command) -> [KeyCombo]) {
        self.overrides = overrides
        self.defaults = defaults
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.overrides == rhs.overrides }

    public func combos(for command: Command) -> [KeyCombo] {
        overrides[command.rawValue] ?? defaults(command)
    }

    /// 查找按键对应的命令。
    public func command(for combo: KeyCombo) -> Command? {
        for c in Command.allCases where combos(for: c).contains(combo) {
            return c
        }
        return nil
    }

    public func conflicts() -> [KeyCombo: [Command]] {
        var map: [KeyCombo: [Command]] = [:]
        for c in Command.allCases {
            for combo in combos(for: c) { map[combo, default: []].append(c) }
        }
        return map.filter { $0.value.count > 1 }
    }
}

extension ModeKeymap where Command == OverlayCommand {
    public static func overlay(_ overrides: [String: [KeyCombo]] = [:]) -> Self {
        ModeKeymap(overrides: overrides, defaults: { $0.defaultCombos })
    }
}

extension ModeKeymap where Command == PinCommand {
    public static func pin(_ overrides: [String: [KeyCombo]] = [:]) -> Self {
        ModeKeymap(overrides: overrides, defaults: { $0.defaultCombos })
    }
}
