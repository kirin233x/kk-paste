import AppKit
import KKCore

/// 屏幕触发角：光标在屏幕外侧角落停留一段时间后执行对应动作，离开角落后才能再次触发。
@MainActor
final class HotCornerMonitor {
    private var monitors: [Any] = []
    private var current: ScreenCorner?
    private var fired = false
    private var timer: Timer?
    /// 屏幕 frame 缓存：鼠标每移动一次都要判断，避免每次都查询 NSScreen.screens。
    private var screenFrames: [CGRect] = []
    private var screenObserver: NSObjectProtocol?
    var settings: AdvancedSettings
    let perform: (AppAction) -> Void

    init(settings: AdvancedSettings, perform: @escaping (AppAction) -> Void) {
        self.settings = settings
        self.perform = perform
    }

    func apply(_ s: AdvancedSettings) {
        settings = s
        let active = s.hotCornersEnabled && !s.hotCorners.isEmpty
        if active && monitors.isEmpty { start() }
        if !active && !monitors.isEmpty { stop() }
    }

    private func start() {
        screenFrames = NSScreen.screens.map(\.frame)
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screenFrames = NSScreen.screens.map(\.frame) }
        }
        let handler: (NSEvent) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseMoved() }
        }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: handler) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { e in handler(e); return e }) { monitors.append(m) }
    }

    private func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        timer?.invalidate()
        current = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
    }

    private func mouseMoved() {
        let corner = HotCornerDetector.corner(at: NSEvent.mouseLocation, screens: screenFrames)
        guard corner != current else { return }
        current = corner
        fired = false
        timer?.invalidate()
        timer = nil
        guard let corner, let action = settings.action(for: corner) else { return }
        // 按下鼠标拖动时不触发（例如拖动窗口到角落）
        guard NSEvent.pressedMouseButtons == 0 else { return }
        timer = Timer.scheduledTimer(withTimeInterval: settings.hotCornerDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.current == corner, !self.fired else { return }
                self.fired = true
                self.perform(action)
            }
        }
    }
}

/// 命令行工具安装：在 ~/.local/bin 或 /usr/local/bin 创建指向 App 内 kkpaste-cli 的软链接。
enum CLIInstaller {
    static var bundledCLI: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/kkpaste-cli")
    }

    static let userLink = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/kkpaste")
    static let systemLink = URL(fileURLWithPath: "/usr/local/bin/kkpaste")

    static func installedLink() -> URL? {
        [systemLink, userLink].first { url in
            (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) == bundledCLI.path
        }
    }

    /// 安装到用户目录（无需管理员权限）。
    static func installForUser() throws -> URL {
        guard FileManager.default.isExecutableFile(atPath: bundledCLI.path) else {
            throw NSError(domain: "kkpaste", code: 1, userInfo: [NSLocalizedDescriptionKey: "App 内找不到命令行工具：\(bundledCLI.path)"])
        }
        let fm = FileManager.default
        try fm.createDirectory(at: userLink.deletingLastPathComponent(), withIntermediateDirectories: true)
        if (try? fm.destinationOfSymbolicLink(atPath: userLink.path)) != nil || fm.fileExists(atPath: userLink.path) {
            try fm.removeItem(at: userLink)
        }
        try fm.createSymbolicLink(at: userLink, withDestinationURL: bundledCLI)
        return userLink
    }

    /// 安装到 /usr/local/bin（通过系统授权对话框获取管理员权限）。
    static func installSystemWide() throws -> URL {
        guard FileManager.default.isExecutableFile(atPath: bundledCLI.path) else {
            throw NSError(domain: "kkpaste", code: 1, userInfo: [NSLocalizedDescriptionKey: "App 内找不到命令行工具：\(bundledCLI.path)"])
        }
        func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let shell = "mkdir -p /usr/local/bin && ln -sf \(q(bundledCLI.path)) \(q(systemLink.path))"
        let script = "do shell script \"\(shell.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges"
        var error: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&error)
        if let error {
            let msg = error[NSAppleScript.errorMessage] as? String ?? "未知错误"
            throw NSError(domain: "kkpaste", code: 2, userInfo: [NSLocalizedDescriptionKey: "安装失败：\(msg)"])
        }
        return systemLink
    }

    static var userBinInPath: Bool {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        return path.split(separator: ":").contains { String($0) == userLink.deletingLastPathComponent().path }
    }
}
