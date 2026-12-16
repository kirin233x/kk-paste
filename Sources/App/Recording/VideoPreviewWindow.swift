import AVFoundation
import AVKit
import AppKit
import KKCore
import UniformTypeIdentifiers

/// 录屏完成后的预览：播放、裁剪首尾，并在同一个窗口里直接导出——
/// 「复制 GIF」「保存 GIF」「保存视频」都是一步完成，完成后可自动关闭窗口。
@MainActor
final class VideoPreviewWindowController: NSWindowController, NSWindowDelegate {
    private static var open: [VideoPreviewWindowController] = []
    private let url: URL
    private let asset: AVURLAsset
    private let playerView = AVPlayerView()
    private let settings: SettingsModel

    private let infoLabel = NSTextField(labelWithString: "")
    private let fpsPopup = NSPopUpButton()
    private let scalePopup = NSPopUpButton()
    private let enginePopup = NSPopUpButton()
    private let estimateLabel = NSTextField(labelWithString: "")
    private let progress = NSProgressIndicator()
    private let closeAfter = NSButton(checkboxWithTitle: "完成后关闭窗口", target: nil, action: nil)
    private var actionButtons: [NSButton] = []
    private var cancelButton: NSButton!

    private var videoSize: CGSizeLike?
    private var estimateTask: Task<Void, Never>?
    private var exportTask: Task<Void, Never>?
    private static let fpsChoices = [5, 8, 10, 12, 15, 20, 25, 30]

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
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 600),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = url.lastPathComponent
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 680, height: 420)
        window.center()
        super.init(window: window)
        window.delegate = self
        build()
        playerView.player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        Task { @MainActor in
            videoSize = try? await GIFExporter.videoSize(for: asset)
            rebuildScaleMenu()
            refresh()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: 界面

    private func build() {
        guard let content = window?.contentView else { return }
        let rs = settings.settings.recording
        playerView.controlsStyle = .inline
        playerView.showsFrameSteppingButtons = true
        playerView.translatesAutoresizingMaskIntoConstraints = false

        infoLabel.textColor = .secondaryLabelColor
        infoLabel.font = .systemFont(ofSize: 11)
        let trim = NSButton(title: "裁剪首尾…", target: self, action: #selector(trim))
        let reveal = NSButton(title: "在 Finder 中显示", target: self, action: #selector(reveal))
        let infoRow = row([infoLabel, flexible(), trim, reveal])

        fpsPopup.addItems(withTitles: Self.fpsChoices.map { "\($0) 帧/秒" })
        fpsPopup.selectItem(at: Self.fpsChoices.firstIndex(of: rs.gifFPS) ?? Self.fpsChoices.firstIndex(of: 15)!)
        fpsPopup.target = self
        fpsPopup.action = #selector(optionsChanged)
        scalePopup.target = self
        scalePopup.action = #selector(optionsChanged)
        rebuildScaleMenu()
        enginePopup.autoenablesItems = false
        enginePopup.addItem(withTitle: "标准编码")
        if let path = GIFExporter.gifskiPath {
            enginePopup.addItem(withTitle: "gifski（画质最好）")
            enginePopup.item(at: 1)?.toolTip = path
            if rs.preferGifski { enginePopup.selectItem(at: 1) }
        } else {
            enginePopup.addItem(withTitle: "gifski（未安装）")
            enginePopup.item(at: 1)?.isEnabled = false
            enginePopup.toolTip = "执行 brew install gifski 后可选用，画质更好"
        }
        enginePopup.target = self
        enginePopup.action = #selector(optionsChanged)
        estimateLabel.textColor = .secondaryLabelColor
        estimateLabel.font = .systemFont(ofSize: 11)
        let gifLabel = NSTextField(labelWithString: "GIF：")
        gifLabel.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        let optionsRow = row([gifLabel, NSTextField(labelWithString: "分辨率"), scalePopup,
                              NSTextField(labelWithString: "帧率"), fpsPopup, enginePopup, estimateLabel, flexible()])

        progress.isIndeterminate = false
        progress.minValue = 0
        progress.maxValue = 1
        progress.isHidden = true
        progress.translatesAutoresizingMaskIntoConstraints = false

        closeAfter.state = rs.closePreviewAfterExport ? .on : .off
        closeAfter.target = self
        closeAfter.action = #selector(closeAfterChanged)
        let saveVideo = NSButton(title: "保存视频…", target: self, action: #selector(saveVideo))
        let saveGIF = NSButton(title: "保存 GIF…", target: self, action: #selector(saveGIF))
        let copyGIF = NSButton(title: "复制 GIF", target: self, action: #selector(copyGIF))
        copyGIF.keyEquivalent = "\r"
        copyGIF.toolTip = "导出 GIF 并复制到剪贴板（⏎）"
        saveGIF.keyEquivalent = "s"
        saveGIF.keyEquivalentModifierMask = .command
        cancelButton = NSButton(title: "取消导出", target: self, action: #selector(cancelExport))
        cancelButton.isHidden = true
        actionButtons = [saveVideo, saveGIF, copyGIF, trim]
        let buttonRow = row([closeAfter, flexible(), cancelButton, saveVideo, saveGIF, copyGIF])

        let bottom = NSStackView(views: [infoRow, optionsRow, progress, buttonRow])
        bottom.orientation = .vertical
        bottom.alignment = .leading
        bottom.spacing = 8
        bottom.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 12, right: 14)
        bottom.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(playerView)
        content.addSubview(bottom)
        NSLayoutConstraint.activate([
            playerView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            playerView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            playerView.topAnchor.constraint(equalTo: content.topAnchor),
            bottom.topAnchor.constraint(equalTo: playerView.bottomAnchor),
            bottom.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bottom.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bottom.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            progress.widthAnchor.constraint(equalTo: bottom.widthAnchor, constant: -28),
        ])
        for r in [infoRow, optionsRow, buttonRow] {
            r.widthAnchor.constraint(equalTo: bottom.widthAnchor, constant: -28).isActive = true
        }
    }

    private func row(_ views: [NSView]) -> NSStackView {
        let r = NSStackView(views: views)
        r.orientation = .horizontal
        r.spacing = 8
        r.alignment = .centerY
        return r
    }

    private func flexible() -> NSView {
        let v = NSView()
        v.setContentHuggingPriority(.init(1), for: .horizontal)
        v.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        return v
    }

    private func rebuildScaleMenu() {
        let current = settings.settings.recording.gifScale
        scalePopup.removeAllItems()
        for s in GIFPlanner.scaleChoices {
            let pct = s == 1 ? "原始" : "\(Int((s * 100).rounded()))%"
            if let v = videoSize {
                let o = GIFPlanner.scaledSize(source: v, scale: s)
                scalePopup.addItem(withTitle: "\(pct)（\(o.width)×\(o.height)）")
            } else {
                scalePopup.addItem(withTitle: pct)
            }
        }
        let idx = GIFPlanner.scaleChoices.enumerated().min { abs($0.element - current) < abs($1.element - current) }?.offset ?? 0
        scalePopup.selectItem(at: idx)
    }

    private var options: GIFExporter.Options {
        GIFExporter.Options(fps: Self.fpsChoices[max(0, fpsPopup.indexOfSelectedItem)],
                            scale: GIFPlanner.scaleChoices[max(0, scalePopup.indexOfSelectedItem)],
                            range: currentRange,
                            useGifski: enginePopup.indexOfSelectedItem == 1 && GIFExporter.gifskiPath != nil)
    }

    /// 当前选取的时间范围（裁剪后为裁剪范围，否则为全片）。
    private var currentRange: CMTimeRange {
        let duration = playerView.player?.currentItem?.duration ?? .invalid
        let full = duration.isNumeric ? duration : asset.duration
        guard let item = playerView.player?.currentItem else { return CMTimeRange(start: .zero, duration: full) }
        let start = item.reversePlaybackEndTime.isNumeric ? item.reversePlaybackEndTime : .zero
        let end = item.forwardPlaybackEndTime.isNumeric ? item.forwardPlaybackEndTime : full
        return CMTimeRange(start: start, end: end)
    }

    private func refresh() {
        let range = currentRange
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        let dims = videoSize.map { "\(Int($0.w))×\(Int($0.h))  " } ?? ""
        infoLabel.stringValue = String(format: "视频 %@时长 %.1f 秒  %@", dims, range.duration.seconds, GIFPlanner.formatBytes(size))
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
                guard !Task.isCancelled else { return }
                let frames = GIFPlanner.sampleTimes(start: o.range.start.seconds, end: o.range.end.seconds, fps: o.fps).count
                estimateLabel.stringValue = "预估约 \(GIFPlanner.formatBytes(bytes))，\(frames) 帧"
            } catch {
                estimateLabel.stringValue = "无法预估：\(error.localizedDescription)"
            }
        }
    }

    // MARK: 动作

    @objc private func optionsChanged() {
        let o = options
        settings.update {
            $0.recording.gifFPS = o.fps
            $0.recording.gifScale = o.scale
            $0.recording.preferGifski = o.useGifski
        }
        refreshEstimate()
    }

    @objc private func closeAfterChanged() {
        let on = closeAfter.state == .on
        settings.update { $0.recording.closePreviewAfterExport = on }
    }

    @objc private func trim() {
        guard playerView.canBeginTrimming else {
            Alerts.show(title: "无法裁剪", message: "当前视频不支持裁剪。")
            return
        }
        playerView.beginTrimming { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    @objc private func copyGIF() {
        let dir = Paths.tempDirectory.appendingPathComponent("clipboard-gif", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".gif")
        runExport(to: dest) { [weak self] out in
            guard let data = try? Data(contentsOf: out) else { throw RecordingError.failed("无法读取导出的 GIF") }
            // 同时放入文件和 GIF 数据：聊天软件、Finder、网页编辑器都能直接粘贴出动图
            let item = NSPasteboardItem()
            item.setString(out.absoluteString, forType: .fileURL)
            item.setData(data, forType: NSPasteboard.PasteboardType("com.compuserve.gif"))
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([item])
            self?.finished("GIF 已复制到剪贴板（\(GIFPlanner.formatBytes(data.count))）")
        }
    }

    @objc private func saveGIF() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.gif]
        panel.nameFieldStringValue = url.deletingPathExtension().lastPathComponent + ".gif"
        panel.directoryURL = url.deletingLastPathComponent()
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        runExport(to: dest) { [weak self] out in
            let size = (try? FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int) ?? 0
            self?.finished("GIF 已保存：\(out.lastPathComponent)（\(GIFPlanner.formatBytes(size))）")
        }
    }

    private func runExport(to dest: URL, then done: @escaping @MainActor (URL) throws -> Void) {
        guard exportTask == nil else { return }
        let o = options
        setBusy(true)
        estimateTask?.cancel()
        exportTask = Task { @MainActor in
            defer {
                exportTask = nil
                setBusy(false)
            }
            do {
                try? FileManager.default.removeItem(at: dest)
                try await GIFExporter.export(asset: asset, options: o, to: dest) { [weak self] p in
                    self?.progress.doubleValue = p
                }
                try done(dest)
            } catch is CancellationError {
                Toast.show("已取消导出")
            } catch {
                Alerts.show(title: "导出 GIF 失败", message: error.localizedDescription)
            }
        }
    }

    @objc private func cancelExport() {
        exportTask?.cancel()
    }

    private func setBusy(_ busy: Bool) {
        progress.isHidden = !busy
        progress.doubleValue = 0
        cancelButton.isHidden = !busy
        actionButtons.forEach { $0.isEnabled = !busy }
        [fpsPopup, scalePopup, enginePopup].forEach { $0.isEnabled = !busy }
    }

    private func finished(_ message: String) {
        Toast.show(message)
        if closeAfter.state == .on { window?.close() }
    }

    @objc private func saveVideo() {
        let range = currentRange
        let full = asset.duration
        let trimmed = CMTimeCompare(range.duration, full) < 0
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = url.deletingPathExtension().lastPathComponent + (trimmed ? " 裁剪" : "") + ".mp4"
        panel.directoryURL = url.deletingLastPathComponent()
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        if dest.standardizedFileURL == url.standardizedFileURL {
            if !trimmed {
                finished("视频已保存：\(dest.lastPathComponent)")
                return
            }
            Alerts.show(title: "无法保存", message: "裁剪后的视频不能覆盖正在预览的源文件，请换一个文件名。")
            return
        }
        setBusy(true)
        Task { @MainActor in
            defer { setBusy(false) }
            try? FileManager.default.removeItem(at: dest)
            do {
                if !trimmed {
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
                finished("视频已保存：\(dest.lastPathComponent)")
            } catch {
                Alerts.show(title: "保存视频失败", message: error.localizedDescription)
            }
        }
    }

    @objc private func reveal() {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func windowWillClose(_ notification: Notification) {
        exportTask?.cancel()
        estimateTask?.cancel()
        playerView.player?.pause()
        Self.open.removeAll { $0 === self }
    }
}
