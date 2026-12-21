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

    private let timeline: StudioTimeline
    private let canvas = NSPopUpButton()
    private let backdrop = NSPopUpButton()
    private let zoom = NSPopUpButton()
    private let resolution = NSPopUpButton()
    private let volume = NSPopUpButton()
    private let cursor = NSPopUpButton()
    private let smooth = NSButton(checkboxWithTitle: "平滑光标", target: nil, action: nil)
    private let blur = NSButton(checkboxWithTitle: "光标动感模糊", target: nil, action: nil)
    private let clicks = NSButton(checkboxWithTitle: "显示点击", target: nil, action: nil)
    private var videoExport: AVAssetExportSession?
    private var composition: AVVideoComposition?
    private var audioMix: AVAudioMix?
    private var studioControls: [NSControl] { [canvas, backdrop, zoom, resolution, volume, cursor, smooth, blur, clicks] }

    private var videoSize: CGSizeLike?
    private var estimateTask: Task<Void, Never>?
    private var exportTask: Task<Void, Never>?
    private static let fpsChoices = [5, 8, 10, 12, 15, 20, 25, 30]

    static func show(url: URL, settings: SettingsModel, timeline: StudioTimeline = StudioTimeline()) {
        let c = VideoPreviewWindowController(url: url, settings: settings, timeline: timeline)
        open.append(c)
        c.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        c.window?.makeKeyAndOrderFront(nil)
    }

    private init(url: URL, settings: SettingsModel, timeline: StudioTimeline) {
        self.timeline = timeline
        self.url = url
        self.settings = settings
        asset = AVURLAsset(url: url)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 680),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = url.lastPathComponent
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 780, height: 520)
        window.center()
        super.init(window: window)
        window.delegate = self
        build()
        playerView.player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        Task { @MainActor in
            videoSize = try? await GIFExporter.videoSize(for: asset)
            studioChanged()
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

        canvas.addItems(withTitles: ["原比例", "16∶9", "1∶1", "9∶16"])
        backdrop.addItems(withTitles: ["无留白", "浅灰背景", "渐变背景"])
        resolution.addItems(withTitles: ["原尺寸", "75%", "50%"])
        volume.addItems(withTitles: ["原音量", "音量 50%", "静音"])
        zoom.addItems(withTitles: ["无缩放", "点击放大 1.35×", "点击放大 1.7×", "点击放大 2×"])
        cursor.addItems(withTitles: ["隐藏光标", "标准光标", "大光标", "超大光标"])
        cursor.selectItem(at: 1)
        clicks.state = timeline.showClicks ? .on : .off
        smooth.state = .on
        zoom.isHidden = timeline.clicks.isEmpty
        clicks.isHidden = timeline.clicks.isEmpty
        for control in studioControls {
            control.target = self
            control.action = #selector(studioChanged)
        }
        let studioRow = row([NSTextField(labelWithString: "画面"), canvas, backdrop, resolution, volume, zoom, flexible()])
        let cursorRow = row([cursor, smooth, blur, clicks, flexible()])
        for control in [cursor as NSControl, smooth, blur] { control.isHidden = !timeline.replacesCursor }
        cursorRow.isHidden = !timeline.replacesCursor && timeline.clicks.isEmpty
        let bottom = NSStackView(views: [infoRow, studioRow, cursorRow, optionsRow, progress, buttonRow])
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
        for r in [infoRow, studioRow, cursorRow, optionsRow, buttonRow] {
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
                            useGifski: enginePopup.indexOfSelectedItem == 1 && GIFExporter.gifskiPath != nil,
                            composition: composition)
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

    @objc private func studioChanged() {
        guard let item = playerView.player?.currentItem else { return }
        var o = StudioOptions()
        o.aspect = max(0, canvas.indexOfSelectedItem)
        o.background = max(0, backdrop.indexOfSelectedItem)
        o.resolution = [1.0, 0.75, 0.5][max(0, resolution.indexOfSelectedItem)]
        o.zoom = [1.0, 1.35, 1.7, 2.0][max(0, zoom.indexOfSelectedItem)]
        o.cursorScale = [0.0, 1, 1.5, 2][max(0, cursor.indexOfSelectedItem)]
        o.smooth = smooth.state == .on
        o.blur = blur.state == .on
        o.clicks = clicks.state == .on
        let rs = settings.settings.recording
        o.highlight = rs.clickColor
        o.clickRadius = Double(rs.clickRadius)
        o.animated = rs.clickAnimated
        o.filled = rs.clickFilled
        o.cursorImage = NSCursor.arrow.image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        let edited = o.aspect != 0 || o.background != 0 || o.zoom != 1 || o.resolution != 1 ||
                     (o.clicks && !timeline.clicks.isEmpty) || (timeline.replacesCursor && o.cursorScale > 0)
        composition = edited ? o.composition(for: asset, timeline: timeline) : nil
        item.videoComposition = composition
        audioMix = nil
        if volume.indexOfSelectedItem > 0 {
            let mix = AVMutableAudioMix()
            mix.inputParameters = asset.tracks(withMediaType: .audio).map { track in
                let input = AVMutableAudioMixInputParameters(track: track)
                input.setVolume(volume.indexOfSelectedItem == 1 ? 0.5 : 0, at: .zero)
                return input
            }
            if !mix.inputParameters.isEmpty { audioMix = mix }
        }
        item.audioMix = audioMix
        if let size = composition?.renderSize {
            videoSize = CGSizeLike(w: size.width, h: size.height)
        } else if let track = asset.tracks(withMediaType: .video).first {
            let r = CGRect(origin: .zero, size: track.naturalSize).applying(track.preferredTransform)
            videoSize = CGSizeLike(w: r.width, h: r.height)
        }
        rebuildScaleMenu()
        refresh()
    }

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
        let dir = Paths.tempDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".gif")
        runExport(to: dest) { [weak self] out in
            guard let data = try? Data(contentsOf: out) else { throw RecordingError.failed("无法读取导出的 GIF") }
            // 同时放入文件和 GIF 数据：聊天软件、Finder、网页编辑器都能直接粘贴出动图
            let item = NSPasteboardItem()
            item.setString(out.absoluteString, forType: .fileURL)
            item.setData(data, forType: NSPasteboard.PasteboardType("com.compuserve.gif"))
            NSPasteboard.general.clearContents()
            guard NSPasteboard.general.writeObjects([item]) else { throw RecordingError.failed("未能写入剪贴板") }
            self?.finished("GIF 已复制到剪贴板（\(GIFPlanner.formatBytes(data.count))）")
        }
    }

    @objc private func saveGIF() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.gif]
        panel.nameFieldStringValue = url.deletingPathExtension().lastPathComponent + ".gif"
        panel.directoryURL = settings.settings.recording.panelDirectory(fallback: url.deletingLastPathComponent())
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        rememberDirectory(of: dest)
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
                let temporary = dest.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).gif")
                defer { try? FileManager.default.removeItem(at: temporary) }
                try await GIFExporter.export(asset: asset, options: o, to: temporary) { [weak self] p in
                    self?.progress.doubleValue = p
                }
                try Task.checkCancellation()
                if FileManager.default.fileExists(atPath: dest.path) {
                    _ = try FileManager.default.replaceItemAt(dest, withItemAt: temporary)
                } else {
                    try FileManager.default.moveItem(at: temporary, to: dest)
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
        videoExport?.cancelExport()
    }

    private func setBusy(_ busy: Bool) {
        progress.isHidden = !busy
        progress.doubleValue = 0
        cancelButton.isHidden = !busy
        actionButtons.forEach { $0.isEnabled = !busy }
        studioControls.forEach { $0.isEnabled = !busy }
        [fpsPopup, scalePopup, enginePopup].forEach { $0.isEnabled = !busy }
    }

    /// 记住这次手动保存的目录，下次另存为从这里开始。
    private func rememberDirectory(of file: URL) {
        let dir = file.deletingLastPathComponent().path
        settings.update { $0.recording.lastPanelDirectory = dir }
    }

    private func finished(_ message: String) {
        Toast.show(message)
        if closeAfter.state == .on { window?.close() }
    }

    @objc private func saveVideo() {
        guard exportTask == nil else { return }
        let range = currentRange
        let trimmed = CMTimeCompare(range.duration, asset.duration) < 0
        let render = composition != nil || audioMix != nil || url.pathExtension.lowercased() != "mp4"
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = url.deletingPathExtension().lastPathComponent + (render ? " 成片" : trimmed ? " 裁剪" : "") + ".mp4"
        panel.directoryURL = settings.settings.recording.panelDirectory(fallback: url.deletingLastPathComponent())
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        rememberDirectory(of: dest)
        if dest.resolvingSymlinksInPath() == url.resolvingSymlinksInPath() {
            if !trimmed && !render { finished("视频已保存：\(dest.lastPathComponent)") }
            else { Alerts.show(title: "请更换文件名", message: "成片不能覆盖正在预览的源视频。") }
            return
        }
        let temporary = dest.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).mp4")
        setBusy(true)
        exportTask = Task { @MainActor in
            var monitor: Task<Void, Never>?
            defer {
                monitor?.cancel()
                videoExport = nil
                exportTask = nil
                setBusy(false)
                try? FileManager.default.removeItem(at: temporary)
            }
            do {
                if !trimmed && !render {
                    try FileManager.default.copyItem(at: url, to: temporary)
                } else {
                    let preset = render ? AVAssetExportPresetHighestQuality : AVAssetExportPresetPassthrough
                    guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
                        throw RecordingError.failed("无法创建导出任务")
                    }
                    videoExport = session
                    session.outputURL = temporary
                    session.outputFileType = .mp4
                    session.timeRange = range
                    session.videoComposition = composition
                    session.audioMix = audioMix
                    session.shouldOptimizeForNetworkUse = true
                    monitor = Task { @MainActor in
                        while !Task.isCancelled {
                            self.progress.doubleValue = Double(session.progress)
                            try? await Task.sleep(nanoseconds: 180_000_000)
                        }
                    }
                    await session.export()
                    try Task.checkCancellation()
                    if session.status != .completed {
                        throw RecordingError.failed(session.error?.localizedDescription ?? "导出失败")
                    }
                }
                try Task.checkCancellation()
                if FileManager.default.fileExists(atPath: dest.path) {
                    _ = try FileManager.default.replaceItemAt(dest, withItemAt: temporary)
                } else {
                    try FileManager.default.moveItem(at: temporary, to: dest)
                }
                finished("视频已保存：\(dest.lastPathComponent)")
            } catch is CancellationError {
                Toast.show("已取消导出")
            } catch {
                Alerts.show(title: "保存视频失败", message: error.localizedDescription)
            }
        }
    }

    @objc private func reveal() {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func windowWillClose(_ notification: Notification) {
        cancelExport()
        estimateTask?.cancel()
        playerView.player?.pause()
        Self.open.removeAll { $0 === self }
    }
}
