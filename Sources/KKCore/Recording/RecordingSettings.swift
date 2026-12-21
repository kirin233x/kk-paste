import Foundation

public enum VideoCodec: String, Codable, CaseIterable, Identifiable {
    case h264, hevc
    public var id: String { rawValue }
    public var title: String { self == .h264 ? "H.264（兼容性好）" : "HEVC / H.265（体积小）" }
}

public struct RecordingSettings: Codable, Equatable {
    public var fps: Int = 30
    public var codec: VideoCodec = .h264
    public var captureSystemAudio = false
    public var captureMicrophone = false
    public var showsCursor = true
    public var camera = false
    public var cameraCorner = 1
    public var cameraShape = 0
    public var cameraPercent = 22
    public var showShortcuts = false
    public var studio = false
    public var hideDesktop = false
    public var highlightClicks = true
    public var clickColor = RGBAColor(r: 255, g: 168, b: 0)
    public var clickRadius = 32
    public var clickFilled = true
    public var clickAnimated = true
    public var videoScale: Double = 1
    public var bitrateFactor: Double = 1

    public func videoSize(_ native: CGSize) -> CGSize {
        func even(_ value: CGFloat) -> Int { max(2, Int(value * videoScale) & ~1) }
        return CGSize(width: even(native.width), height: even(native.height))
    }
    public var countdownSeconds = 3
    /// 视频保存目录，空字符串表示 ~/Movies/kkpaste。
    public var saveDirectory = ""
    public var gifFPS = 15
    /// GIF 分辨率相对视频的比例（1 = 原始分辨率）。
    public var gifScale: Double = 1
    public var preferGifski = false
    /// 导出 / 复制 GIF 或保存视频后自动关闭预览窗口。
    public var closePreviewAfterExport = true
    /// 上一次手动保存视频 / GIF 时选的目录。
    public var lastPanelDirectory: String = ""

    public init() {}

    public static let fpsChoices = [15, 24, 30, 60]

    public var resolvedSaveDirectory: URL {
        if !saveDirectory.isEmpty { return URL(fileURLWithPath: (saveDirectory as NSString).expandingTildeInPath) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/kkpaste", isDirectory: true)
    }

    private enum CodingKeys: String, CodingKey {
        case camera, cameraCorner, cameraShape, cameraPercent, showShortcuts
        case studio, hideDesktop
        case clickColor, clickRadius, clickFilled, clickAnimated, videoScale, bitrateFactor
        case fps, codec, captureSystemAudio, captureMicrophone, showsCursor, highlightClicks, countdownSeconds
        case saveDirectory, gifFPS, gifScale, preferGifski, closePreviewAfterExport, lastPanelDirectory
    }

    /// 视频 / GIF 另存为对话框的起始目录：上一次选的目录（仍存在时），否则为 fallback。
    public func panelDirectory(fallback: URL) -> URL {
        PanelDirectory.resolve(last: lastPanelDirectory, fallback: fallback)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = RecordingSettings()
        fps = min(max(c.value(.fps, default: d.fps), 1), 60)
        codec = c.value(.codec, default: d.codec)
        captureSystemAudio = c.value(.captureSystemAudio, default: d.captureSystemAudio)
        captureMicrophone = c.value(.captureMicrophone, default: d.captureMicrophone)
        showsCursor = c.value(.showsCursor, default: d.showsCursor)
        camera = c.value(.camera, default: d.camera)
        cameraCorner = min(3, max(0, c.value(.cameraCorner, default: d.cameraCorner)))
        cameraShape = min(2, max(0, c.value(.cameraShape, default: d.cameraShape)))
        cameraPercent = min(45, max(10, c.value(.cameraPercent, default: d.cameraPercent)))
        showShortcuts = c.value(.showShortcuts, default: d.showShortcuts)
        studio = c.value(.studio, default: d.studio)
        hideDesktop = c.value(.hideDesktop, default: d.hideDesktop)
        clickColor = c.value(.clickColor, default: d.clickColor)
        clickRadius = min(80, max(8, c.value(.clickRadius, default: d.clickRadius)))
        clickFilled = c.value(.clickFilled, default: d.clickFilled)
        clickAnimated = c.value(.clickAnimated, default: d.clickAnimated)
        let scale = c.value(.videoScale, default: d.videoScale)
        videoScale = [1.0, 0.75, 0.5].contains(scale) ? scale : 1
        let factor = c.value(.bitrateFactor, default: d.bitrateFactor)
        bitrateFactor = [0.6, 1.0, 1.6].contains(factor) ? factor : 1
        highlightClicks = c.value(.highlightClicks, default: d.highlightClicks)
        countdownSeconds = min(max(c.value(.countdownSeconds, default: d.countdownSeconds), 0), 10)
        saveDirectory = c.value(.saveDirectory, default: d.saveDirectory)
        gifFPS = min(max(c.value(.gifFPS, default: d.gifFPS), 1), 50)
        gifScale = min(max(c.value(.gifScale, default: d.gifScale), 0.1), 1)
        closePreviewAfterExport = c.value(.closePreviewAfterExport, default: d.closePreviewAfterExport)
        lastPanelDirectory = c.value(.lastPanelDirectory, default: d.lastPanelDirectory)
        preferGifski = c.value(.preferGifski, default: d.preferGifski)
    }
}

/// 暂停感知的时间轴：暂停期间的帧丢弃，恢复后把暂停时长从后续时间戳中扣除，
/// 保证输出视频连续无空档。时间单位为秒（来自 CMSampleBuffer 的呈现时间）。
public struct PauseClock {
    public private(set) var isPaused = false
    public private(set) var accumulatedPause: Double = 0
    private var pauseStartedAt: Double?
    private var needsResumeAnchor = false
    private var lastOutput: Double?

    public init() {}

    /// 刚恢复、尚未由下一帧视频确定暂停时长：此时的音频样本应丢弃。
    public var awaitingResumeAnchor: Bool { needsResumeAnchor }

    public mutating func pause() {
        guard !isPaused else { return }
        isPaused = true
        needsResumeAnchor = true
    }

    public mutating func resume() {
        isPaused = false
    }

    /// 输入原始时间戳，返回应写入的时间戳；暂停中返回 nil（丢弃）。
    public mutating func map(_ t: Double) -> Double? {
        if isPaused {
            if pauseStartedAt == nil { pauseStartedAt = t }
            return nil
        }
        if needsResumeAnchor {
            needsResumeAnchor = false
            if let start = pauseStartedAt {
                accumulatedPause += max(0, t - start)
            }
            pauseStartedAt = nil
        }
        let out = t - accumulatedPause
        // 保证单调递增（不同来源的样本可能有微小乱序）
        if let last = lastOutput, out < last { return nil }
        lastOutput = out
        return out
    }

    /// 已录制的有效时长（不含暂停）。
    public func elapsed(start: Double, now: Double) -> Double {
        var paused = accumulatedPause
        if isPaused, let s = pauseStartedAt { paused += now - s }
        return max(0, now - start - paused)
    }
}

/// GIF 导出规划：帧时间点、帧延迟、输出尺寸、体积预估。
public enum GIFPlanner {
    /// GIF 的帧延迟以 1/100 秒为单位；返回每帧的延迟（秒），累计误差分摊，总时长保持准确。
    public static func frameDelays(fps: Int, frameCount: Int) -> [Double] {
        guard fps > 0, frameCount > 0 else { return [] }
        var delays: [Double] = []
        var emitted = 0 // 已输出的厘秒
        for i in 1...frameCount {
            let target = Int((Double(i) * 100 / Double(fps)).rounded())
            let d = max(2, target - emitted) // 小于 2 厘秒时多数浏览器按 10 处理
            emitted += d
            delays.append(Double(d) / 100)
        }
        return delays
    }

    /// 在 [start, end) 范围内按 fps 采样的时间点。
    public static func sampleTimes(start: Double, end: Double, fps: Int) -> [Double] {
        guard fps > 0, end > start else { return [] }
        let count = max(1, Int(((end - start) * Double(fps)).rounded(.down)))
        return (0..<count).map { start + Double($0) / Double(fps) }
    }

    /// 按最大宽度等比缩放，结果为偶数且至少 2。
    public static func outputSize(source: CGSizeLike, maxWidth: Int) -> (width: Int, height: Int) {
        let w = max(1, source.w), h = max(1, source.h)
        let scale = min(1, Double(maxWidth) / w)
        let ow = max(2, Int((w * scale).rounded()))
        let oh = max(2, Int((h * scale).rounded()))
        return (ow, oh)
    }

    /// 按比例缩放，结果至少 2×2。
    public static func scaledSize(source: CGSizeLike, scale: Double) -> (width: Int, height: Int) {
        let s = min(max(scale, 0.01), 1)
        return (max(2, Int((source.w * s).rounded())), max(2, Int((source.h * s).rounded())))
    }

    public static let scaleChoices: [Double] = [1, 0.75, 0.5, 0.33, 0.25]

    /// 根据若干采样帧的编码大小外推总大小。
    /// sampleBytes 中第一个值为首帧（完整帧，通常最大），其余为后续帧。
    public static func estimateBytes(sampleBytes: [Int], totalFrames: Int) -> Int {
        guard totalFrames > 0, let first = sampleBytes.first else { return 0 }
        guard totalFrames > 1 else { return first + 800 }
        let rest = sampleBytes.dropFirst()
        let avg = rest.isEmpty ? Double(first) : Double(rest.reduce(0, +)) / Double(rest.count)
        // 800 字节：文件头、全局调色板与扩展块的近似开销
        return first + Int(avg * Double(totalFrames - 1)) + 800
    }

    public static func formatBytes(_ bytes: Int) -> String {
        let b = Double(bytes)
        if b < 1024 { return "\(bytes) B" }
        if b < 1024 * 1024 { return String(format: "%.0f KB", b / 1024) }
        return String(format: "%.1f MB", b / 1024 / 1024)
    }
}

/// 不依赖 CoreGraphics 类型的尺寸，方便测试。
public struct CGSizeLike {
    public var w: Double
    public var h: Double
    public init(w: Double, h: Double) {
        self.w = w
        self.h = h
    }
}
