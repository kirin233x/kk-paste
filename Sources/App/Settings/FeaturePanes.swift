import AppKit
import SwiftUI
import UniformTypeIdentifiers
import KKCore

// MARK: - 截图

struct CapturePane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section("截图") {
                Toggle("截图时包含鼠标指针", isOn: model.binding(\.capture.showsCursor))
                Picker("默认检测", selection: model.binding(\.capture.defaultDetectionMode)) {
                    ForEach(DetectionMode.allCases) { Text($0.title).tag($0) }
                }
                Stepper("延时截图：\(model.settings.capture.delaySeconds) 秒", value: model.binding(\.capture.delaySeconds), in: 1...30)
                HStack {
                    Text("遮罩不透明度")
                    Slider(value: model.binding(\.capture.dimOpacity), in: 0...0.9)
                    Text("\(Int(model.settings.capture.dimOpacity * 100))%").monospacedDigit().frame(width: 40)
                }
                HStack {
                    Text("输出圆角")
                    Slider(value: model.binding(\.capture.cornerRadius), in: 0...40, step: 1)
                    Text("\(Int(model.settings.capture.cornerRadius)) px").monospacedDigit().frame(width: 50)
                }
            }
            Section("放大镜") {
                Toggle("显示放大镜", isOn: model.binding(\.capture.magnifier.enabled))
                Stepper("采样范围：\(model.settings.capture.magnifier.samplePixels) 像素",
                        value: model.binding(\.capture.magnifier.samplePixels), in: 5...41, step: 2)
                Stepper("放大倍数：\(model.settings.capture.magnifier.zoom)×", value: model.binding(\.capture.magnifier.zoom), in: 2...20)
                Toggle("显示坐标", isOn: model.binding(\.capture.magnifier.showCoordinates))
                Toggle("显示颜色值", isOn: model.binding(\.capture.magnifier.showColor))
                Picker("颜色格式", selection: model.binding(\.capture.colorFormat)) {
                    ForEach(ColorFormat.allCases, id: \.self) { Text($0.rawValue.uppercased()).tag($0) }
                }
            }
            Section("预设") {
                TextField("比例预设（逗号分隔）", text: listBinding(\.capture.aspectPresets))
                TextField("尺寸预设（逗号分隔，如 1280x720）", text: listBinding(\.capture.sizePresets))
            }
            Section("历史") {
                Stepper("截图历史保留：\(model.settings.history.limit) 张", value: model.binding(\.history.limit), in: 1...50)
                Stepper("贴图历史保留：\(model.settings.history.pinHistoryLimit) 张",
                        value: model.binding(\.history.pinHistoryLimit), in: 0...200)
                Picker("自动清理", selection: model.binding(\.history.retentionDays)) {
                    Text("1 天前的").tag(1)
                    Text("3 天前的").tag(3)
                    Text("7 天前的").tag(7)
                    Text("30 天前的").tag(30)
                    Text("不按时间清理").tag(0)
                }
                Text("截图历史和贴图历史超过这个时间会自动删除（启动时及之后每小时检查一次）。保存到你自己目录里的图片和录屏不受影响。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("截图模式键位") {
                ModeKeymapEditor<OverlayCommand>(overrides: model.binding(\.capture.overlayKeyOverrides),
                                                 title: { $0.title }, defaults: { $0.defaultCombos })
            }
        }
        .formStyle(.grouped)
    }

    private func listBinding(_ kp: WritableKeyPath<AppSettings, [String]>) -> Binding<String> {
        Binding(get: { model.settings[keyPath: kp].joined(separator: ", ") },
                set: { v in model.update { $0[keyPath: kp] = v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } } })
    }
}

// MARK: - 贴图

struct PinPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section("贴图") {
                Toggle("在所有桌面空间显示", isOn: model.binding(\.pin.joinAllSpaces))
                Toggle("显示阴影", isOn: model.binding(\.pin.showShadow))
                HStack {
                    Text("默认不透明度")
                    Slider(value: model.binding(\.pin.defaultOpacity), in: 0.1...1)
                    Text("\(Int(model.settings.pin.defaultOpacity * 100))%").monospacedDigit().frame(width: 40)
                }
                Picker("透明区域背景", selection: model.binding(\.pin.background)) {
                    ForEach(PinBackground.allCases) { Text($0.title).tag($0) }
                }
                ColorPicker("纯色背景", selection: colorBinding(model.binding(\.pin.solidBackground)), supportsOpacity: false)
                Picker("Esc", selection: model.binding(\.pin.escAction)) {
                    ForEach(PinEscapeAction.allCases) { Text($0.title).tag($0) }
                }
                Picker("⇧Esc", selection: model.binding(\.pin.shiftEscAction)) {
                    ForEach(PinEscapeAction.allCases) { Text($0.title).tag($0) }
                }
                Toggle("双击关闭贴图", isOn: model.binding(\.pin.doubleClickCloses))
                Stepper("缩略图大小：\(Int(model.settings.pin.thumbnailSize)) pt", value: model.binding(\.pin.thumbnailSize), in: 32...256, step: 8)
            }
            Section("文本贴图") {
                Stepper("最大宽度：\(Int(model.settings.pin.textMaxWidth)) pt", value: model.binding(\.pin.textMaxWidth), in: 200...1600, step: 20)
                Stepper("字号：\(Int(model.settings.pin.textFontSize)) pt", value: model.binding(\.pin.textFontSize), in: 9...48)
            }
            Section("贴图模式键位") {
                ModeKeymapEditor<PinCommand>(overrides: model.binding(\.pin.keyOverrides),
                                             title: { $0.title }, defaults: { $0.defaultCombos })
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 标注

struct AnnotationPane: View {
    @ObservedObject var model: SettingsModel
    @State private var message: String?

    var body: some View {
        Form {
            Section("调色板（拖动调整顺序）") {
                List {
                    ForEach(Array(model.settings.annotation.palette.enumerated()), id: \.offset) { i, _ in
                        HStack {
                            ColorPicker("颜色 \(i + 1)", selection: colorBinding(paletteBinding(i)))
                            Spacer()
                            Text(ColorFormat.hex.string(for: model.settings.annotation.palette[i]))
                                .font(.caption.monospaced()).foregroundStyle(.secondary)
                            Button { model.update { $0.annotation.palette.remove(at: i) } } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                                .disabled(model.settings.annotation.palette.count <= 1)
                        }
                    }
                    .onMove { from, to in model.update { $0.annotation.palette.move(fromOffsets: from, toOffset: to) } }
                }
                .frame(minHeight: 180)
                HStack {
                    Button("添加颜色") { model.update { $0.annotation.palette.append(RGBAColor(r: 0, g: 0, b: 0)) } }
                    Button("导入…", action: importPalette)
                    Button("导出…", action: exportPalette)
                    Button("恢复默认") { model.update { $0.annotation.palette = AnnotationSettings.defaultPalette } }
                }
            }
            Section("笔尖预设（线宽，像素）") {
                ForEach(model.settings.annotation.penPresets.indices, id: \.self) { i in
                    Stepper("预设 \(i + 1)：\(Int(model.settings.annotation.penPresets[i]))",
                            value: Binding(get: { model.settings.annotation.penPresets[i] },
                                           set: { v in model.update { $0.annotation.penPresets[i] = v } }), in: 1...64)
                }
            }
            Section("其他") {
                Stepper("序号起始值：\(model.settings.annotation.counterStart)", value: model.binding(\.annotation.counterStart), in: 0...999)
                Button("清除各工具记住的样式") { model.update { $0.annotation.toolStyles = [:] } }
            }
        }
        .formStyle(.grouped)
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好") { message = nil }
        }
    }

    private func paletteBinding(_ i: Int) -> Binding<RGBAColor> {
        Binding(get: { model.settings.annotation.palette.indices.contains(i) ? model.settings.annotation.palette[i] : RGBAColor(r: 0, g: 0, b: 0) },
                set: { v in model.update { if $0.annotation.palette.indices.contains(i) { $0.annotation.palette[i] = v } } })
    }

    private func importPalette() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, UTType(filenameExtension: "palette") ?? .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let colors = PaletteFile.parse(try String(contentsOf: url, encoding: .utf8))
            guard !colors.isEmpty else { message = "文件中没有可识别的颜色（每行一个 #RRGGBB）"; return }
            model.update { $0.annotation.palette = colors }
        } catch {
            message = "导入失败：\(error.localizedDescription)"
        }
    }

    private func exportPalette() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "kkpaste-palette.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try PaletteFile.export(model.settings.annotation.palette).write(to: url, atomically: true, encoding: .utf8)
        } catch {
            message = "导出失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - 输出

struct OutputPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section("保存") {
                Picker("格式", selection: model.binding(\.output.format)) {
                    ForEach(ImageFormat.allCases.filter { OutputController.isWritable($0) || $0 == model.settings.output.format }) { Text($0.title).tag($0) }
                }
                if [.jpeg, .heic, .webp].contains(model.settings.output.format) {
                    HStack {
                        Text("质量")
                        Slider(value: model.doubleBinding(\.output.quality), in: 10...100, step: 1)
                        Text("\(model.settings.output.quality)").monospacedDigit().frame(width: 30)
                    }
                }
                TextField("文件名模板", text: model.binding(\.output.fileNameTemplate))
                Text("预览：\(FileNameTemplate(model.settings.output.fileNameTemplate).render(.init(appName: "Safari", counter: model.settings.output.counter, width: 1280, height: 720))).\(model.settings.output.format.fileExtension)")
                    .font(.caption).foregroundStyle(.secondary)
                Text("可用变量：{yyyy} {yy} {MM} {dd} {HH} {mm} {ss} {SSS} {app} {counter} {counter:N} {w} {h}")
                    .font(.caption).foregroundStyle(.secondary)
                Stepper("计数器当前值：\(model.settings.output.counter)", value: model.binding(\.output.counter), in: 0...999_999)
                FolderField(path: model.binding(\.output.saveDirectory), defaultPath: "~/Pictures/kkpaste")
                Toggle("每次截图自动保存到上述目录", isOn: model.binding(\.output.autoSave))
                Toggle("复制时复制为文件（而不是图像数据）", isOn: model.binding(\.output.copyAsFile))
            }
            Section("快捷预览") {
                Toggle("截图复制后显示悬浮预览", isOn: model.binding(\.output.showPreview))
                if model.settings.output.showPreview {
                    Toggle("显示在屏幕左下角", isOn: model.binding(\.output.previewOnLeft))
                    let seconds = model.settings.output.previewSeconds
                    Stepper(seconds == 0 ? "手动关闭" : "\(seconds) 秒后关闭（悬停时暂停）",
                            value: model.binding(\.output.previewSeconds), in: 0...60)
                }
            }
            Section("自动排版") {
                Toggle("复制和保存截图时应用排版预设", isOn: model.binding(\.output.applyLayout))
                    .disabled(model.settings.output.layoutPreset == nil)
                Text("先在「背景与拼图」保存预设。确认截图时按住 Shift 可跳过一次。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("边框与阴影") {
                Toggle("添加边框", isOn: model.binding(\.output.addBorder))
                if model.settings.output.addBorder {
                    Stepper("边框宽度：\(Int(model.settings.output.border.width)) px", value: model.binding(\.output.border.width), in: 1...40)
                    ColorPicker("边框颜色", selection: colorBinding(model.binding(\.output.border.color)))
                }
                Toggle("添加阴影", isOn: model.binding(\.output.addShadow))
                if model.settings.output.addShadow {
                    Stepper("阴影半径：\(Int(model.settings.output.shadow.radius)) px", value: model.binding(\.output.shadow.radius), in: 1...80)
                    Stepper("水平偏移：\(Int(model.settings.output.shadow.offsetX)) px", value: model.binding(\.output.shadow.offsetX), in: -40...40)
                    Stepper("垂直偏移：\(Int(model.settings.output.shadow.offsetY)) px", value: model.binding(\.output.shadow.offsetY), in: -40...40)
                    ColorPicker("阴影颜色", selection: colorBinding(model.binding(\.output.shadow.color)))
                }
            }
            Section {
                ForEach(model.settings.output.customCommands) { cmd in
                    CustomCommandRow(model: model, id: cmd.id)
                }
                Button("添加命令") {
                    model.update { $0.output.customCommands.append(CustomCommand(name: "新命令", command: "open -a Preview \"$FILE\"")) }
                }
            } header: {
                Text("自定义命令")
            } footer: {
                Text("截图会先保存为临时 PNG，文件路径通过 $FILE 传入（已正确转义）。命令由 zsh 执行。在截图界面按设置的按键即可对选区执行；贴图右键菜单中也可执行。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct CustomCommandRow: View {
    @ObservedObject var model: SettingsModel
    let id: UUID

    private var index: Int? { model.settings.output.customCommands.firstIndex { $0.id == id } }

    var body: some View {
        if let i = index {
            VStack(alignment: .leading) {
                HStack {
                    TextField("名称", text: Binding(get: { model.settings.output.customCommands[safe: i]?.name ?? "" },
                                                  set: { v in model.update { $0.output.customCommands[i].name = v } }))
                    ComboField(combo: Binding(get: { model.settings.output.customCommands[safe: i]?.hotkey },
                                              set: { v in model.update { $0.output.customCommands[i].hotkey = v } }),
                               placeholder: "截图模式按键")
                    Button { model.update { $0.output.customCommands.remove(at: i) } } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                }
                TextField("命令", text: Binding(get: { model.settings.output.customCommands[safe: i]?.command ?? "" },
                                              set: { v in model.update { $0.output.customCommands[i].command = v } }))
                    .font(.body.monospaced())
            }
        }
    }
}

// MARK: - 录屏

struct RecordingPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section("视频") {
                Picker("帧率", selection: model.binding(\.recording.fps)) {
                    ForEach(RecordingSettings.fpsChoices, id: \.self) { Text("\($0) fps").tag($0) }
                }
                Picker("编码", selection: model.binding(\.recording.codec)) {
                    ForEach(VideoCodec.allCases) { Text($0.title).tag($0) }
                }
                Picker("视频分辨率", selection: model.binding(\.recording.videoScale)) {
                    Text("原始分辨率").tag(1.0)
                    Text("75%").tag(0.75)
                    Text("50%").tag(0.5)
                }
                Picker("视频码率", selection: model.binding(\.recording.bitrateFactor)) {
                    Text("节省空间").tag(0.6)
                    Text("标准").tag(1.0)
                    Text("高清晰度").tag(1.6)
                }
                Toggle("演示录制（录完后编辑光标、点击与缩放）", isOn: model.binding(\.recording.studio))
                if model.settings.recording.studio {
                    Text("原视频不含光标和点击，轨迹仅在本次预览中有效。请在关闭前导出成片。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("录制屏幕时排除桌面图标", isOn: model.binding(\.recording.hideDesktop))
                Toggle("录制鼠标指针", isOn: model.binding(\.recording.showsCursor))
                Toggle("高亮鼠标点击", isOn: model.binding(\.recording.highlightClicks))
                if model.settings.recording.highlightClicks {
                    ColorPicker("点击颜色", selection: colorBinding(model.binding(\.recording.clickColor)))
                    Stepper("高亮半径：\(model.settings.recording.clickRadius) pt",
                            value: model.binding(\.recording.clickRadius), in: 8...80, step: 2)
                    Toggle("填充高亮圆圈", isOn: model.binding(\.recording.clickFilled))
                    Toggle("扩散淡出动画", isOn: model.binding(\.recording.clickAnimated))
                }
                Stepper("开始前倒计时：\(model.settings.recording.countdownSeconds) 秒",
                        value: model.binding(\.recording.countdownSeconds), in: 0...10)
                FolderField(path: model.binding(\.recording.saveDirectory), defaultPath: "~/Movies/kkpaste")
            }
            Section("演示叠层（直接写入视频）") {
                Toggle("摄像头画中画", isOn: model.binding(\.recording.camera))
                if model.settings.recording.camera {
                    Picker("位置", selection: model.binding(\.recording.cameraCorner)) {
                        Text("左下").tag(0)
                        Text("右下").tag(1)
                        Text("左上").tag(2)
                        Text("右上").tag(3)
                    }
                    Picker("形状", selection: model.binding(\.recording.cameraShape)) {
                        Text("圆形").tag(0)
                        Text("方形").tag(1)
                        Text("矩形").tag(2)
                    }
                    Stepper("高度为短边的 \(model.settings.recording.cameraPercent)%",
                            value: model.binding(\.recording.cameraPercent), in: 10...45)
                }
                Toggle("显示 ⌘ 或 ⌃ 组合快捷键", isOn: model.binding(\.recording.showShortcuts))
                Text("需辅助功能权限。仅显示组合键，不展示普通文字输入。").font(.caption).foregroundStyle(.secondary)
            }
            Section("声音") {
                Toggle("录制系统声音", isOn: model.binding(\.recording.captureSystemAudio))
                Toggle("录制麦克风", isOn: model.binding(\.recording.captureMicrophone))
                if !ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0)) {
                    Text("录制麦克风需要 macOS 15 或更高版本").font(.caption).foregroundStyle(.orange)
                }
            }
            Section("GIF") {
                Stepper("默认帧率：\(model.settings.recording.gifFPS) fps", value: model.binding(\.recording.gifFPS), in: 1...30)
                Picker("默认分辨率", selection: model.binding(\.recording.gifScale)) {
                    ForEach(GIFPlanner.scaleChoices, id: \.self) { s in
                        Text(s == 1 ? "原始分辨率" : "\(Int((s * 100).rounded()))%").tag(s)
                    }
                }
                Toggle("复制 / 保存后自动关闭预览窗口", isOn: model.binding(\.recording.closePreviewAfterExport))
                if let path = GIFExporter.gifskiPath {
                    Toggle("默认使用 gifski（\(path)）", isOn: model.binding(\.recording.preferGifski))
                } else {
                    Text("未检测到 gifski。可执行 brew install gifski 安装以获得更好的 GIF 画质（只检查 /opt/homebrew/bin 和 /usr/local/bin）。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}
