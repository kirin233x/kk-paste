import AVFoundation
import AVKit
import AppKit
import KKCore
import UniformTypeIdentifiers

/// 录屏完成后的预览：播放、裁剪首尾、另存视频、导出 GIF。
@MainActor
final class VideoPreviewWindowController: NSWindowController, NSWindowDelegate {
    private static var open: [VideoPreviewWindowController] = []
    private let url: URL
    private let asset: AVURLAsset
    private let playerView = AVPlayerView()
    private let settings: SettingsModel
    private let infoLabel = NSTextField(labelWithString: "")
    private var gifSheet: GIFExportSheet?

    static func show(url: URL, settings: SettingsModel) {
        let c = VideoPreviewWindowController(url: url, settings: settings)
        open.append(c)
        c.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        c.window?.makeKeyAndOrderFront(nil)
    }

    private init(url: URL, settings: SettingsModel) {
        self.url = url
        self.settings = settings
        asset = AVURLAsset(url: url)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 520),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = url.lastPathComponent
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 520, height: 360)
        window.center()
        super.init(window: window)
        window.delegate = self
        build()
        playerView.player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        updateInfo()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        guard let content = window?.contentView else { return }
        playerView.controlsStyle = .inline
        playerView.showsFrameSteppingButtons = true
        playerView.translatesAutoresizingMaskIntoConstraints = false

        let trim = NSButton(title: "裁剪…", target: self, action: #selector(trim))
        let save = NSButton(title: "另存视频…", target: self, action: #selector(saveVideo))
        let gif = NSButton(title: "导出 GIF…", target: self, action: #selector(exportGIF))
        gif.keyEquivalent = "\r"
        let reveal = NSButton(title: "在 Finder 中显示", target: self, action: #selector(reveal))
        let copy = NSButton(title: "复制文件", target: self, action: #selector(copyFile))
        infoLabel.textColor = .secondaryLabelColor
        infoLabel.font = .systemFont(ofSize: 11)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = NSStackView(views: [infoLabel, spacer, trim, reveal, copy, save, gif])
        row.orientation = .horizontal
        row.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(playerView)
        content.addSubview(row)
        NSLayoutConstraint.activate([
            playerView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            playerView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            playerView.topAnchor.constraint(equalTo: content.topAnchor),
            row.topAnchor.constraint(equalTo: playerView.bottomAnchor, constant: 10),
            row.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            row.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10),
        ])
    }

    /// 当前选取的时间范围（裁剪后为裁剪范围，否则为全片）。
    private func selectedRange() async -> CMTimeRange {
        let duration = (try? await asset.load(.duration)) ?? .zero
        guard let item = playerView.player?.currentItem else { return CMTimeRange(start: .zero, duration: duration) }
        let start = item.reversePlaybackEndTime.isValid ? item.reversePlaybackEndTime : .zero
        let end = item.forwardPlaybackEndTime.isValid ? item.forwardPlaybackEndTime : duration
        return CMTimeRange(start: start, end: end)
    }

    private func updateInfo() {
        Task { @MainActor in
            let range = await selectedRange()
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            let dims = (try? await GIFExporter.outputSize(for: asset, maxWidth: .max)).map { "\($0.width)×\($0.height)" } ?? ""
            infoLabel.stringValue = String(format: "%@  选取 %.1f 秒  文件 %@", dims, range.duration.seconds,
                                           GIFPlanner.formatBytes(size))
        }
    }

    @objc private func trim() {
        guard playerView.canBeginTrimming else {
            Alerts.show(title: "无法裁剪", message: "当前视频不支持裁剪。")
            return
        }
        playerView.beginTrimming { [weak self] _ in
            MainActor.assumeIsolated { self?.updateInfo() }
        }
    }

    @objc private func saveVideo() {
        Task { @MainActor in
            let range = await selectedRange()
            let duration = (try? await asset.load(.duration)) ?? .zero
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.mpeg4Movie]
            panel.nameFieldStringValue = url.deletingPathExtension().lastPathComponent + (range.duration < duration ? " 裁剪" : "") + ".mp4"
            panel.directoryURL = url.deletingLastPathComponent()
            guard let window, await panel.beginSheetModal(for: window) == .OK, let dest = panel.url else { return }
            if dest.standardizedFileURL == url.standardizedFileURL {
                Alerts.show(title: "无法保存", message: "不能覆盖正在预览的源文件，请换一个文件名。")
                return
            }
            try? FileManager.default.removeItem(at: dest)
            do {
                if CMTimeCompare(range.duration, duration) >= 0 {
                    try FileManager.default.copyItem(at: url, to: dest)
                } else {
                    guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
                        throw RecordingError.failed("无法创建导出任务")
                    }
                    session.outputURL = dest
                    session.outputFileType = .mp4
                    session.timeRange = range
                    await session.export()
                    if session.status != .completed {
                        throw RecordingError.failed(session.error?.localizedDescription ?? "导出失败")
                    }
                }
                Toast.show("已保存 \(dest.lastPathComponent)")
            } catch {
                Alerts.show(title: "保存视频失败", message: error.localizedDescription)
            }
        }
    }

    @objc private func exportGIF() {
        guard let window else { return }
        Task { @MainActor in
            let range = await selectedRange()
            let sheet = GIFExportSheet(asset: asset, range: range, sourceURL: url, settings: settings)
            gifSheet = sheet
            window.beginSheet(sheet.window!) { [weak self] _ in
                MainActor.assumeIsolated { self?.gifSheet = nil }
            }
        }
    }

    @objc private func reveal() {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func copyFile() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([url as NSURL])
        Toast.show("已复制视频文件")
    }

    func windowWillClose(_ notification: Notification) {
        playerView.player?.pause()
        Self.open.removeAll { $0 === self }
    }
}

/// GIF 导出设置面板：帧率、宽度、引擎、体积预估、进度。
@MainActor
final class GIFExportSheet: NSWindowController {
    private let asset: AVAsset
    private let range: CMTimeRange
    private let sourceURL: URL
    private let settings: SettingsModel
    private let fpsPopup = NSPopUpButton()
    private let widthField = NSTextField()
    private let engine = NSPopUpButton()
    private let estimateLabel = NSTextField(labelWithString: "预估大小：计算中…")
    private let progress = NSProgressIndicator()
    private var exportButton: NSButton!
    private var estimateTask: Task<Void, Never>?
    private var exportTask: Task<Void, Never>?
    private static let fpsChoices = [5, 8, 10, 12, 15, 20, 25, 30]

    init(asset: AVAsset, range: CMTimeRange, sourceURL: URL, settings: SettingsModel) {
        self.asset = asset
        self.range = range
        self.sourceURL = sourceURL
        self.settings = settings
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 210), styleMask: [.titled], backing: .buffered, defer: false)
        super.init(window: w)
        build()
        refreshEstimate()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        guard let content = window?.contentView else { return }
        let rs = settings.settings.recording
        fpsPopup.addItems(withTitles: Self.fpsChoices.map { "\($0) fps" })
        let fpsIndex = Self.fpsChoices.firstIndex(of: rs.gifFPS) ?? Self.fpsChoices.firstIndex(of: 12)!
        fpsPopup.selectItem(at: fpsIndex)
        fpsPopup.target = self
        fpsPopup.action = #selector(optionsChanged)
        widthField.integerValue = rs.gifMaxWidth
        widthField.target = self
        widthField.action = #selector(optionsChanged)
        widthField.widthAnchor.constraint(equalToConstant: 80).isActive = true
        engine.addItem(withTitle: "系统 ImageIO")
        if GIFExporter.gifskiPath != nil {
            engine.addItem(withTitle: "gifski（画质更好）")
            if rs.preferGifski { engine.selectItem(at: 1) }
        } else {
            engine.addItem(withTitle: "gifski（未安装：brew install gifski）")
            engine.item(at: 1)?.isEnabled = false
            engine.autoenablesItems = false
        }
        engine.target = self
        engine.action = #selector(optionsChanged)
        progress.isIndeterminate = false
        progress.minValue = 0
        progress.maxValue = 1
        progress.isHidden = true

        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "帧率："), fpsPopup],
            [NSTextField(labelWithString: "最大宽度："), NSStackView(views: [widthField, NSTextField(labelWithString: "像素")])],
            [NSTextField(labelWithString: "编码器："), engine],
            [NSTextField(labelWithString: ""), estimateLabel],
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowSpacing = 8
        let cancel = NSButton(title: "取消", target: self, action: #selector(cancel))
        cancel.keyEquivalent = "\u{1b}"
        exportButton = NSButton(title: "导出…", target: self, action: #selector(export))
        exportButton.keyEquivalent = "\r"
        let buttons = NSStackView(views: [NSView(), cancel, exportButton])
        let stack = NSStackView(views: [grid, progress, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            progress.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
        ])
    }

    private var options: GIFExporter.Options {
        GIFExporter.Options(fps: Self.fpsChoices[max(0, fpsPopup.indexOfSelectedItem)],
                            maxWidth: max(16, widthField.integerValue),
                            range: range,
                            useGifski: engine.indexOfSelectedItem == 1 && GIFExporter.gifskiPath != nil)
    }

    @objc private func optionsChanged() {
        let o = options
        settings.update {
            $0.recording.gifFPS = o.fps
            $0.recording.gifMaxWidth = o.maxWidth
            $0.recording.preferGifski = o.useGifski
        }
        refreshEstimate()
    }

    private func refreshEstimate() {
        estimateTask?.cancel()
        estimateLabel.stringValue = "预估大小：计算中…"
        let o = options
        estimateTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            do {
                let bytes = try await GIFExporter.estimate(asset: asset, options: o)
                let size = try await GIFExporter.outputSize(for: asset, maxWidth: o.maxWidth)
                guard !Task.isCancelled else { return }
                let frames = GIFPlanner.sampleTimes(start: o.range.start.seconds, end: o.range.end.seconds, fps: o.fps).count
                estimateLabel.stringValue = "预估约 \(GIFPlanner.formatBytes(bytes))（\(size.width)×\(size.height)，\(frames) 帧）"
            } catch {
                estimateLabel.stringValue = "无法预估：\(error.localizedDescription)"
            }
        }
    }

    @objc private func export() {
        guard let window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.gif]
        panel.nameFieldStringValue = sourceURL.deletingPathExtension().lastPathComponent + ".gif"
        panel.directoryURL = sourceURL.deletingLastPathComponent()
        panel.beginSheetModal(for: window) { [weak self] response in
            MainActor.assumeIsolated {
                guard response == .OK, let url = panel.url else { return }
                self?.run(to: url)
            }
        }
    }

    private func run(to url: URL) {
        let o = options
        exportButton.isEnabled = false
        progress.isHidden = false
        progress.doubleValue = 0
        estimateTask?.cancel()
        exportTask = Task { @MainActor in
            do {
                try? FileManager.default.removeItem(at: url)
                try await GIFExporter.export(asset: asset, options: o, to: url) { [weak self] p in
                    self?.progress.doubleValue = p
                }
                let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
                close()
                Toast.show("GIF 已导出（\(GIFPlanner.formatBytes(size))）")
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch is CancellationError {
                close()
            } catch {
                exportButton.isEnabled = true
                progress.isHidden = true
                Alerts.show(title: "导出 GIF 失败", message: error.localizedDescription)
            }
        }
    }

    @objc private func cancel() {
        if let exportTask {
            exportTask.cancel()
        } else {
            close()
        }
    }

    override func close() {
        estimateTask?.cancel()
        if let window, let parent = window.sheetParent {
            parent.endSheet(window)
        }
    }
}
