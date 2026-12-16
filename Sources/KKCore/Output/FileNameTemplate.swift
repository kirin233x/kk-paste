import Foundation

/// 文件名模板。变量：
/// {yyyy} {yy} {MM} {dd} {HH} {mm} {ss} {SSS}：日期时间
/// {app}：前台应用名
/// {counter} / {counter:N}：自增计数（N 为补零位数）
/// {w} {h}：图像宽高（像素）
/// 未知变量原样保留；结果中的非法字符（/ : 以及控制字符）替换为 "-"。
public struct FileNameTemplate: Equatable {
    public var pattern: String

    public static let defaultPattern = "kkpaste_{yyyy}{MM}{dd}_{HH}{mm}{ss}"

    public init(_ pattern: String = FileNameTemplate.defaultPattern) {
        self.pattern = pattern
    }

    public struct Context {
        public var date: Date
        public var appName: String
        public var counter: Int
        public var width: Int
        public var height: Int
        public var timeZone: TimeZone

        public init(date: Date = Date(), appName: String = "", counter: Int = 1, width: Int = 0, height: Int = 0,
                    timeZone: TimeZone = .current) {
            self.date = date
            self.appName = appName
            self.counter = counter
            self.width = width
            self.height = height
            self.timeZone = timeZone
        }
    }

    /// 生成不含扩展名的文件名。
    public func render(_ ctx: Context) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = ctx.timeZone
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: ctx.date)
        func pad(_ v: Int?, _ n: Int) -> String {
            let s = String(v ?? 0)
            return s.count >= n ? s : String(repeating: "0", count: n - s.count) + s
        }
        var out = ""
        var i = pattern.startIndex
        while i < pattern.endIndex {
            let ch = pattern[i]
            if ch == "{", let close = pattern[i...].firstIndex(of: "}") {
                let token = String(pattern[pattern.index(after: i)..<close])
                let value: String?
                switch token {
                case "yyyy": value = pad(c.year, 4)
                case "yy": value = pad((c.year ?? 0) % 100, 2)
                case "MM": value = pad(c.month, 2)
                case "dd": value = pad(c.day, 2)
                case "HH": value = pad(c.hour, 2)
                case "mm": value = pad(c.minute, 2)
                case "ss": value = pad(c.second, 2)
                case "SSS":
                    let ms = Int64((ctx.date.timeIntervalSince1970 * 1000).rounded())
                    value = pad(Int(((ms % 1000) + 1000) % 1000), 3)
                case "app": value = ctx.appName.isEmpty ? "Unknown" : ctx.appName
                case "w": value = String(ctx.width)
                case "h": value = String(ctx.height)
                case "counter": value = String(ctx.counter)
                default:
                    if token.hasPrefix("counter:"), let n = Int(token.dropFirst("counter:".count)), n > 0, n <= 10 {
                        value = pad(ctx.counter, n)
                    } else {
                        value = nil
                    }
                }
                if let value {
                    out += value
                } else {
                    out += "{\(token)}"
                }
                i = pattern.index(after: close)
            } else {
                out.append(ch)
                i = pattern.index(after: i)
            }
        }
        return Self.sanitize(out)
    }

    /// 模板中是否用到计数器。
    public var usesCounter: Bool { pattern.contains("{counter") }

    public static func sanitize(_ name: String) -> String {
        var s = String(name.map { ch -> Character in
            if ch == "/" || ch == ":" || ch.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
                return "-"
            }
            return ch
        })
        s = s.trimmingCharacters(in: .whitespaces)
        while s.hasPrefix(".") { s.removeFirst() }
        if s.isEmpty { s = "kkpaste" }
        if s.count > 200 { s = String(s.prefix(200)) }
        return s
    }

    /// 生成在目录中不重复的文件 URL（重名时追加 " 2"、" 3"…）。
    public func uniqueURL(in directory: URL, ext: String, context: Context,
                          exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        let base = render(context)
        var url = directory.appendingPathComponent(base).appendingPathExtension(ext)
        var n = 2
        while exists(url) {
            url = directory.appendingPathComponent("\(base) \(n)").appendingPathExtension(ext)
            n += 1
        }
        return url
    }
}
