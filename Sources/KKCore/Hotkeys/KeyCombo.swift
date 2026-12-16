import Foundation

/// 修饰键。与 AppKit / Carbon 的转换放在 App 层，KKCore 不依赖 AppKit。
public struct KeyModifiers: OptionSet, Codable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let control = KeyModifiers(rawValue: 1 << 0)
    public static let option = KeyModifiers(rawValue: 1 << 1)
    public static let shift = KeyModifiers(rawValue: 1 << 2)
    public static let command = KeyModifiers(rawValue: 1 << 3)

    /// 按 macOS 惯例的顺序 ⌃⌥⇧⌘ 输出符号。
    public var symbols: String {
        var s = ""
        if contains(.control) { s += "⌃" }
        if contains(.option) { s += "⌥" }
        if contains(.shift) { s += "⇧" }
        if contains(.command) { s += "⌘" }
        return s
    }
}

/// 一个快捷键组合：虚拟键码（与 Carbon kVK_* 一致）+ 修饰键。
public struct KeyCombo: Codable, Hashable {
    public var keyCode: UInt32
    public var modifiers: KeyModifiers

    public init(keyCode: UInt32, modifiers: KeyModifiers = []) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public var keyName: String { KeyCodes.name(for: keyCode) }

    /// 如「⌥⇧⌘1」「F1」。
    public var displayString: String { modifiers.symbols + keyName }

    public var isFunctionKey: Bool { KeyCodes.functionKeys.contains(keyCode) }

    /// 全局快捷键至少要有一个修饰键；F 键例外（可以单独使用）。
    public var isValidGlobalHotkey: Bool { !modifiers.isEmpty || isFunctionKey }
}

/// macOS 虚拟键码（ANSI 布局），数值与 Carbon HIToolbox 的 kVK_* 常量相同。
public enum KeyCodes {
    public static let returnKey: UInt32 = 36
    public static let tab: UInt32 = 48
    public static let space: UInt32 = 49
    public static let delete: UInt32 = 51
    public static let escape: UInt32 = 53
    public static let forwardDelete: UInt32 = 117

    public static let f1: UInt32 = 122
    public static let f2: UInt32 = 120
    public static let f3: UInt32 = 99
    public static let f4: UInt32 = 118
    public static let f5: UInt32 = 96

    public static let digit1: UInt32 = 18
    public static let digit2: UInt32 = 19
    public static let digit3: UInt32 = 20

    public static let functionKeyNumbers: [UInt32: Int] = [
        122: 1, 120: 2, 99: 3, 118: 4, 96: 5, 97: 6, 98: 7, 100: 8, 101: 9, 109: 10,
        103: 11, 111: 12, 105: 13, 107: 14, 113: 15, 106: 16, 64: 17, 79: 18, 80: 19, 90: 20,
    ]

    public static var functionKeys: Set<UInt32> { Set(functionKeyNumbers.keys) }

    private static let names: [UInt32: String] = [
        0: "A", 11: "B", 8: "C", 2: "D", 14: "E", 3: "F", 5: "G", 4: "H", 34: "I", 38: "J",
        40: "K", 37: "L", 46: "M", 45: "N", 31: "O", 35: "P", 12: "Q", 15: "R", 1: "S", 17: "T",
        32: "U", 9: "V", 13: "W", 7: "X", 16: "Y", 6: "Z",
        29: "0", 18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9",
        27: "-", 24: "=", 33: "[", 30: "]", 42: "\\", 41: ";", 39: "'", 43: ",", 47: ".", 44: "/", 50: "`",
        36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "⎋", 117: "⌦",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
    ]

    public static func name(for keyCode: UInt32) -> String {
        if let n = functionKeyNumbers[keyCode] { return "F\(n)" }
        return names[keyCode] ?? "Key\(keyCode)"
    }
}
