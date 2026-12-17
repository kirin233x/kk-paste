import Foundation

/// 命令行工具与 App 之间的 IPC 协议：Unix domain socket，每个方向一行 JSON。
public enum IPCPaths {
    public static var socketURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/kkpaste/ipc.sock")
    }
}

public enum InputSource: Codable, Equatable {
    case clipboard
    case file(String)
}

public enum SnipMode: Codable, Equatable {
    case interactive
    case fullScreen
    /// 显示器本地坐标（point，左上原点）。
    case region(x: Double, y: Double, width: Double, height: Double)
}

public struct SnipOptions: Codable, Equatable {
    public var mode: SnipMode = .interactive
    /// 显示器序号（从 1 开始，按系统屏幕顺序）；nil 表示鼠标所在屏幕。
    public var display: Int?
    public var delay: Double = 0
    /// 保存路径（绝对路径），格式由扩展名决定。
    public var output: String?
    public var clipboard = false
    public var pin = false
    /// 交互模式下等待截图完成后再返回。
    public var block = false
    public init() {}
}

public enum RecordVerb: String, Codable, CaseIterable {
    case start, stop, pause, toggle
}

public enum CLICommand: Codable, Equatable {
    case ping
    case snip(SnipOptions)
    case pin(InputSource)
    case ocr(InputSource)
    case barcode(InputSource)
    case record(RecordVerb, fullScreen: Bool)
    case action(String)
    case listActions
}

public struct IPCResponse: Codable, Equatable {
    public var ok: Bool
    /// 给人看的结果或错误说明。
    public var message: String
    /// 机器可读的结果（OCR 文本、文件路径等），CLI 优先输出它。
    public var output: String?

    public init(ok: Bool, message: String, output: String? = nil) {
        self.ok = ok
        self.message = message
        self.output = output
    }

    public static func success(_ message: String, output: String? = nil) -> IPCResponse {
        IPCResponse(ok: true, message: message, output: output)
    }

    public static func failure(_ message: String) -> IPCResponse {
        IPCResponse(ok: false, message: message)
    }
}

public struct CLIError: Error, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
}

/// 命令行参数解析（纯逻辑）。路径参数按 cwd 转为绝对路径。
public enum CLIParser {
    public static let usage = """
    用法：kkpaste <命令> [选项]

    命令：
      snip [选项]                 截图
          --full                  截取整个屏幕（不显示截图界面）
          --region x,y,w,h        截取指定区域（显示器内的 point 坐标，不显示截图界面）
          --display N             显示器序号（从 1 开始），默认鼠标所在屏幕
          --delay 秒              延时
          -o, --output 文件       保存到文件（格式由扩展名决定：png/jpg/tiff/heic/gif/webp）
          --clipboard             复制到剪贴板（未指定 -o / --pin 时默认复制）
          --pin                   截图后贴到屏幕上
          --block                 交互截图时等待完成后再返回
      pin <文件> | --clipboard     贴图
      ocr <文件> | --clipboard     识别图片中的文字并输出
      barcode-decode <文件> | --clipboard
                                  识别二维码 / 条码并输出内容
      record start|stop|pause|toggle [--full]
                                  录屏（start 默认选择区域，--full 录制整个屏幕）
      action <动作名>              执行任意动作（见 list-actions）
      list-actions                列出所有动作
      ping                        检查 kkpaste 是否在运行
      help                        显示帮助
    """

    public static func parse(_ args: [String], cwd: String) throws -> CLICommand {
        guard let cmd = args.first else { throw CLIError(usage) }
        var rest = Array(args.dropFirst())
        func abs(_ p: String) -> String {
            let expanded = (p as NSString).expandingTildeInPath
            if expanded.hasPrefix("/") { return (expanded as NSString).standardizingPath }
            return ((cwd as NSString).appendingPathComponent(expanded) as NSString).standardizingPath
        }
        func source() throws -> InputSource {
            if rest == ["--clipboard"] { return .clipboard }
            guard rest.count == 1, !rest[0].hasPrefix("-") else {
                throw CLIError("\(cmd) 需要一个文件路径，或 --clipboard")
            }
            return .file(abs(rest[0]))
        }
        switch cmd {
        case "help", "-h", "--help":
            throw CLIError(usage)
        case "ping":
            return .ping
        case "list-actions":
            return .listActions
        case "action":
            guard rest.count == 1 else { throw CLIError("用法：kkpaste action <动作名>") }
            return .action(rest[0])
        case "pin":
            return .pin(try source())
        case "ocr":
            return .ocr(try source())
        case "barcode-decode", "barcode":
            return .barcode(try source())
        case "record":
            guard let verbText = rest.first, let verb = RecordVerb(rawValue: verbText) else {
                throw CLIError("用法：kkpaste record start|stop|pause|toggle [--full]")
            }
            rest.removeFirst()
            var full = false
            for a in rest {
                guard a == "--full" else { throw CLIError("未知选项：\(a)") }
                full = true
            }
            return .record(verb, fullScreen: full)
        case "snip":
            var o = SnipOptions()
            var i = 0
            func value(_ name: String) throws -> String {
                i += 1
                guard i < rest.count else { throw CLIError("\(name) 需要一个值") }
                return rest[i]
            }
            while i < rest.count {
                let a = rest[i]
                switch a {
                case "--full":
                    o.mode = .fullScreen
                case "--region":
                    let parts = try value(a).split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
                    guard parts.count == 4, let x = parts[0], let y = parts[1], let w = parts[2], let h = parts[3],
                          w > 0, h > 0 else {
                        throw CLIError("--region 格式应为 x,y,w,h（宽高大于 0）")
                    }
                    o.mode = .region(x: x, y: y, width: w, height: h)
                case "--display":
                    guard let n = Int(try value(a)), n >= 1 else { throw CLIError("--display 需要从 1 开始的整数") }
                    o.display = n
                case "--delay":
                    guard let d = Double(try value(a)), d >= 0, d <= 60 else { throw CLIError("--delay 需要 0–60 之间的秒数") }
                    o.delay = d
                case "-o", "--output":
                    o.output = abs(try value(a))
                case "--clipboard":
                    o.clipboard = true
                case "--pin":
                    o.pin = true
                case "--block":
                    o.block = true
                default:
                    throw CLIError("未知选项：\(a)")
                }
                i += 1
            }
            if o.output == nil && !o.pin { o.clipboard = true }
            return .snip(o)
        default:
            throw CLIError("未知命令：\(cmd)\n\n\(usage)")
        }
    }
}
