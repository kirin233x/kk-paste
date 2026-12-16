# kkpaste

macOS 菜单栏截图 / 贴图 / 标注 / 录屏 / GIF 工具。只在菜单栏运行（没有 Dock 图标），主要通过快捷键使用。

- 系统要求：macOS 14 及以上（录制麦克风需要 macOS 15）
- 只依赖系统框架：ScreenCaptureKit、Vision、AVFoundation、ImageIO、Carbon（全局快捷键）
- 不联网、不上报任何数据。唯一的外部检查是本地是否安装了 gifski（只看 `/opt/homebrew/bin/gifski` 和 `/usr/local/bin/gifski` 这两个路径）

## 安装（下载构建好的包）

1. 在 GitHub Actions 的最新成功构建页面下载 `kkpaste-app` 附件，解压得到 `kkpaste.zip`，再解压得到 `kkpaste.app`。
2. 移到「应用程序」文件夹。
3. App 使用 ad-hoc 签名，没有经过公证，第一次打开前需要去掉隔离属性：
   ```bash
   xattr -dr com.apple.quarantine /Applications/kkpaste.app
   ```
4. 打开 kkpaste，按引导授予权限：
   - **屏幕录制**：截图、录屏都需要。授权后需要重启 kkpaste（引导窗口里有「重启」按钮）。
   - **辅助功能**：识别窗口内的 UI 元素时需要。不授权也能截图，只是只能检测到整个窗口。
   - **麦克风**：只在录屏设置里打开「录制麦克风」时才会申请。

### 关于 ad-hoc 签名

App 没有使用开发者证书签名，系统按代码签名哈希识别 App。因此**每次更新到新构建后，屏幕录制和辅助功能权限都要重新授权**。如果系统设置里显示已授权，但 kkpaste 仍然提示没有权限，先重置再授权：

```bash
tccutil reset ScreenCapture com.kk.snappin
tccutil reset Accessibility com.kk.snappin
```

### 让 F1 / F2 等键直接触发

默认快捷键使用 F1–F5。在「系统设置 → 键盘 → 键盘快捷键… → 功能键」中打开「将 F1、F2 等键用作标准功能键」；否则需要按住 fn 再按 F 键。所有快捷键都可以在「设置 → 快捷键」中修改。

## 默认快捷键

| 快捷键 | 动作 |
|---|---|
| F1 | 截图 |
| ⇧F1 | 截取上一次的区域（直接复制） |
| ⌥F1 | 截图并识别文字 |
| F2 | 开始 / 停止录屏 |
| ⇧F2 | 暂停 / 继续录屏 |
| F3 | 剪贴板贴为贴图 |
| ⇧F3 | 隐藏 / 显示所有贴图 |
| F4 | 全局取色器 |
| ⇧F4 | 取消所有贴图的鼠标穿透 |
| ⌥⌘1 / 2 / 3 | 复制第 1 / 2 / 3 张历史截图 |
| ⌥⇧⌘1 / 2 / 3 | 贴出第 1 / 2 / 3 张历史截图 |

其余动作（白板、透明白板、全屏 / 窗口 / 延时 / 指定尺寸截图、视频转 GIF、识别剪贴板、贴图分组等）默认没有绑定，可在「设置 → 快捷键」中绑定。

### 截图界面

- 拖动选择区域；移动鼠标时自动检测窗口 / UI 元素，单击直接选中。Tab 切换检测方式，滚轮在父子元素之间切换。
- 方向键或 W A S D 移动光标 1 像素；⇧ + 方向键扩展选区，⌥ + 方向键收缩选区，⌘ + 方向键移动选区。
- `,` / `.` 浏览截图历史；C 复制光标处颜色；F5 刷新屏幕画面。
- 回车 / Space / 双击选区：复制；⌘C 复制；⌘S 保存；F3 贴到屏幕；⌘O 识别文字；Esc 直接退出（正在输入文字时先结束输入）；右键回到重新选择区域，没有选区时右键退出。
- 选中区域后，工具栏提供矩形、椭圆、箭头、画笔、马克笔、文字、马赛克、模糊、序号等标注工具；⌘Z / ⇧⌘Z 撤销重做。
- 以上键位都可在「设置 → 截图 → 截图模式键位」中修改。

### 贴图

- 滚轮缩放，⌥ + 滚轮调节不透明度；拖动移动；双击关闭（可设置）。
- Space 进入标注模式；1 / 2 旋转，3 / 4 水平 / 垂直翻转，X 鼠标穿透，T 缩略图，⌘= / ⌘- / ⌘0 缩放；Esc 关闭，⇧Esc 销毁（不进入贴图历史）。
- 右键菜单包含全部操作：裁剪、灰度、反色、分组、识别文字、识别二维码、自定义命令等。键位可在「设置 → 贴图」中修改。

## 命令行工具

在「设置 → 高级 → 命令行工具」中安装后即可使用（命令通过本地 Unix socket 转发给正在运行的 App，App 未运行时会自动启动）：

```bash
kkpaste snip                         # 打开截图界面
kkpaste snip --full -o ~/Desktop/a.png
kkpaste snip --region 0,0,800,600 --display 1 --clipboard
kkpaste snip --block -o shot.png     # 交互截图，完成后保存并返回
kkpaste pin image.png | kkpaste pin --clipboard
kkpaste ocr --clipboard              # 输出识别出的文字
kkpaste barcode-decode qr.png
kkpaste record toggle [--full]
kkpaste action captureFullScreen     # 执行任意动作，kkpaste list-actions 查看
kkpaste help
```

## 从源码构建

```bash
brew install xcodegen
xcodegen generate
xcodebuild -project kkpaste.xcodeproj -scheme kkpaste -configuration Release -derivedDataPath build build
open build/Build/Products/Release/kkpaste.app
```

运行单元测试：

```bash
xcodebuild -project kkpaste.xcodeproj -scheme kkpaste -destination 'platform=macOS' test
```

## 数据位置

- 设置：`~/Library/Application Support/kkpaste/settings.json`（可在「设置 → 高级」中导入 / 导出）
- 截图历史：`~/Library/Application Support/kkpaste/History/`
- 贴图历史：`~/Library/Application Support/kkpaste/PinHistory/`
- 截图历史和贴图历史默认只保留 3 天，过期自动删除（启动时及之后每小时检查，可在「设置 → 截图 → 历史」改为 1 / 7 / 30 天或不按时间清理）；临时文件（复制为文件、分享等）超过 1 天自动删除。保存到你自己目录的图片和录屏不会被清理。
- 默认保存目录：截图 `~/Pictures/kkpaste`，录屏 `~/Movies/kkpaste`

## 已知限制

- 没有 WebP 输出：系统 ImageIO 不支持写入 WebP。
- UI 元素检测依赖应用提供的辅助功能信息，部分应用（例如一些 Electron 应用）只能检测到整个窗口。
- 录制麦克风需要 macOS 15；在 macOS 14 上会提示并只录制画面和系统声音。
- 「录制当前窗口」录的是单个窗口的内容（窗口移动时会跟随）；被其他窗口遮挡的部分也会录进去，这是 ScreenCaptureKit 窗口录制的行为。
