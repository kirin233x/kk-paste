import Foundation

/// 快捷键冲突检测（纯逻辑）。
public enum ConflictDetector {
    /// 返回被多个动作同时使用的组合。
    public static func duplicates(in bindings: [AppAction: KeyCombo]) -> [KeyCombo: [AppAction]] {
        var byCombo: [KeyCombo: [AppAction]] = [:]
        for (action, combo) in bindings {
            byCombo[combo, default: []].append(action)
        }
        return byCombo
            .filter { $0.value.count > 1 }
            .mapValues { sortedByDeclaration($0) }
    }

    /// 已经使用了 combo 的其他动作（不含 excluding 本身），按声明顺序排序。
    public static func actions(using combo: KeyCombo,
                               in bindings: [AppAction: KeyCombo],
                               excluding: AppAction? = nil) -> [AppAction] {
        let hits = bindings.compactMap { action, c in (c == combo && action != excluding) ? action : nil }
        return sortedByDeclaration(hits)
    }

    /// 已知的系统快捷键，绑定前提示用户。返回占用者名称，未知返回 nil。
    public static func systemReservation(for combo: KeyCombo) -> String? {
        reserved[combo]
    }

    private static let reserved: [KeyCombo: String] = [
        KeyCombo(keyCode: KeyCodes.space, modifiers: .command): "聚焦搜索（Spotlight）",
        KeyCombo(keyCode: KeyCodes.space, modifiers: .control): "切换输入法",
        KeyCombo(keyCode: KeyCodes.space, modifiers: [.control, .option]): "切换输入法",
        KeyCombo(keyCode: KeyCodes.tab, modifiers: .command): "切换应用",
        KeyCombo(keyCode: 20, modifiers: [.shift, .command]): "系统截图（全屏）",
        KeyCombo(keyCode: 21, modifiers: [.shift, .command]): "系统截图（区域）",
        KeyCombo(keyCode: 23, modifiers: [.shift, .command]): "系统截图工具",
        KeyCombo(keyCode: 12, modifiers: [.control, .command]): "锁定屏幕",
        KeyCombo(keyCode: KeyCodes.escape, modifiers: [.option, .command]): "强制退出",
        KeyCombo(keyCode: 12, modifiers: .command): "退出应用",
        KeyCombo(keyCode: 4, modifiers: .command): "隐藏应用",
    ]

    private static func sortedByDeclaration(_ actions: [AppAction]) -> [AppAction] {
        let order = Dictionary(uniqueKeysWithValues: AppAction.allCases.enumerated().map { ($1, $0) })
        return actions.sorted { order[$0]! < order[$1]! }
    }
}
