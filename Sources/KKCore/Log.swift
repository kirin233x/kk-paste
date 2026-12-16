import os

/// 统一的日志入口。subsystem 固定为 Bundle ID，可在「控制台」App 中按 subsystem 过滤。
public enum Log {
    public static let subsystem = "com.kk.snappin"

    public static let app = Logger(subsystem: subsystem, category: "app")
    public static let hotkey = Logger(subsystem: subsystem, category: "hotkey")
    public static let settings = Logger(subsystem: subsystem, category: "settings")
    public static let permissions = Logger(subsystem: subsystem, category: "permissions")
}
