import AppKit
import ApplicationServices
import KKCore

/// 窗口信息（CG 全局坐标，前→后排序）。
struct WindowSnapshot {
    let windowID: CGWindowID
    let pid: pid_t
    let frame: CGRect      // CG 全局 point
    let layer: Int
    let ownerName: String
    let title: String
}

enum WindowList {
    /// 当前屏幕上的窗口，按从前到后排序（CGWindowListCopyWindowInfo 只用来取元数据，不截图）。
    static func onScreenWindows(excludingPID: pid_t = ProcessInfo.processInfo.processIdentifier) -> [WindowSnapshot] {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        var result: [WindowSnapshot] = []
        // 主屏高度用于判断“铺满整块屏幕”的窗口（CG 坐标与 NSScreen 尺寸一致）
        let screenSizes = NSScreen.screens.map(\.frame.size)
        for w in info {
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != excludingPID,
                  let boundsDict = w[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  let id = w[kCGWindowNumber as String] as? CGWindowID else { continue }
            let alpha = w[kCGWindowAlpha as String] as? Double ?? 1
            let layer = w[kCGWindowLayer as String] as? Int ?? 0
            guard alpha > 0.01, bounds.width >= 8, bounds.height >= 8 else { continue }
            // 跳过屏保 / 系统遮罩等超高层级窗口
            guard layer < Int(CGWindowLevelForKey(.screenSaverWindow)) else { continue }
            let owner = w[kCGWindowOwnerName as String] as? String ?? ""
            // 系统的透明覆盖层：看不见，但会挡住真正的窗口
            if ignoredOwners.contains(owner) { continue }
            if layer != 0 {
                // 非普通层级且铺满整块屏幕的窗口（通知中心、台前调度、各种遮罩）几乎都是透明层
                let coversScreen = screenSizes.contains { bounds.width >= $0.width * 0.95 && bounds.height >= $0.height * 0.9 }
                if coversScreen { continue }
            }
            // 未命名、无标题、并且极窄的辅助窗口（例如窗口边缘的缩放热区）
            if layer == 0 && (bounds.width < 24 || bounds.height < 24) { continue }
            result.append(WindowSnapshot(windowID: id, pid: pid, frame: bounds, layer: layer,
                                         ownerName: owner,
                                         title: w[kCGWindowName as String] as? String ?? ""))
        }
        return result
    }

    private static let ignoredOwners: Set<String> = [
        "Window Server", "WindowManager", "Spotlight", "TextInputMenuAgent", "TextInputSwitcher",
        "Notification Center", "通知中心", "universalAccessAuthWarn", "screencaptureui", "AutoFill",
    ]

    static func window(at cgPoint: CGPoint, in windows: [WindowSnapshot]) -> WindowSnapshot? {
        windows.first { $0.frame.contains(cgPoint) }
    }

    /// 前台应用最前面的普通窗口。
    static func frontmostAppWindow() -> WindowSnapshot? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        return onScreenWindows().first { $0.pid == pid && $0.layer == 0 }
    }
}

/// AX 元素检测：先用窗口列表找到光标下的窗口及其 pid，再在该应用内做 hit-test，
/// 避免系统级 hit-test 命中我们自己的 overlay。
final class ElementDetector {
    private let queue = DispatchQueue(label: "com.kk.snappin.ax", qos: .userInteractive)
    private var generation = 0
    private let lock = NSLock()

    /// 异步 hit-test，完成后在主线程回调元素及其祖先的 frame（CG 全局），最深的在前。
    func hitTest(cgPoint: CGPoint, pid: pid_t, completion: @escaping @MainActor ([CGRect]) -> Void) {
        lock.lock()
        generation += 1
        let gen = generation
        lock.unlock()
        queue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let current = self.generation
            self.lock.unlock()
            guard gen == current else { return }
            let frames = Self.elementChain(at: cgPoint, pid: pid)
            DispatchQueue.main.async {
                self.lock.lock()
                let stillCurrent = gen == self.generation
                self.lock.unlock()
                guard stillCurrent else { return }
                MainActor.assumeIsolated { completion(frames) }
            }
        }
    }

    static func elementChain(at p: CGPoint, pid: pid_t) -> [CGRect] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(p.x), Float(p.y), &element) == .success,
              var current = element else { return [] }
        var frames: [CGRect] = []
        for _ in 0..<32 {
            if let f = frame(of: current), f.width >= 2, f.height >= 2, !frames.contains(f) {
                frames.append(f)
            }
            var parent: CFTypeRef?
            guard AXUIElementCopyAttributeValue(current, kAXParentAttribute as CFString, &parent) == .success,
                  let parentRef = parent, CFGetTypeID(parentRef) == AXUIElementGetTypeID() else { break }
            let parentElement = parentRef as! AXUIElement
            var role: CFTypeRef?
            AXUIElementCopyAttributeValue(parentElement, kAXRoleAttribute as CFString, &role)
            if (role as? String) == (kAXApplicationRole as String) { break }
            current = parentElement
        }
        return frames
    }

    static func frame(of element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posRef, let sizeRef,
              CFGetTypeID(posRef) == AXValueGetTypeID(), CFGetTypeID(sizeRef) == AXValueGetTypeID() else { return nil }
        var pos = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(posRef as! AXValue, .cgPoint, &pos)
        AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)
        return CGRect(origin: pos, size: size)
    }
}

/// 截图会话中的检测控制：窗口 / 元素 / 关闭三种模式，Tab 切换，滚轮在父子元素间切换。
@MainActor
final class DetectionController {
    private weak var session: CaptureSession?
    private(set) var mode: DetectionMode
    private let windows: [WindowSnapshot]
    private let elements = ElementDetector()
    private var elementChain: [CGRect] = []
    private var chainIndex = 0
    private var lastElementPoint: CGPoint?
    private var accessibilityWarned = false

    init(session: CaptureSession, mode: DetectionMode) {
        self.session = session
        self.mode = mode
        windows = WindowList.onScreenWindows()
    }

    func attach() {
        guard let session else { return }
        session.detector = { [weak self] display, point in self?.detect(display: display, point: point) }
        session.scrollHandler = { [weak self] event in self?.scroll(event) }
    }

    func cycleMode() {
        mode = mode.next
        if mode == .elements && !AXIsProcessTrusted() {
            session?.showHint("元素检测需要辅助功能权限（当前按窗口检测）")
        } else {
            session?.showHint(mode.title)
        }
        elementChain = []
        lastElementPoint = nil
        session?.updateDetection()
        session?.refreshAll()
    }

    private func detect(display: Int, point: CGPoint) -> CGRect? {
        guard let session, let frozen = session.displays[safe: display] else { return nil }
        let info = frozen.info
        let global = session.space.appKitPoint(fromLocal: point, in: info)
        let cg = session.space.cgPoint(fromAppKit: global)
        switch mode {
        case .off:
            return nil
        case .windows:
            guard let w = WindowList.window(at: cg, in: windows) else { return nil }
            return clamp(w.frame, display: info)
        case .elements:
            guard AXIsProcessTrusted() else {
                if let w = WindowList.window(at: cg, in: windows) { return clamp(w.frame, display: info) }
                return nil
            }
            guard let w = WindowList.window(at: cg, in: windows) else { return nil }
            if let last = lastElementPoint, hypot(last.x - cg.x, last.y - cg.y) < 1, !elementChain.isEmpty {
                return clamp(elementChain[chainIndex], display: info)
            }
            lastElementPoint = cg
            elements.hitTest(cgPoint: cg, pid: w.pid) { [weak self] frames in
                guard let self, let session = self.session, session.phase == .choosing else { return }
                self.elementChain = frames.isEmpty ? [w.frame] : frames
                self.chainIndex = 0
                session.setDetectedRect(self.clamp(self.elementChain[0], display: info))
            }
            // 结果返回前先沿用上一次的高亮（或窗口）
            if !elementChain.isEmpty { return clamp(elementChain[chainIndex], display: info) }
            return clamp(w.frame, display: info)
        }
    }

    private func clamp(_ cgRect: CGRect, display info: DisplayInfo) -> CGRect? {
        guard let session else { return nil }
        let local = session.space.localRect(fromCG: cgRect, in: info)
        let clipped = local.intersection(CGRect(origin: .zero, size: info.frame.size))
        return clipped.isNull || clipped.width < 2 || clipped.height < 2 ? nil : clipped
    }

    /// 滚轮：向上（远离）切到父元素，向下切回子元素。
    private func scroll(_ event: NSEvent) {
        guard mode == .elements, let session, session.phase == .choosing, elementChain.count > 1,
              let cursor = session.cursorLocation, let info = session.displays[safe: cursor.display]?.info else { return }
        let dy = event.scrollingDeltaY
        guard abs(dy) > 0.5 else { return }
        if dy > 0 {
            chainIndex = min(chainIndex + 1, elementChain.count - 1)
        } else {
            chainIndex = max(chainIndex - 1, 0)
        }
        session.setDetectedRect(clamp(elementChain[chainIndex], display: info))
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
