import AppKit
import KKCore

/// 执行命令行工具发来的命令。
@MainActor
final class CLICommandHandler {
    private unowned let app: AppController

    init(app: AppController) {
        self.app = app
    }

    func handle(_ command: CLICommand, reply: @escaping @MainActor (IPCResponse) -> Void) {
        switch command {
        case .ping:
            let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
            reply(.success("kkpaste \(v) 正在运行"))
        case .listActions:
            let lines = AppAction.allCases.map { a in
                "\(a.rawValue)\t\(a.title)\(app.router.canPerform(a) ? "" : "（未实现）")"
            }
            reply(.success("", output: lines.joined(separator: "\n")))
        case .action(let name):
            guard let action = AppAction(rawValue: name) else {
                reply(.failure("未知动作：\(name)（用 kkpaste list-actions 查看）"))
                return
            }
            guard app.router.canPerform(action) else {
                reply(.failure("动作「\(action.title)」尚未实现"))
                return
            }
            app.router.perform(action)
            reply(.success("已执行：\(action.title)"))
        case .snip(let o):
            snip(o, reply: reply)
        case .pin(let source):
            switch source {
            case .clipboard:
                app.pins.pinClipboard()
                reply(.success("已贴出剪贴板内容"))
            case .file(let path):
                do {
                    try app.pins.pin(fileURL: URL(fileURLWithPath: path))
                    reply(.success("已贴出 \(path)"))
                } catch {
                    reply(.failure("贴图失败：\(error.localizedDescription)"))
                }
            }
        case .ocr(let source):
            withImage(source, reply: reply) { image in
                let text = try await Recognizer.recognizeText(in: image)
                return text.isEmpty ? .failure("未识别到文字") : .success("", output: text)
            }
        case .barcode(let source):
            withImage(source, reply: reply) { image in
                let payloads = try await Recognizer.detectBarcodes(in: image)
                return payloads.isEmpty ? .failure("未识别到二维码或条码") : .success("", output: payloads.joined(separator: "\n"))
            }
        case .record(let verb, let full):
            record(verb, full: full, reply: reply)
        }
    }

    private func withImage(_ source: InputSource, reply: @escaping @MainActor (IPCResponse) -> Void,
                           body: @escaping @MainActor (CGImage) async throws -> IPCResponse) {
        let image: CGImage?
        switch source {
        case .clipboard:
            image = Recognizer.clipboardImage()
            guard image != nil else { reply(.failure("剪贴板中没有图片")); return }
        case .file(let path):
            guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else {
                reply(.failure("无法读取文件：\(path)"))
                return
            }
            image = CGImageSourceCreateImageAtIndex(src, 0, nil)
            guard image != nil else { reply(.failure("不是可识别的图片：\(path)")); return }
        }
        Task { @MainActor in
            do {
                reply(try await body(image!))
            } catch {
                reply(.failure(error.localizedDescription))
            }
        }
    }

    private func snip(_ o: SnipOptions, reply: @escaping @MainActor (IPCResponse) -> Void) {
        if let output = o.output, ImageFormat(fileExtension: (output as NSString).pathExtension) == nil {
            reply(.failure("不支持的输出格式：\(output)（支持 png / jpg / tiff / heic / gif / webp）"))
            return
        }
        let screens = NSScreen.screens
        var screen: NSScreen?
        if let n = o.display {
            guard n <= screens.count else {
                reply(.failure("显示器序号超出范围（共 \(screens.count) 块屏幕）"))
                return
            }
            screen = screens[n - 1]
        }
        Task { @MainActor in
            if o.delay > 0 { try? await Task.sleep(nanoseconds: UInt64(o.delay * 1_000_000_000)) }
            switch o.mode {
            case .interactive:
                if app.capture.isActive {
                    reply(.failure("已经有一个截图正在进行"))
                    return
                }
                if o.block {
                    app.capture.onSessionEnd = { [weak self] action, result in
                        guard let self else { return }
                        guard action != .cancel, let result else {
                            reply(.failure("截图已取消"))
                            return
                        }
                        reply(self.deliver(result, o, interactive: true))
                    }
                    app.capture.start(.interactive)
                    if !app.capture.isActive {
                        app.capture.onSessionEnd = nil
                        reply(.failure("无法开始截图（可能缺少屏幕录制权限）"))
                    }
                } else {
                    app.capture.start(.interactive)
                    reply(.success("已打开截图界面"))
                }
            case .fullScreen, .region:
                guard Permissions.ensureScreenRecording() else {
                    reply(.failure("缺少屏幕录制权限"))
                    return
                }
                let target = screen ?? screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
                guard let info = target?.displayInfo else { reply(.failure("找不到显示器")); return }
                var pixelRect: CGRect?
                if case .region(let x, let y, let w, let h) = o.mode {
                    pixelRect = CGRect(x: x * info.scale, y: y * info.scale, width: w * info.scale, height: h * info.scale)
                }
                do {
                    let result = try await app.capture.captureSilently(display: info.id, pixelRect: pixelRect)
                    app.history.add(result)
                    reply(deliver(result, o, interactive: false))
                } catch {
                    reply(.failure("截屏失败：\(error.localizedDescription)"))
                }
            }
        }
    }

    /// 按选项输出截图结果。交互模式下用户在截图界面里选择的输出（复制 / 贴图）已由正常流程处理。
    private func deliver(_ result: CaptureResult, _ o: SnipOptions, interactive: Bool) -> IPCResponse {
        var done: [String] = []
        var path: String?
        if let output = o.output {
            let url = URL(fileURLWithPath: output)
            let format = ImageFormat(fileExtension: url.pathExtension) ?? .png
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let data = try OutputController.encode(app.output.decorated(result.image), format: format,
                                                       quality: app.settings.settings.output.quality)
                try data.write(to: url, options: .atomic)
                path = url.path
                done.append("已保存")
            } catch {
                return .failure("保存失败：\(error.localizedDescription)")
            }
        }
        if !interactive {
            if o.clipboard {
                guard app.output.copy(result.image, appName: result.appName) else {
                    return .failure("无法写入剪贴板")
                }
                done.append("已复制")
            }
            if o.pin {
                app.pins.pin(result: result)
                done.append("已贴图")
            }
        }
        let size = "\(Int(result.pixelRect.width))×\(Int(result.pixelRect.height))"
        return .success("\(done.isEmpty ? "完成" : done.joined(separator: "、"))（\(size)）", output: path)
    }

    private func record(_ verb: RecordVerb, full: Bool, reply: @escaping @MainActor (IPCResponse) -> Void) {
        let rec = app.recording
        switch verb {
        case .start:
            guard !rec.isRecording else { reply(.failure("已经在录制中")); return }
            if full { rec.beginFullScreen() } else { app.capture.start(.interactive, purpose: .record) }
            reply(.success(full ? "开始录制全屏（倒计时后开始）" : "请选择录制区域"))
        case .stop:
            guard rec.isRecording else { reply(.failure("当前没有正在进行的录制")); return }
            rec.stop()
            reply(.success("已停止录制"))
        case .pause:
            guard rec.isRecording else { reply(.failure("当前没有正在进行的录制")); return }
            rec.togglePause()
            reply(.success(rec.isPaused ? "已暂停" : "已继续"))
        case .toggle:
            if rec.isRecording {
                rec.stop()
                reply(.success("已停止录制"))
            } else {
                if full { rec.beginFullScreen() } else { app.capture.start(.interactive, purpose: .record) }
                reply(.success("开始录制"))
            }
        }
    }
}
